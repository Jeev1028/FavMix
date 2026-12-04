import SwiftUI

extension Color {
    static let brand = Color(red: 0.98, green: 0.18, blue: 0.28)
}

enum LibTab: String, CaseIterable {
    case songs = "Songs", albums = "Albums", artists = "Artists", playlists = "Playlists"
}

// MARK: - Root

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

    private func groupRows(_ groups: [TrackGroup], round: Bool = false) -> some View {
        ForEach(groups) { g in
            NavigationLink {
                GroupView(title: g.title, tracks: g.tracks, addTarget: .overlay(g.id))
            } label: {
                CoverRow(cover: g.tracks.first, title: g.title,
                         subtitle: ([g.subtitle.isEmpty ? nil : g.subtitle, "\(g.tracks.count) songs"].compactMap { $0 }).joined(separator: " · "),
                         round: round)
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
                    .listRowSeparator(.hidden)
                    if let e = player.lastError {
                        Label(e, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
                            .listRowSeparator(.hidden)
                    }
                }
                switch tab {
                case .songs:
                    let list = songs
                    Section {
                        ActionPills(tracks: list).listRowSeparator(.hidden)
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, _ in TrackButton(list: list, index: i) }
                    }
                case .albums:
                    Section { groupRows(filtered(music.albums)) }
                case .artists:
                    Section { groupRows(filtered(artists), round: true) }
                case .playlists:
                    Section("FavMix playlists") {
                        if !local.tracks.isEmpty {
                            NavigationLink {
                                GroupView(title: "Imported files", tracks: local.tracks)
                            } label: {
                                CoverRow(cover: local.tracks.first, title: "Imported files", subtitle: "\(local.tracks.count) songs")
                            }
                        }
                        ForEach(store.playlists) { p in
                            NavigationLink { PlaylistDetail(id: p.id) } label: {
                                CoverRow(cover: nil, title: p.name, subtitle: "\(p.trackIDs.count) songs")
                            }
                        }
                        .onDelete { store.delete(at: $0) }
                    }
                    Section("Apple Music playlists") { groupRows(filtered(music.playlists)) }
                }
                Section { Text(music.status).font(.footnote).foregroundStyle(.secondary) }
                    .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Backdrop())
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

// MARK: - Building blocks

struct Backdrop: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.30, green: 0.04, blue: 0.14), .black], startPoint: .top, endPoint: .init(x: 0.5, y: 0.45))
            .background(Color.black)
            .ignoresSafeArea()
    }
}

struct ArtworkView: View {
    let track: Track?
    var side: CGFloat = 48
    var radius: CGFloat = 8
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.brand.opacity(0.75), .purple.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "music.note").font(.system(size: side * 0.4)).foregroundStyle(.white.opacity(0.85)) }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .task(id: track?.id) {
            guard let track else { image = nil; return }
            image = await ArtworkCache.image(for: track, side: side * 2)
        }
    }
}

