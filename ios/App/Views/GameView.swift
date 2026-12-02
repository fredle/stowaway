import SwiftUI

@MainActor
struct GameView: View {
    @EnvironmentObject private var session: GameSession
    @State private var confirmQuit = false

    private var isPlaying: Bool {
        session.phase == .playing
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if let theme = session.theme {
                Label(themeTitle(theme), systemImage: theme.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                    .padding(.bottom, 6)
            }
            if session.isShared {
                Label("shared.label", systemImage: "photo.badge.checkmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                    .padding(.bottom, 6)
            }
            if session.isSample {
                Label("sample.label", systemImage: "photo")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                    .padding(.bottom, 6)
            }
            timerBar
            photoArea
        }
        .background(Theme.background.ignoresSafeArea())
        .confirmationDialog("quit.title", isPresented: $confirmQuit, titleVisibility: .visible) {
            Button("quit.action", role: .destructive) {
                session.quit()
            }
            Button("quit.keep", role: .cancel) {}
        } message: {
            Text("quit.message")
        }
        .onChange(of: session.phase) { _, newPhase in
            if case .roundOver(let found) = newPhase, !found {
                Haptics.timeOut()
            }
        }
    }

    /// Theme name, plus the year the photo was taken in an On this day game.
    private func themeTitle(_ theme: PhotoTheme) -> String {
        guard let round = session.round, let year = session.photoYear(for: round) else { return theme.localizedName }
        return "\(theme.localizedName) · \(year)"
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                confirmQuit = true
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(width: 40, height: 40)
                    .background(Theme.card, in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.text)
            .accessibilityLabel(Text("quit.action"))

            Text(Theme.format("game.round", session.roundIndex + 1, session.roundCount))
                .font(.headline)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Spacer(minLength: 8)

            Text(verbatim: String(session.score))
                .font(.system(.title3, design: .rounded).weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Theme.accent)
                .lineLimit(1)

            if session.difficulty.hasHintButton {
                Button {
                    session.useHint()
                } label: {
                    Label("game.hint", systemImage: "lightbulb")
                }
                .buttonStyle(Theme.SecondaryButtonStyle())
                .disabled(!isPlaying || session.hintCentre != nil)
            }
        }
        .padding(.horizontal, Theme.padding)
        .padding(.vertical, 8)
    }

    // MARK: Timer bar

    private var timerBar: some View {
        let fraction = max(0, min(1, session.timeLeft / session.roundSeconds))
        let low = session.timeLeft <= 8
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.card)
                Capsule()
                    .fill(low ? Theme.miss : Theme.accent)
                    .frame(width: geo.size.width * CGFloat(fraction))
                    .animation(.linear(duration: 0.15), value: fraction)
            }
        }
        .frame(height: 10)
        .padding(.horizontal, Theme.padding)
        .padding(.bottom, 8)
        .accessibilityHidden(true)
    }

    // MARK: Photo

    @ViewBuilder
    private var photoArea: some View {
        ZStack(alignment: .bottom) {
            if let round = session.round {
                ZoomablePhotoView(
                    image: round.image,
                    roundID: round.id,
                    acceptsTaps: isPlaying,
                    hintRing: hintRing(for: round),
                    revealRing: revealRing(for: round),
                    glowRing: glowRing(for: round),
                    gentleMiss: session.difficulty == .easy,
                    onTap: { point, minRadius in
                        let hit = session.tap(at: point, minRadius: minRadius)
                        if hit {
                            Haptics.found()
                        } else {
                            Haptics.miss()
                        }
                        return hit
                    }
                )
                .background(Color.black)
            } else {
                Color.black
                ProgressView().tint(Theme.accent)
            }

            // Festive find moment: a little snow over the photo (still when Reduce Motion is on).
            if session.theme == .festive, case .roundOver(true) = session.phase {
                SnowView(flakes: 30, opacity: 0.8)
                    .transition(.opacity)
            }

            if case .roundOver(let found) = session.phase, let round = session.round {
                resultCard(found: found, round: round)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func hintRing(for round: PreparedRound) -> ZoomablePhotoView.Ring? {
        guard let centre = session.hintCentre else { return nil }
        return ZoomablePhotoView.Ring(center: centre,
                                      radius: GameRules.hintRadiusFraction * Double(round.pixelWidth))
    }

    /// Easy: after 15 s the area around the creature glows (no cost, no button).
    private func glowRing(for round: PreparedRound) -> ZoomablePhotoView.Ring? {
        guard session.glowing, isPlaying else { return nil }
        let radius = max(round.target.radius * 2.5, 0.07 * Double(round.pixelWidth))
        return ZoomablePhotoView.Ring(center: CGPoint(x: round.target.x, y: round.target.y), radius: radius)
    }

    private func revealRing(for round: PreparedRound) -> ZoomablePhotoView.Ring? {
        guard case .roundOver = session.phase else { return nil }
        return ZoomablePhotoView.Ring(center: CGPoint(x: round.target.x, y: round.target.y),
                                      radius: round.target.radius * 1.3)
    }

    // MARK: Result card

    private func resultCard(found: Bool, round: PreparedRound) -> some View {
        let name = Theme.loc(round.target.species.nameKey)
        let isLast = session.roundIndex + 1 >= session.roundCount
        let message: String
        if found, let result = session.results.last {
            message = Theme.format("game.found", name, result.seconds, session.lastPoints)
        } else {
            message = Theme.format("game.timeUp", name)
        }
        return VStack(spacing: 12) {
            Text(message)
                .font(.headline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.text)
            if let context = session.challenge {
                if let sender = context.senderSeconds {
                    let who = context.senderName.isEmpty ? Theme.loc("challenge.friend") : context.senderName
                    Text(Theme.format("challenge.senderTime", who, sender))
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center)
                }
                Text("challenge.resultSent")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    Task { await session.start() }
                } label: {
                    Text("challenge.playFull")
                }
                .buttonStyle(Theme.PrimaryButtonStyle())
                Button {
                    session.quit()
                } label: {
                    Text("challenge.done")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(Theme.SecondaryButtonStyle())
            } else {
                // Shared photos were chosen to be sent: offer it even after a miss.
                if found || session.isShared {
                    ChallengeButtonView(round: round, foundSeconds: found ? session.results.last?.seconds : nil)
                        .id(round.id)
                }
                Button {
                    Task { await session.next() }
                } label: {
                    Text(LocalizedStringKey(isLast ? "game.results" : "game.next"))
                }
                .buttonStyle(Theme.PrimaryButtonStyle())
            }
        }
        .padding(16)
        .background(Theme.card.opacity(0.96), in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .padding(12)
    }
}
