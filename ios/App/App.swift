import SwiftUI

@main
@MainActor
struct StowawayApp: App {
    @StateObject private var library: PhotoLibrary
    @StateObject private var store: GameStore
    @StateObject private var session: GameSession

    init() {
        let library = PhotoLibrary()
        let store = GameStore()
        _library = StateObject(wrappedValue: library)
        _store = StateObject(wrappedValue: store)
        _session = StateObject(wrappedValue: GameSession(library: library, store: store))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(store)
                .environmentObject(session)
        }
    }
}
