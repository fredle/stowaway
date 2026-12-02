import SwiftUI

/// What the UI knows about themes: photo counts, index progress, today's theme.
@MainActor final class ThemeModel: ObservableObject {
    enum State { case playable, indexing, notEnough }

    @Published private(set) var counts: [PhotoTheme: Int] = [:]
    @Published private(set) var scanned = 0
    @Published private(set) var total = 0
    @Published private(set) var scanning = false
    @Published private(set) var dailyTheme: PhotoTheme?
    @Published private(set) var accessOK = false

    private var observing = false
    /// DEBUG `-demoThemes`: fixed counts for screenshots; real updates are ignored.
    private var staged = false
    private var configTask: Task<Void, Never>?

    /// A theme can start a full game with at least this many photos.
    static let minimumPhotos = GameRules.photosPerGame

    func count(_ theme: PhotoTheme) -> Int {
        counts[theme, default: 0]
    }

    func isPlayable(_ theme: PhotoTheme) -> Bool {
        count(theme) >= ThemeModel.minimumPhotos
    }

    func state(_ theme: PhotoTheme) -> State {
        if isPlayable(theme) { return .playable }
        if theme.kind == .label && scanning && scanned < total { return .indexing }
        return .notEnough
    }

    /// Today's theme, only when it can be played right now.
    var playableDailyTheme: PhotoTheme? {
        guard let theme = dailyTheme, isPlayable(theme) else { return nil }
        return theme
    }

    /// Called when photo access or the game phase changes: scanning runs only
    /// with photo access and while no game is being played.
    func update(access: PhotoAccess, gameActive: Bool) {
        guard !staged else { return }
        let ok = access == .granted || access == .limited
        accessOK = ok
        let previous = configTask
        configTask = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if ok && !self.observing {
                self.observing = true
                await PhotoIndex.shared.setObserver { [weak self] snapshot in
                    Task { @MainActor [weak self] in self?.apply(snapshot) }
                }
                await PhotoIndex.shared.prepare()
            }
            await PhotoIndex.shared.configure(enabled: ok, paused: gameActive)
            if ok && !gameActive { await self.refreshMetadataCounts() }
        }
    }

    func refreshMetadataCounts() async {
        guard !staged else { return }
        var updated = counts
        for theme in PhotoTheme.metadataThemes {
            updated[theme] = await Task.detached(priority: .utility) { PhotoLibrary.metadataCount(theme) }.value
        }
        counts = updated
        refreshDaily()
    }

    private func apply(_ snapshot: ThemeIndexSnapshot) {
        var updated = counts
        for theme in PhotoTheme.labelThemes {
            updated[theme] = snapshot.counts[theme.rawValue] ?? 0
        }
        counts = updated
        scanned = snapshot.scanned
        total = snapshot.total
        scanning = snapshot.scanning
        refreshDaily()
    }

    private func refreshDaily() {
        let playable = PhotoTheme.allCases.filter { isPlayable($0) }
        let theme = DailyTheme.resolve(playable: playable)
        if theme != dailyTheme { dailyTheme = theme }
    }

    #if DEBUG
    /// `-demoThemes`: pretends photo access with some counts and a scan in progress.
    func debugStage() {
        staged = true
        accessOK = true
        scanned = 620
        total = 2400
        scanning = true
        counts = [.pets: 41, .beach: 12, .food: 14, .nature: 27, .snow: 9, .city: 22, .sunsets: 15,
                  .favourites: 18, .onThisDay: 5, .portraits: 9, .lastYear: 16, .festive: 14]
        refreshDaily()
    }

    /// `-themeDebug`: prints each theme's candidate identifiers (kept/dropped),
    /// then the index progress and per-theme counts a few times.
    func debugDump() async {
        let resolved = ThemeLabels.resolved
        print("THEME labels signature \(resolved.signature)")
        for theme in PhotoTheme.labelThemes {
            print("THEME \(theme.rawValue) kept: \(resolved.kept[theme, default: []].joined(separator: ","))")
            print("THEME \(theme.rawValue) dropped: \(resolved.dropped[theme, default: []].joined(separator: ","))")
        }
        for round in 0..<6 {
            await refreshMetadataCounts()
            let line = PhotoTheme.allCases.map { "\($0.rawValue)=\(count($0))" }.joined(separator: " ")
            print("THEME index \(scanned)/\(total) scanning=\(scanning) access=\(accessOK) daily=\(dailyTheme?.rawValue ?? "none")")
            print("THEME counts \(line)")
            if round < 5 { try? await Task.sleep(nanoseconds: 4_000_000_000) }
        }
    }
    #endif
}
