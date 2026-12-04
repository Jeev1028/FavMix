import SwiftUI

enum LibTab: String, CaseIterable {
    case songs = "Songs", albums = "Albums", artists = "Artists", playlists = "Playlists"
}

struct ContentView: View {
    @EnvironmentObject var local: LocalLibrary
    @EnvironmentObject var music: AppleMusicLibrary
    @EnvironmentObject var player: PlaybackCoordinator
    @EnvironmentObject var store: PlaylistStore
    @Environment(\.scenePhase) private var phase
    @State private var tab = LibTab.songs
    @State private var query = ""
    @State private var newName = ""
    @State private var importing = false
    @State private var showSettings = false
    @State private var showNow = false

    private var songs: [Track] {
        let all = local.tracks + music.songs // your own files first
        return query.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query) }
    }

    /// Apple Music artists, with local files merged in by artist name.
    private var artists: [TrackGroup] {
        var g = music.artists
        for (name, ts) in Dictionary(grouping: local.tracks.filter { !$0.artist.isEmpty }, by: \.artist) {
            if let i = g.firstIndex(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) { g[i].tracks += ts }
            else { g.append(TrackGroup(id: "loc:\(name)", title: name, tracks: ts)) }
        }
        return g.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private func filtered(_ g: [TrackGroup]) -> [TrackGroup] {
        query.isEmpty ? g : g.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    private func groupRows(_ groups: [TrackGroup]) -> some View {
        ForEach(groups) { g in
            NavigationLink {
                GroupView(title: g.title, tracks: g.tracks)
            } label: {
                VStack(alignment: .leading) {
                    Text(g.title).lineLimit(1)
                    Text(([g.subtitle.isEmpty ? nil : g.subtitle, "\(g.tracks.count) songs"].compactMap { $0 }).joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Library", selection: $tab) {
                        ForEach(LibTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text(music.status).font(.footnote).foregroundStyle(.secondary)
                    if let e = player.lastError { Text(e).font(.footnote).foregroundStyle(.red) }
                }
                switch tab {
                case .songs:
                    let list = songs
                    Section {
                        ShuffleButton(tracks: list)
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, _ in TrackButton(list: list, index: i) }
                    }
                case .albums:
                    Section { groupRows(filtered(music.albums)) }
                case .artists:
                    Section { groupRows(filtered(artists)) }
                case .playlists:
                    Section("FavMix playlists") {
                        if !local.tracks.isEmpty {
                            NavigationLink("Imported files (\(local.tracks.count))") { GroupView(title: "Imported files", tracks: local.tracks) }
                        }
                        ForEach(store.playlists) { p in
                            NavigationLink("\(p.name) (\(p.trackIDs.count))") { PlaylistDetail(id: p.id) }
                        }
                        .onDelete { store.delete(at: $0) }
                    }
                    Section("Apple Music playlists") { groupRows(filtered(music.playlists)) }
                }
            }
            .navigationTitle("FavMix")
            .searchable(text: $query)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if tab == .playlists {
                        Button("New Playlist", systemImage: "plus") { store.pending = nil; store.promptNew = true }
                    }
                    Button("Import", systemImage: "square.and.arrow.down") { importing = true }
                }
            }
            .refreshable { await music.reload(); await local.scan() }
        }
        .safeAreaInset(edge: .bottom) {
            if player.current != nil { MiniPlayer(showNow: $showNow) }
        }
        .alert("New Playlist", isPresented: $store.promptNew) {
            TextField("Name", text: $newName)
            Button("Create") {
                let id = store.create(newName)
                if let t = store.pending { store.add(t.id, to: id) }
                store.pending = nil; newName = ""
            }
            Button("Cancel", role: .cancel) { store.pending = nil; newName = "" }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { Task { await local.importFiles(urls) } }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showNow) { NowPlayingView() }
        .task { await music.reload(); await local.scan() }
        .onChange(of: phase) { _, p in
            if p == .active { Task { await local.scan() } }
        }
    }
}

struct ShuffleButton: View {
    @EnvironmentObject var player: PlaybackCoordinator
    let tracks: [Track]
    var body: some View {
        Button("Shuffle play", systemImage: "shuffle") {
            player.setShuffle(true)
            player.start(tracks, at: Int.random(in: 0..<tracks.count))
        }
        .disabled(tracks.isEmpty)
    }
}

struct TrackButton: View {
    @EnvironmentObject var local: LocalLibrary
    @EnvironmentObject var player: PlaybackCoordinator
    @EnvironmentObject var store: PlaylistStore
    let list: [Track]
    let index: Int

    var body: some View {
        let t = list[index]
        Button { player.start(list, at: index) } label: {
            TrackRow(track: t, playing: player.current?.id == t.id)
        }
        .tint(.primary)
        .swipeActions {
            if t.source == .local {
                Button("Delete file", role: .destructive) { Task { await local.remove(t) } }
            }
        }
        .contextMenu {
            Menu("Add to Playlist", systemImage: "text.badge.plus") {
                Button("New Playlist…") { store.pending = t; store.promptNew = true }
                ForEach(store.playlists) { p in Button(p.name) { store.add(t.id, to: p.id) } }
            }
        }
    }
}

