import SwiftUI

@main
struct AudioPlayerApp: App {
    @StateObject private var library: LibraryStore
    @StateObject private var player: PlayerController
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let library = LibraryStore()
        _library = StateObject(wrappedValue: library)
        _player = StateObject(wrappedValue: PlayerController(library: library))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(player)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { player.savePosition() }
        }
    }
}
