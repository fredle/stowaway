import SwiftUI

/// Root: shows the screen for the current game phase.
@MainActor
struct ContentView: View {
    @EnvironmentObject private var session: GameSession

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            #if DEBUG
            if let at = ProcessInfo.processInfo.arguments.firstIndex(of: "-stowawayImg"), at + 1 < ProcessInfo.processInfo.arguments.count, case let paths = ProcessInfo.processInfo.arguments[at + 1] {
                DebugHidingView(paths: paths.split(separator: ",").map(String.init))
            } else {
                screen
            }
            #else
            screen
            #endif
        }
        .animation(.easeInOut(duration: 0.2), value: session.phase)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        #if DEBUG
        // Simulator smoke test: `-autoplay` starts a game without a tap.
        .task {
            if ProcessInfo.processInfo.arguments.contains("-autoplay") { await session.start() }
        }
        #endif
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
