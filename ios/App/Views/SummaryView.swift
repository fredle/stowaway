import SwiftUI
import UIKit

@MainActor
struct SummaryView: View {
    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var store: GameStore
    @EnvironmentObject private var purchases: Store
    @State private var gatePassed = false

    @ScaledMetric(relativeTo: .largeTitle) private var scoreSize: CGFloat = 64
    @State private var crops: [CropItem] = []

    struct CropItem: Identifiable {
        let id = UUID()
        let image: UIImage?
        let result: RoundResult
        let round: PreparedRound
    }

    private var foundResults: [RoundResult] {
        session.results.filter { $0.found }
    }

    private var isNewBest: Bool {
        !session.isShared && session.score > 0 && session.score == store.best(for: session.difficulty)
    }

    private var averageText: String {
        let found = foundResults
        guard !found.isEmpty else { return Theme.loc("summary.avgNone") }
        let average = found.reduce(0.0) { $0 + $1.seconds } / Double(found.count)
        return Theme.format("summary.avg", average)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text("summary.title")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Theme.secondary)

                if let theme = session.theme {
                    Label(theme.localizedName, systemImage: theme.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }

                if isNewBest {
                    Label("summary.newBest", systemImage: "star.fill")
                        .font(.headline)
                        .foregroundStyle(Theme.accentText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Theme.accent, in: Capsule())
                }

                VStack(spacing: 2) {
                    Text(verbatim: String(session.score))
                        .font(.system(size: scoreSize, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text("summary.score")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                    Text(Theme.format("summary.best", Theme.loc(session.difficulty.nameKey), store.best(for: session.difficulty)))
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondary)
                        .padding(.top, 2)
                }

                VStack(spacing: 4) {
                    Text(Theme.format("summary.found", foundResults.count, session.results.count))
                        .font(.title3.weight(.semibold))
                    Text(averageText)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
                .multilineTextAlignment(.center)

                Text("summary.spots")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(crops) { item in
                        cropCell(item)
                    }
                }
            }
            .padding(Theme.padding)
        }
        .background(Theme.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button {
                    Task {
                        if let theme = session.theme {
                            await purchases.play(theme, isDailyHunt: false, in: session)
                        } else if session.isSample {
                            await session.startSamples()
                        } else if let batch = session.sharedBatch {
                            await session.startShared(batch)
                        } else {
                            await session.start()
                        }
                    }
                } label: {
                    Text("summary.playAgain")
                }
                .buttonStyle(Theme.PrimaryButtonStyle())
                Button {
                    session.quit()
                } label: {
                    Text("summary.home")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(Theme.SecondaryButtonStyle())
            }
            .padding(.horizontal, Theme.padding)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(Theme.background)
        }
        .onAppear(perform: buildCrops)
    }

    private func cropCell(_ item: CropItem) -> some View {
        VStack(spacing: 6) {
            Group {
                if let image = item.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Theme.card
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(item.result.found ? Theme.accent : Theme.border, lineWidth: item.result.found ? 2 : 1)
            )
            if let year = session.photoYear(for: item.round) {
                Text(verbatim: year)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                Text(LocalizedStringKey(item.result.species.nameKey))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if item.result.found {
                    Text(Theme.format("summary.time", item.result.seconds))
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Theme.accent)
                } else {
                    Text("summary.missed")
                        .font(.subheadline)
                        .foregroundStyle(Theme.miss)
                        .lineLimit(1)
                }
            }
            ChallengeButtonView(round: item.round, foundSeconds: item.result.found ? item.result.seconds : nil,
                                gatePassed: $gatePassed)
                .font(.footnote)
        }
    }

    // MARK: Crops

    private func buildCrops() {
        let results = session.results
        let rounds = session.finishedRounds
        var items: [CropItem] = []
        for index in 0..<min(results.count, rounds.count) {
            items.append(CropItem(image: SummaryView.crop(rounds[index]), result: results[index], round: rounds[index]))
        }
        crops = items
    }

    /// A square crop around the target: about 2.2 x its size, at least 160 px, clamped to the image.
    private static func crop(_ round: PreparedRound) -> UIImage? {
        guard let cgImage = round.image.cgImage else { return nil }
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let wanted = max(CGFloat(round.target.size) * 2.2, 160)
        let side = min(wanted, min(width, height))
        guard side > 0 else { return nil }
        let x = min(max(CGFloat(round.target.x) - side / 2, 0), width - side)
        let y = min(max(CGFloat(round.target.y) - side / 2, 0), height - side)
        let rect = CGRect(x: x.rounded(), y: y.rounded(), width: side.rounded(), height: side.rounded())
        guard let cropped = cgImage.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped)
    }
}
