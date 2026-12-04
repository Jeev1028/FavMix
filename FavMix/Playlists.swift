import Foundation

/// FavMix's own playlists: may mix Apple Music and local tracks (stored as track ids).
struct UserPlaylist: Codable, Identifiable {
    let id: UUID
    var name: String
    var trackIDs: [String]
}

@MainActor
final class PlaylistStore: ObservableObject {
    @Published private(set) var playlists: [UserPlaylist] = []
    @Published var promptNew = false   // drives the "New Playlist" alert
    @Published private(set) var extras: [String: [String]] = [:] // local tracks mixed into Apple Music playlists, by group id
    var pending: Track?                // track to add once the new playlist is created
    private var url: URL { Paths.support.appendingPathComponent("playlists.json") }

    private var extrasURL: URL { Paths.support.appendingPathComponent("extras.json") }

    init() {
        if let d = try? Data(contentsOf: extrasURL), let x = try? JSONDecoder().decode([String: [String]].self, from: d) { extras = x }
        if let d = try? Data(contentsOf: url), let p = try? JSONDecoder().decode([UserPlaylist].self, from: d) { playlists = p }
    }

    func create(_ name: String) -> UUID {
        let p = UserPlaylist(id: UUID(), name: name.isEmpty ? "Untitled" : name, trackIDs: [])
        playlists.append(p); save()
        return p.id
    }

    func add(_ trackID: String, to id: UUID) { mutate(id) { $0.trackIDs.append(trackID) } }
    func remove(_ trackID: String, from id: UUID) { mutate(id) { if let i = $0.trackIDs.firstIndex(of: trackID) { $0.trackIDs.remove(at: i) } } }
    func delete(at offsets: IndexSet) { playlists.remove(atOffsets: offsets); save() }

    func addExtras(_ ids: [String], to key: String) {
        extras[key, default: []].append(contentsOf: ids.filter { !(extras[key] ?? []).contains($0) })
        saveExtras()
    }
    func removeExtra(_ id: String, from key: String) { extras[key]?.removeAll { $0 == id }; saveExtras() }
    private func saveExtras() { if let d = try? JSONEncoder().encode(extras) { try? d.write(to: extrasURL) } }

    private func mutate(_ id: UUID, _ f: (inout UserPlaylist) -> Void) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        f(&playlists[i]); save()
    }

    private func save() { if let d = try? JSONEncoder().encode(playlists) { try? d.write(to: url) } }
}
