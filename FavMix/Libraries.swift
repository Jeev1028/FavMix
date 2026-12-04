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

// MARK: - Apple Music favorites

enum FavSource: String, CaseIterable, Identifiable {
    case auto, playlist, rated, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: "Auto: “Favorite Songs” playlist, else 4★+ ratings"
        case .playlist: "“Favorite Songs” playlist only"
        case .rated: "Songs rated 4★ or higher"
        case .all: "All songs in my library"
        }
    }
}

@MainActor
final class AppleMusicLibrary: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var status = "Loading Apple Music…"
    @Published var source: FavSource {
        didSet {
            UserDefaults.standard.set(source.rawValue, forKey: "favSource")
            Task { await reload() }
        }
    }

    init() { source = FavSource(rawValue: UserDefaults.standard.string(forKey: "favSource") ?? "") ?? .auto }

    func reload() async {
        let auth = await withCheckedContinuation { c in MPMediaLibrary.requestAuthorization { c.resume(returning: $0) } }
        guard auth == .authorized else {
            tracks = []
            status = "Media Library access denied. Enable it in Settings ▸ FavMix, then pull to refresh."
            return
        }
        let (items, note) = Self.find(source)
        tracks = items.map {
            Track(id: "am:\($0.persistentID)", title: $0.title ?? "Unknown", artist: $0.artist ?? "",
                  source: .appleMusic, persistentID: $0.persistentID, duration: $0.playbackDuration)
        }
        status = note
    }

    static func find(_ s: FavSource) -> ([MPMediaItem], String) {
        func playlist() -> [MPMediaItem]? {
            let p = MPMediaQuery.playlists().collections?.first {
                ($0 as? MPMediaPlaylist)?.name?.caseInsensitiveCompare("Favorite Songs") == .orderedSame
            }
            return p?.items.isEmpty == false ? p?.items : nil
        }
        func rated() -> [MPMediaItem] { (MPMediaQuery.songs().items ?? []).filter { $0.rating >= 4 } }
        switch s {
        case .playlist, .auto:
            if let p = playlist() { return (p, "Source: “Favorite Songs” playlist (\(p.count) songs).") }
            if s == .playlist { return ([], "iOS does not expose a “Favorite Songs” playlist to apps on this device. Pick another source in Settings.") }
            let r = rated()
            return (r, r.isEmpty
                ? "“Favorite Songs” isn’t exposed by iOS and no songs are rated 4★+. Choose “All songs” in Settings."
                : "“Favorite Songs” isn’t exposed by iOS, so showing \(r.count) songs rated 4★+ instead.")
        case .rated:
            let r = rated()
            return (r, "Source: \(r.count) library songs rated 4★ or higher.")
        case .all:
            let a = MPMediaQuery.songs().items ?? []
            return (a, "Source: all \(a.count) songs in your library.")
        }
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
