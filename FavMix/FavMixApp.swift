import SwiftUI

@main
@MainActor
struct FavMixApp: App {
    @StateObject private var local = LocalLibrary()
    @StateObject private var store = PlaylistStore()
    @StateObject private var music = AppleMusicLibrary()
    @StateObject private var player: PlaybackCoordinator
    private let system: SystemMedia

    init() {
        let p = PlaybackCoordinator(engines: [.appleMusic: AppleMusicEngine(), .local: LocalEngine()])
        _player = StateObject(wrappedValue: p)
        system = SystemMedia(player: p)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(local)
                .environmentObject(music)
                .environmentObject(store)
                .environmentObject(player)
                .tint(Color.brand)
                .preferredColorScheme(.dark)
        }
    }
}
