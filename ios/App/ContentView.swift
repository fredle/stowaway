import SwiftUI

/// Root: shows the screen for the current game phase.
@MainActor
struct ContentView: View {
    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var coordinator: ShareCoordinator
    @EnvironmentObject private var shared: SharedPhotosCoordinator
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var themes: ThemeModel
    @EnvironmentObject private var purchases: Store
    #if DEBUG
    @EnvironmentObject private var store: GameStore
    #endif

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            #if DEBUG
            if let at = ProcessInfo.processInfo.arguments.firstIndex(of: "-stowawayImg"), at + 1 < ProcessInfo.processInfo.arguments.count, case let paths = ProcessInfo.processInfo.arguments[at + 1] {
                DebugHidingView(paths: paths.split(separator: ",").map(String.init))
            } else if let at = ProcessInfo.processInfo.arguments.firstIndex(of: "-scorePhotos"), at + 1 < ProcessInfo.processInfo.arguments.count, case let paths = ProcessInfo.processInfo.arguments[at + 1] {
                DebugScoreView(paths: paths.split(separator: ",").map(String.init))
            } else if let at = ProcessInfo.processInfo.arguments.firstIndex(of: "-demoRediscover"), at + 1 < ProcessInfo.processInfo.arguments.count {
                DebugRediscoverView(mode: ProcessInfo.processInfo.arguments[at + 1])
            } else if let at = ProcessInfo.processInfo.arguments.firstIndex(of: "-demoThemes"), at + 1 < ProcessInfo.processInfo.arguments.count {
                if ProcessInfo.processInfo.arguments[at + 1] == "home" {
                    HomeView()
                } else {
                    NavigationStack { ThemesView() }
                }
            } else if ProcessInfo.processInfo.arguments.contains("-demoPaywallPrice") {
                PaywallView(request: Store.PaywallRequest(theme: nil, isDailyHunt: false))
            } else if let at = ProcessInfo.processInfo.arguments.firstIndex(of: "-demo"), at + 1 < ProcessInfo.processInfo.arguments.count, ProcessInfo.processInfo.arguments[at + 1] == "collection" {
                NavigationStack { CollectionGridView() }
            } else {
                screen
            }
            #else
            screen
            #endif
        }
        .animation(.easeInOut(duration: 0.2), value: session.phase)
        // The photo index scans only with photo access and while no game is on screen.
        .task { syncThemes() }
        .onChange(of: session.phase) { _, _ in syncThemes() }
        .onChange(of: library.access) { _, _ in syncThemes() }
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .sheet(item: $purchases.paywallRequest) { request in
            GrownUpsGated(inSheet: true) { PaywallView(request: request) }
                .environmentObject(purchases)
                .environmentObject(session)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
        .background { sharedPhotosPrompts }
        .overlay {
            if coordinator.isLoading || shared.isImporting {
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large).tint(Theme.accent)
                        Text(LocalizedStringKey(shared.isImporting ? "shared.loading" : "challenge.loading"))
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                    }
                    .padding(24)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                }
            }
        }
        .alert("challenge.err.title",
               isPresented: Binding(get: { coordinator.problemMessage != nil },
                                    set: { if !$0 { coordinator.problemMessage = nil } })) {
            Button("common.ok", role: .cancel) {}
        } message: {
            Text(coordinator.problemMessage ?? "")
        }
        .confirmationDialog("challenge.leave.title",
                            isPresented: Binding(get: { coordinator.pendingID != nil },
                                                 set: { if !$0 { coordinator.pendingID = nil } }),
                            titleVisibility: .visible) {
            if let id = coordinator.pendingID {
                Button("challenge.leave.action", role: .destructive) {
                    coordinator.confirmLeave(id: id)
                }
            }
            Button("quit.keep", role: .cancel) {
                coordinator.cancelLeave()
            }
        } message: {
            Text("challenge.leave.message")
        }
        #if DEBUG
        // Simulator smoke test: `-autoplay` starts a game without a tap.
        .task {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-autoplay") { await session.start() }
            // `-samples`: starts a game from the bundled sample photos (no photo access).
            if args.contains("-samples") { await session.startSamples() }
            if args.contains("-demoThemes") { themes.debugStage() }
            // `-themeDebug`: prints theme label identifiers (kept/dropped), index progress and counts.
            if args.contains("-themeDebug") { await themes.debugDump() }
            // Store screenshots: `-demo hunt|hint|found|summary|collection -demoPhotos a.jpg,b.jpg,...`
            if let at = args.firstIndex(of: "-demo"), at + 1 < args.count {
                let screen = args[at + 1]
                if screen == "collection" {
                    store.debugSet(best: 1380, games: 7, streak: 3, found: ["moss": 4, "ember": 2, "plum": 1])
                } else if let p = args.firstIndex(of: "-demoPhotos"), p + 1 < args.count {
                    let photos = args[p + 1].split(separator: ",").compactMap { UIImage(contentsOfFile: String($0)) }
                    var rounds: [PreparedRound] = []
                    let wanted = screen == "summary" ? 8 : 1
                    var attempts = 0
                    while rounds.count < wanted && attempts < 40, !photos.isEmpty {
                        let photo = photos[(screen == "summary" ? attempts : 0) % photos.count]
                        attempts += 1
                        guard let r = await RoundBuilder.build(from: photo) else { continue }
                        if screen == "found" && r.target.species.id != "plum" && attempts < 25 { continue }
                        rounds.append(r)
                    }
                    store.debugSet(best: 1380, games: 7, streak: 3, found: ["moss": 4, "ember": 2, "plum": 1])
                    session.debugStage(screen, rounds: rounds)
                }
            }
            // `-sharedBatch N`: N bundled sample photos arrive as if shared from Photos.
            if let at = args.firstIndex(of: "-sharedBatch") {
                let n = at + 1 < args.count ? Int(args[at + 1]) ?? 3 : 3
                await shared.debugSimulateShare(count: n)
            }
            // `-openLink <url>` opens a challenge link as if it was tapped.
            if let at = args.firstIndex(of: "-openLink"), at + 1 < args.count, let url = URL(string: args[at + 1]) {
                coordinator.handle(url)
            }
        }
        #endif
    }

    /// Photos shared in during a game, and photos that could not be read.
    private var sharedPhotosPrompts: some View {
        Color.clear
            .alert("shared.err.title",
                   isPresented: $shared.failed) {
                Button("common.ok", role: .cancel) {}
            } message: {
                Text("shared.err.message")
            }
            .confirmationDialog("challenge.leave.title",
                                isPresented: Binding(get: { shared.pendingBatch != nil },
                                                     set: { if !$0 { shared.cancelLeave() } }),
                                titleVisibility: .visible) {
                if let batch = shared.pendingBatch {
                    Button("shared.leave.action", role: .destructive) {
                        shared.confirmLeave(batch)
                    }
                }
                Button("quit.keep", role: .cancel) {
                    shared.cancelLeave()
                }
            } message: {
                Text("shared.leave.message")
            }
    }

    private func syncThemes() {
        themes.update(access: library.access, gameActive: session.phase != .idle)
    }

    @ViewBuilder
    private var screen: some View {
        switch session.phase {
        case .idle:
            HomeView()
        case .preparing:
            PreparingView()
        case .playing, .roundOver:
            GameView()
        case .finished:
            SummaryView()
        case .failed(let failure):
            if failure == .noAccess {
                NoAccessView()
            } else {
                NoPhotosView()
            }
        }
    }
}

