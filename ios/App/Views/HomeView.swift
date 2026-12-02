import SwiftUI

@MainActor
struct HomeView: View {
    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var store: GameStore
    @EnvironmentObject private var book: ShareBook
    @EnvironmentObject private var themes: ThemeModel
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var shared: SharedPhotosCoordinator
    @State private var showPicker = false
    @AppStorage(ShareClient.seenChallengeKey) private var seenChallenge = false
    @AppStorage(Difficulty.storageKey) private var difficultyRaw = Difficulty.normal.rawValue

    private var difficulty: Difficulty { Difficulty(rawValue: difficultyRaw) ?? .normal }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 12) {
                        Image(uiImage: CreatureArt.image(species: Species.all[0], side: 140, silhouette: false, hat: Festive.isInSeason()))
                            .resizable()
                            .scaledToFit()
                            .frame(width: 112, height: 112)
                            .accessibilityHidden(true)
                        Text(verbatim: "Stowaway Hunt")
                            .font(.system(.largeTitle, design: .rounded).weight(.heavy))
                            .multilineTextAlignment(.center)
                        Text("home.tagline")
                            .font(.body)
                            .foregroundStyle(Theme.secondary)
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        Task { await session.start() }
                    } label: {
                        Text("home.play")
                    }
                    .buttonStyle(Theme.PrimaryButtonStyle(large: true))

                    // Only once photo access was refused; before that, Play asks for it.
                    if library.access == .denied {
                        Button {
                            Task { await session.startSamples() }
                        } label: {
                            Label("sample.play", systemImage: "photo.on.rectangle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(Theme.SecondaryButtonStyle())
                    }

                    choosePhotos

                    difficultyPicker

                    if themes.accessOK, let daily = themes.playableDailyTheme {
                        TodayHuntCard(theme: daily)
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
                        StatTileView(value: store.best(for: difficulty), labelKey: "home.best")
                        StatTileView(value: store.streakDays, labelKey: "home.streak")
                        StatTileView(value: store.gamesPlayed, labelKey: "home.games")
                    }

                    NavigationLink {
                        GrownUpsGated { RediscoverView() }
                    } label: {
                        Label("rediscover.title", systemImage: "photo.stack")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(Theme.SecondaryButtonStyle())

                    if themes.accessOK {
                        NavigationLink {
                            ThemesView()
                        } label: {
                            Label("home.themes", systemImage: "sparkle.magnifyingglass")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(Theme.SecondaryButtonStyle())
                    }

                    NavigationLink {
                        CollectionGridView()
                    } label: {
                        Label("home.collection", systemImage: "square.grid.2x2")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(Theme.SecondaryButtonStyle())

                    if !book.entries.isEmpty {
                        NavigationLink {
                            MyChallengesView()
                        } label: {
                            Label("home.challenges", systemImage: "person.2")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(Theme.SecondaryButtonStyle())
                    } else if !seenChallenge {
                        Text("home.challengeHint")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
                            .multilineTextAlignment(.center)
                    }

                    Label("home.privacy", systemImage: "lock.fill")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(Theme.padding * 1.25)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background.ignoresSafeArea())
            .overlay {
                // Light snow in the festive season, over the page but never in the way.
                if Festive.isInSeason() {
                    SnowView(flakes: 22, opacity: 0.6).ignoresSafeArea()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { FeedbackButton() }
            }
            .sheet(isPresented: $showPicker) {
                SharedPhotoPicker { results in
                    showPicker = false
                    shared.importPicked(results)
                }
                .ignoresSafeArea()
            }
        }
    }
}

extension HomeView {
    /// "Choose photos": play on exactly the photos picked (no library access
    /// needed), with a hint that Photos' Share button does the same.
    private var choosePhotos: some View {
        VStack(spacing: 6) {
            Button {
                showPicker = true
            } label: {
                Label("shared.choose", systemImage: "photo.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(Theme.SecondaryButtonStyle())
            .disabled(shared.isImporting)
            Text("shared.chooseHint")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
        }
    }

    /// Easy / Normal / Hard under Play, saved on the device.
    private var difficultyPicker: some View {
        VStack(spacing: 6) {
            Picker(selection: $difficultyRaw) {
                ForEach(Difficulty.allCases) { level in
                    Text(LocalizedStringKey(level.nameKey)).tag(level.rawValue)
                }
            } label: {
                Text("difficulty.title")
            }
            .pickerStyle(.segmented)
            if difficulty == .easy {
                Text("difficulty.easyHint")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

@MainActor
struct StatTileView: View {
    let value: Int
    let labelKey: String

    var body: some View {
        VStack(spacing: 4) {
            Text(verbatim: String(value))
                .font(.system(.title, design: .rounded).weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Theme.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(LocalizedStringKey(labelKey))
                .font(.caption)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .padding(.horizontal, 8)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
