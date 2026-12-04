import AVFoundation
import MediaPlayer
import UIKit

// MARK: - Local files

@MainActor
final class LocalLibrary: ObservableObject {
    @Published private(set) var tracks: [Track] = []

    static let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let support: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: u.appendingPathComponent("artwork"), withIntermediateDirectories: true)
        return u
    }()
    static let exts: Set<String> = ["mp3", "m4a", "wav", "flac", "aac", "aif", "aiff"]
    static func artworkURL(_ filename: String) -> URL { support.appendingPathComponent("artwork/\(filename).img") }
    private var jsonURL: URL { Self.support.appendingPathComponent("library.json") }

    init() {
        if let d = try? Data(contentsOf: jsonURL), let t = try? JSONDecoder().decode([Track].self, from: d) { tracks = t }
    }

    /// Syncs the JSON library with the audio files in Documents (covers imports and Files-app drops).
    func scan() async {
        let files = ((try? FileManager.default.contentsOfDirectory(at: Self.docs, includingPropertiesForKeys: nil)) ?? [])
            .filter { Self.exts.contains($0.pathExtension.lowercased()) }
        let names = Set(files.map(\.lastPathComponent))
        var result = tracks.filter { names.contains($0.filename ?? "") }
        let known = Set(result.compactMap(\.filename))
        for f in files where !known.contains(f.lastPathComponent) {
            result.append(await Self.readTrack(f))
        }
        result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        tracks = result
        if let d = try? JSONEncoder().encode(result) { try? d.write(to: jsonURL) }
    }

    func importFiles(_ urls: [URL]) async {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var dest = Self.docs.appendingPathComponent(url.lastPathComponent)
            var n = 2
            while FileManager.default.fileExists(atPath: dest.path) {
                dest = Self.docs.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) \(n).\(url.pathExtension)")
                n += 1
            }
            try? FileManager.default.copyItem(at: url, to: dest)
        }
        await scan()
    }

    func remove(_ t: Track) async {
        guard let name = t.filename else { return }
        try? FileManager.default.removeItem(at: Self.docs.appendingPathComponent(name))
        try? FileManager.default.removeItem(at: Self.artworkURL(name))
        await scan()
    }

    static func readTrack(_ url: URL) async -> Track {
        let name = url.lastPathComponent
        let asset = AVURLAsset(url: url)
        var title = "", artist = "", duration = 0.0
        if let d = try? await asset.load(.duration), d.seconds.isFinite { duration = d.seconds }
        if let md = try? await asset.load(.commonMetadata) {
            func find(_ id: AVMetadataIdentifier) -> AVMetadataItem? {
                AVMetadataItem.metadataItems(from: md, filteredByIdentifier: id).first
            }
            title = (try? await find(.commonIdentifierTitle)?.load(.stringValue)) ?? ""
            artist = (try? await find(.commonIdentifierArtist)?.load(.stringValue)) ?? ""
            if let data = try? await find(.commonIdentifierArtwork)?.load(.dataValue) {
                try? data.write(to: artworkURL(name))
            }
        }
        if title.isEmpty { title = url.deletingPathExtension().lastPathComponent }
        return Track(id: "local:\(name)", title: title, artist: artist, source: .local, filename: name, duration: duration)
    }
}

// MARK: - Apple Music library (everything iOS exposes to apps: songs in/added to your library)

@MainActor
final class AppleMusicLibrary: ObservableObject {
    @Published private(set) var songs: [Track] = []
    @Published private(set) var albums: [TrackGroup] = []
    @Published private(set) var artists: [TrackGroup] = []
    @Published private(set) var playlists: [TrackGroup] = []
    @Published private(set) var status = "Loading Apple Music…"

    static func track(_ i: MPMediaItem) -> Track {
        Track(id: "am:\(i.persistentID)", title: i.title ?? "Unknown", artist: i.artist ?? "",
              source: .appleMusic, persistentID: i.persistentID, duration: i.playbackDuration)
    }

    func reload() async {
        let auth = await withCheckedContinuation { c in MPMediaLibrary.requestAuthorization { c.resume(returning: $0) } }
        guard auth == .authorized else {
            status = "Media Library access denied. Enable it in Settings ▸ FavMix, then pull to refresh."
            return
        }
        let items = (MPMediaQuery.songs().items ?? [])
            .sorted { ($0.title ?? "").localizedCaseInsensitiveCompare($1.title ?? "") == .orderedAscending }
        songs = items.map(Self.track)
        albums = (MPMediaQuery.albums().collections ?? []).map { c in
            let r = c.representativeItem
            return TrackGroup(id: "alb:\(c.persistentID)", title: r?.albumTitle ?? "Unknown Album",
                              subtitle: r?.albumArtist ?? r?.artist ?? "", tracks: c.items.map(Self.track))
        }
        artists = (MPMediaQuery.artists().collections ?? []).map { c in
            TrackGroup(id: "art:\(c.persistentID)", title: c.representativeItem?.artist ?? "Unknown Artist", tracks: c.items.map(Self.track))
        }
        playlists = (MPMediaQuery.playlists().collections ?? []).compactMap { c in
            guard let p = c as? MPMediaPlaylist, !p.items.isEmpty else { return nil }
            return TrackGroup(id: "pl:\(p.persistentID)", title: p.name ?? "Playlist", tracks: p.items.map(Self.track))
        }
        let hasFav = playlists.contains { $0.title.caseInsensitiveCompare("Favorite Songs") == .orderedSame }
        status = "\(songs.count) songs in your Apple Music library."
            + (hasFav ? "" : " iOS doesn’t expose “Favorite Songs” to apps; long-press a song to add it to a FavMix playlist instead.")
    }
}

@MainActor
enum ArtworkProvider {
    static func image(for t: Track) -> UIImage? {
        switch t.source {
        case .local: t.filename.flatMap { UIImage(contentsOfFile: LocalLibrary.artworkURL($0).path) }
        case .appleMusic: t.persistentID.flatMap(AppleMusicEngine.item)?.artwork?.image(at: CGSize(width: 600, height: 600))
        }
    }
}
