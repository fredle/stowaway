import SwiftUI

@main
@MainActor
struct StowawayApp: App {
    @StateObject private var library: PhotoLibrary
    @StateObject private var store: GameStore
    @StateObject private var session: GameSession
    @StateObject private var themes: ThemeModel
    @StateObject private var purchases: Store
    @StateObject private var book: ShareBook
    @StateObject private var coordinator: ShareCoordinator
    @StateObject private var shared: SharedPhotosCoordinator
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let library = PhotoLibrary()
        let store = GameStore()
        let session = GameSession(library: library, store: store)
        _library = StateObject(wrappedValue: library)
        _store = StateObject(wrappedValue: store)
        _session = StateObject(wrappedValue: session)
        _themes = StateObject(wrappedValue: ThemeModel())
        _purchases = StateObject(wrappedValue: Store.shared)
        _book = StateObject(wrappedValue: ShareBook())
        _coordinator = StateObject(wrappedValue: ShareCoordinator(session: session))
        _shared = StateObject(wrappedValue: SharedPhotosCoordinator(session: session))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(store)
                .environmentObject(session)
                .environmentObject(themes)
                .environmentObject(purchases)
                .environmentObject(book)
                .environmentObject(coordinator)
                .environmentObject(shared)
                .onOpenURL { url in
                    // stowaway://shared?batch=... from the share extension; else a challenge link.
                    if !shared.handle(url) {
                        coordinator.handle(url)
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    // Photos shared while the extension could not switch to the app.
                    if phase == .active { shared.checkPending() }
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL {
                        coordinator.handle(url)
                    }
                }
        }
    }
}