struct CoverRow: View {
    let cover: Track?
    let title: String
    let subtitle: String
    var round = false
    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(track: cover, side: 56, radius: round ? 28 : 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct PillStyle: ButtonStyle {
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(filled ? Color.brand : Color.white.opacity(0.14), in: Capsule())
            .foregroundStyle(.white)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct ActionPills: View {
    @EnvironmentObject var player: PlaybackCoordinator
    let tracks: [Track]
    var body: some View {
        HStack(spacing: 12) {
            Button { player.setShuffle(false); player.start(tracks, at: 0) } label: { Label("Play", systemImage: "play.fill") }
                .buttonStyle(PillStyle(filled: true))
            Button { player.setShuffle(true); player.start(tracks, at: Int.random(in: 0..<tracks.count)) } label: { Label("Shuffle", systemImage: "shuffle") }
                .buttonStyle(PillStyle(filled: false))
        }
        .disabled(tracks.isEmpty)
    }
}

struct SourceBadge: View {
    let source: Source
    var body: some View {
        Text(source == .appleMusic ? "MUSIC" : "LOCAL")
            .font(.system(size: 9, weight: .heavy))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background((source == .appleMusic ? Color.pink : Color.cyan).opacity(0.2), in: Capsule())
            .foregroundStyle(source == .appleMusic ? Color.pink : Color.cyan)
    }
}

struct TrackRow: View {
    let track: Track
    let playing: Bool
    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(track: track, side: 48, radius: 8)
                .overlay {
                    if playing {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.black.opacity(0.5))
                            Image(systemName: "waveform").symbolEffect(.variableColor.iterative).foregroundStyle(Color.brand)
                        }
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.body).foregroundStyle(playing ? Color.brand : .primary).lineLimit(1)
                if !track.artist.isEmpty { Text(track.artist).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            SourceBadge(source: track.source)
        }
        .contentShape(Rectangle())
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
        .buttonStyle(.plain)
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

// MARK: - Playlist / album screens

enum AddTarget {
    case overlay(String)   // Apple Music group: extra local tracks stored on top (Apple's playlists are read-only)
    case playlist(UUID)    // FavMix playlist
}

struct GroupView: View {
    @EnvironmentObject var store: PlaylistStore
    @EnvironmentObject var local: LocalLibrary
    let title: String
    let tracks: [Track]
    var addTarget: AddTarget? = nil
    var onDelete: ((IndexSet) -> Void)? = nil
    @State private var importing = false
    @State private var choosing = false

    private var extras: [Track] {
        guard case .overlay(let key) = addTarget else { return [] }
        let byID = Dictionary(local.tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return (store.extras[key] ?? []).compactMap { byID[$0] }
    }

    private func add(_ ids: [String]) {
        switch addTarget {
        case .overlay(let key): store.addExtras(ids, to: key)
        case .playlist(let id): ids.forEach { store.add($0, to: id) }
        case nil: break
        }
    }

    var body: some View {
        let all = tracks + extras
        List {
            Section {
                VStack(spacing: 8) {
                    ArtworkView(track: all.first, side: 200, radius: 16).shadow(radius: 16, y: 8)
                    Text("\(all.count) songs").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
                ActionPills(tracks: all).listRowSeparator(.hidden)
            }
            Section {
                ForEach(Array(all.enumerated()), id: \.offset) { i, _ in TrackButton(list: all, index: i) }
                    .onDelete { offsets in
                        if let onDelete { onDelete(offsets) }
                        else if case .overlay(let key) = addTarget {
                            for i in offsets where i >= tracks.count { store.removeExtra(all[i].id, from: key) }
                        }
                    }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Backdrop())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if addTarget != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Add MP3s", systemImage: "plus") {
                        Button("Import files…", systemImage: "square.and.arrow.down") { importing = true }
                        Button("Choose from imported…", systemImage: "music.note.list") { choosing = true }
                    }
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { Task { add(await local.importFiles(urls)) } }
        }
        .sheet(isPresented: $choosing) { ImportedPicker(add: add) }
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
            GroupView(title: p.name, tracks: tracks, addTarget: .playlist(id)) { offsets in
                for i in offsets { store.remove(tracks[i].id, from: id) }
            }
        }
    }
}

struct ImportedPicker: View {
    @EnvironmentObject var local: LocalLibrary
    @Environment(\.dismiss) private var dismiss
    let add: ([String]) -> Void
    @State private var picked = Set<String>()

    var body: some View {
        NavigationStack {
            Group {
                if local.tracks.isEmpty {
                    ContentUnavailableView("No imported files yet", systemImage: "music.note", description: Text("Use “Import files…” first."))
                } else {
                    List(local.tracks) { t in
                        Button {
                            if picked.contains(t.id) { picked.remove(t.id) } else { picked.insert(t.id) }
                        } label: {
                            HStack {
                                TrackRow(track: t, playing: false)
                                Image(systemName: picked.contains(t.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(picked.contains(t.id) ? Color.brand : .secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Add MP3s")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(picked.count)") {
                        add(local.tracks.map(\.id).filter(picked.contains))
                        dismiss()
                    }
                    .disabled(picked.isEmpty)
                }
            }
        }
    }
}

// MARK: - Players

struct MiniPlayer: View {
    @EnvironmentObject var player: PlaybackCoordinator
    @Binding var showNow: Bool
    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(track: player.current, side: 44, radius: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.current?.title ?? "").lineLimit(1).font(.subheadline.weight(.semibold))
                Text(player.current?.artist ?? "").lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Play/Pause", systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
            Button("Next", systemImage: "forward.fill") { player.next() }
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .foregroundStyle(.white)
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.12)))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        .contentShape(Rectangle())
        .onTapGesture { showNow = true }
    }
}

struct NowPlayingView: View {
    @EnvironmentObject var player: PlaybackCoordinator
    @State private var art: UIImage?

    var body: some View {
        ZStack {
            Backdrop()
            if let art {
                Image(uiImage: art).resizable().scaledToFill().blur(radius: 70).opacity(0.5).ignoresSafeArea()
            }
            VStack(spacing: 24) {
                Spacer(minLength: 8)
                ArtworkView(track: player.current, side: 300, radius: 20)
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
                if let t = player.current {
                    VStack(spacing: 6) {
                        Text(t.title).font(.title2.bold()).multilineTextAlignment(.center).lineLimit(2)
                        Text(t.artist).font(.title3).foregroundStyle(.secondary)
                        SourceBadge(source: t.source)
                    }
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        SeekBar(time: player.currentTime, duration: t.duration) { player.seek(to: $0) }
                    }
                }
                HStack(spacing: 28) {
                    Button("Shuffle", systemImage: "shuffle") { player.setShuffle(!player.queue.shuffle) }
                        .foregroundStyle(player.queue.shuffle ? Color.brand : .secondary)
                    Button("Previous", systemImage: "backward.fill") { player.previous() }
                    Button("Play/Pause", systemImage: player.isPlaying ? "pause.circle.fill" : "play.circle.fill") { player.toggle() }
                        .font(.system(size: 68))
                    Button("Next", systemImage: "forward.fill") { player.next() }
                    Button("Repeat", systemImage: player.queue.repeatMode == .one ? "repeat.1" : "repeat") { player.cycleRepeat() }
                        .foregroundStyle(player.queue.repeatMode == .off ? .secondary : Color.brand)
                }
                .labelStyle(.iconOnly)
                .font(.title2)
                .foregroundStyle(.white)
                Spacer(minLength: 8)
            }
            .padding(24)
        }
        .task(id: player.current?.id) {
            guard let t = player.current else { return }
            art = await ArtworkCache.image(for: t, side: 300)
        }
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
                    Text("Apple Music subscription tracks are DRM-protected and can only play through Apple’s player; FavMix hands off to it automatically. Local files never use DRM. Gaps between tracks of different engines are short but not zero. Apple’s own playlists are read-only, so MP3s you add to them are stored inside FavMix.")
                        .font(.footnote)
                }
            }
            .navigationTitle("Settings")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