#if DEBUG
/// `-demoRediscover list|section|viewer -demoPhotos a.jpg,b.jpg,...`: Rediscover
/// with staged sections built from image files (the simulator has no photo access).
private struct DebugRediscoverView: View {
    let mode: String
    @StateObject private var model = RediscoverModel()
    @State private var ready = false

    var body: some View {
        ZStack {
            if ready {
                switch mode {
                case "section":
                    NavigationStack { RediscoverSectionView(info: model.sections[0]) }
                case "viewer":
                    RediscoverViewer(photos: model.sections[0].photos, start: 1)
                default:
                    NavigationStack { RediscoverView(model: model) }
                }
            }
        }
        .task {
            let args = ProcessInfo.processInfo.arguments
            guard let p = args.firstIndex(of: "-demoPhotos"), p + 1 < args.count else { return }
            let images = args[p + 1].split(separator: ",").compactMap { UIImage(contentsOfFile: String($0)) }
            model.debugStage(images: images)
            ready = !model.sections.isEmpty
        }
    }
}

/// `-scorePhotos a.jpg,b.jpg`: lists each file with its smart-pick score.
private struct DebugScoreView: View {
    let paths: [String]
    @State private var lines: [String] = ["scoring"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption.monospaced()).foregroundStyle(.white)
                }
            }
            .padding()
        }
        .task {
            var out: [String] = []
            for path in paths {
                let name = (path as NSString).lastPathComponent
                guard let image = UIImage(contentsOfFile: path) else {
                    out.append("\(name): unreadable")
                    continue
                }
                let s = await Task.detached { PhotoScorer.score(image: image) }.value
                out.append(String(format: "%@: score %.2f reject %@ (%@)", name, s.score, s.reject ? "YES" : "no", s.reason))
            }
            for line in out { print("SCORE " + line) }
            lines = out
        }
    }
}

/// Simulator smoke test for the hiding code: set STOWAWAY_IMG to image file
/// paths (comma-separated) and each is shown with its creature and a ring
/// around the tap target.
private struct DebugHidingView: View {
    let paths: [String]
    @State private var images: [UIImage] = []
    @State private var note = "building"

    var body: some View {
        VStack(spacing: 6) {
            Text(note).font(.caption).foregroundStyle(.white)
            ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                Image(uiImage: image).resizable().scaledToFit()
            }
        }
        .task {
            var notes: [String] = []
            for path in paths {
                guard let photo = UIImage(contentsOfFile: path) else { notes.append("unreadable"); continue }
                let started = Date()
                guard let round = await RoundBuilder.build(from: photo) else { notes.append("nil"); continue }
                let t = round.target
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let marked = UIGraphicsImageRenderer(size: round.image.size, format: format).image { ctx in
                    round.image.draw(at: .zero)
                    UIColor.red.setStroke()
                    let r = t.radius * 1.3
                    let ring = UIBezierPath(ovalIn: CGRect(x: t.x - r, y: t.y - r, width: 2 * r, height: 2 * r))
                    ring.lineWidth = 4
                    ring.stroke()
                    _ = ctx
                }
                images.append(marked)
                notes.append("\(t.species.id) \(t.behind ? "behind" : "open") \(t.size)px \(Int(Date().timeIntervalSince(started) * 1000))ms")
            }
            note = notes.joined(separator: " | ")
        }
    }
}
#endif