struct GroupView: View {
    let title: String
    let tracks: [Track]
    var onDelete: ((IndexSet) -> Void)? = nil
    var body: some View {
        List {
            Section {
                ShuffleButton(tracks: tracks)
                ForEach(Array(tracks.enumerated()), id: \.offset) { i, _ in TrackButton(list: tracks, index: i) }
                    .onDelete(perform: onDelete)
            }
        }
        .navigationTitle(title)
    }
}

struct PlaylistDetail: View {
    @EnvironmentObject var store: PlaylistStore
    @EnvironmentObject var music: AppleMusicLibrary
    @EnvironmentObject var local: LocalLibrary
    let id: UUID
    var body: some View {
        if let p = store.playlists.first(where: { $0.id == id }) {
            let byID = Dictionary((local.tracks + music.songs).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let tracks = p.trackIDs.compactMap { byID[$0] }
            GroupView(title: p.name, tracks: tracks) { offsets in
                for i in offsets { store.remove(tracks[i].id, from: id) }
            }
        }
    }
}

struct SourceBadge: View {
    let source: Source
    var body: some View {
        Text(source == .appleMusic ? "MUSIC" : "LOCAL")
            .font(.caption2.bold())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background((source == .appleMusic ? Color.pink : Color.blue).opacity(0.18), in: Capsule())
            .foregroundStyle(source == .appleMusic ? Color.pink : Color.blue)
    }
}

struct TrackRow: View {
    let track: Track
    let playing: Bool
    var body: some View {
        HStack {
            Image(systemName: playing ? "speaker.wave.2.fill" : "music.note")
                .frame(width: 24).foregroundStyle(playing ? Color.accentColor : .secondary)
            VStack(alignment: .leading) {
                Text(track.title).lineLimit(1)
                if !track.artist.isEmpty { Text(track.artist).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            SourceBadge(source: track.source)
        }
    }
}

struct MiniPlayer: View {
    @EnvironmentObject var player: PlaybackCoordinator
    @Binding var showNow: Bool
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading) {
                Text(player.current?.title ?? "").lineLimit(1).font(.subheadline.bold())
                Text(player.current?.artist ?? "").lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Play/Pause", systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
            Button("Next", systemImage: "forward.fill") { player.next() }
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .padding()
        .background(.regularMaterial)
        .contentShape(Rectangle())
        .onTapGesture { showNow = true }
    }
}

struct NowPlayingView: View {
    @EnvironmentObject var player: PlaybackCoordinator
    @State private var art: UIImage?

    var body: some View {
        VStack(spacing: 20) {
            Group {
                if let art { Image(uiImage: art).resizable().scaledToFit() }
                else { Image(systemName: "music.note").resizable().scaledToFit().padding(80).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: 320, maxHeight: 320)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            if let t = player.current {
                VStack(spacing: 4) {
                    Text(t.title).font(.title3.bold()).lineLimit(2)
                    Text(t.artist).foregroundStyle(.secondary)
                    SourceBadge(source: t.source)
                }
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    SeekBar(time: player.currentTime, duration: t.duration) { player.seek(to: $0) }
                }
            }
            HStack(spacing: 32) {
                Button("Shuffle", systemImage: "shuffle") { player.setShuffle(!player.queue.shuffle) }
                    .foregroundStyle(player.queue.shuffle ? Color.accentColor : .secondary)
                Button("Previous", systemImage: "backward.fill") { player.previous() }
                Button("Play/Pause", systemImage: player.isPlaying ? "pause.circle.fill" : "play.circle.fill") { player.toggle() }
                    .font(.system(size: 56))
                Button("Next", systemImage: "forward.fill") { player.next() }
                Button("Repeat", systemImage: player.queue.repeatMode == .one ? "repeat.1" : "repeat") { player.cycleRepeat() }
                    .foregroundStyle(player.queue.repeatMode == .off ? .secondary : Color.accentColor)
            }
            .labelStyle(.iconOnly)
            .font(.title2)
            Spacer()
        }
        .padding()
        .task(id: player.current?.id) { art = player.current.flatMap(ArtworkProvider.image) }
        .presentationDragIndicator(.visible)
    }
}

struct SeekBar: View {
    let time: TimeInterval
    let duration: TimeInterval
    let onSeek: (TimeInterval) -> Void
    @State private var scrub: Double?

    var body: some View {
        VStack {
            Slider(value: Binding(get: { scrub ?? time }, set: { scrub = $0 }), in: 0...max(duration, 1)) { editing in
                if !editing, let s = scrub { onSeek(s); scrub = nil }
            }
            HStack {
                Text(fmt(scrub ?? time)); Spacer(); Text(fmt(duration))
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func fmt(_ t: TimeInterval) -> String {
        let s = Int(max(t, 0))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct SettingsView: View {
    @EnvironmentObject var music: AppleMusicLibrary
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Library") { Text(music.status) }
                Section("Limitations") {
                    Text("Apple Music subscription tracks are DRM-protected and can only play through Apple’s player; FavMix hands off to it automatically. Local files never use DRM. Gaps between tracks of different engines are short but not zero.")
                        .font(.footnote)
                }
            }
            .navigationTitle("Settings")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
