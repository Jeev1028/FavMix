import SwiftUI

enum Filter: String, CaseIterable {
    case all = "All", music = "Apple Music", local = "Local"
}

struct ContentView: View {
    @EnvironmentObject var local: LocalLibrary
    @EnvironmentObject var music: AppleMusicLibrary
    @EnvironmentObject var player: PlaybackCoordinator
    @Environment(\.scenePhase) private var phase
    @State private var filter = Filter.all
    @State private var importing = false
    @State private var showSettings = false
    @State private var showNow = false

    private var tracks: [Track] {
        switch filter {
        case .all: music.tracks + local.tracks
        case .music: music.tracks
        case .local: local.tracks
        }
    }

    var body: some View {
        let list = tracks
        NavigationStack {
            List {
                Section {
                    Picker("Show", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text(music.status).font(.footnote).foregroundStyle(.secondary)
                    if let e = player.lastError { Text(e).font(.footnote).foregroundStyle(.red) }
                    Button("Shuffle play", systemImage: "shuffle") {
                        player.setShuffle(true)
                        player.start(list, at: Int.random(in: 0..<list.count))
                    }
                    .disabled(list.isEmpty)
                }
                Section {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                        Button { player.start(list, at: i) } label: {
                            TrackRow(track: t, playing: player.current?.id == t.id)
                        }
                        .tint(.primary)
                        .swipeActions {
                            if t.source == .local {
                                Button("Delete", role: .destructive) { Task { await local.remove(t) } }
                            }
                        }
                    }
                }
            }
            .navigationTitle("FavMix")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Import", systemImage: "square.and.arrow.down") { importing = true }
                }
            }
            .refreshable { await music.reload(); await local.scan() }
            .safeAreaInset(edge: .bottom) {
                if player.current != nil { MiniPlayer(showNow: $showNow) }
            }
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
                Picker("Favorites source", selection: $music.source) {
                    ForEach(FavSource.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                Section("Currently using") { Text(music.status) }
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
