import SwiftUI

/// The themes screen: one card per theme with its icon, photo count and Play.
@MainActor
struct ThemesView: View {
    @EnvironmentObject private var themes: ThemeModel
    @EnvironmentObject private var store: Store

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if !store.isUnlocked {
                    unlockBanner
                }
                if themes.scanning && themes.scanned < themes.total {
                    VStack(spacing: 6) {
                        ProgressView(value: Double(themes.scanned), total: Double(max(themes.total, 1)))
                            .tint(Theme.accent)
                        Text(Theme.format("themes.progress", themes.scanned, themes.total))
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(Theme.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12, alignment: .top)], spacing: 12) {
                    ForEach(orderedThemes) { theme in
                        ThemeCardView(theme: theme)
                    }
                }
                if !store.isUnlocked {
                    RestoreButton()
                }
            }
            .padding(Theme.padding)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(Text("home.themes"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await themes.refreshMetadataCounts() }
    }

    /// Festive first while it is in season; otherwise in declaration order.
    private var orderedThemes: [PhotoTheme] {
        let all = PhotoTheme.allCases
        guard Festive.isInSeason() else { return all }
        return [.festive] + all.filter { $0 != .festive }
    }

    /// Free games left (or none), and the way into the paywall.
    private var unlockBanner: some View {
        VStack(spacing: 10) {
            if Festive.isFree {
                Text(Theme.format("festive.banner", Festive.endDateText()))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .multilineTextAlignment(.center)
            }
            if store.freeThemedGamesLeft > 0 {
                Text(Theme.format("themes.freeLeft", store.freeThemedGamesLeft))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.accent)
            }
            Button {
                store.paywallRequest = Store.PaywallRequest(theme: nil, isDailyHunt: false)
            } label: {
                Label("paywall.title", systemImage: "lock.open.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(Theme.SecondaryButtonStyle())
        }
    }
}

@MainActor
struct ThemeCardView: View {
    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var themes: ThemeModel
    @EnvironmentObject private var store: Store
    @ScaledMetric(relativeTo: .caption) private var descriptionHeight: CGFloat = 32
    let theme: PhotoTheme

    var body: some View {
        let state = themes.state(theme)
        let locked = ThemeAccess.access(for: theme, isDailyHunt: false) == .locked
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: theme.symbol)
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                if locked {
                    Image(systemName: "lock.fill")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                        .accessibilityLabel(Text("themes.locked"))
                }
            }
            Text(LocalizedStringKey(theme.nameKey))
                .font(.headline)
                .foregroundStyle(Theme.text)
            Text(LocalizedStringKey(theme.descriptionKey))
                .font(.caption)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: descriptionHeight, alignment: .topLeading)
            if theme == .festive, !store.isUnlocked, Festive.isFree {
                Text(Festive.freeUntilText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }
            Spacer(minLength: 0)
            switch state {
            case .playable:
                Text(Theme.format("themes.found", themes.count(theme)))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondary)
            case .indexing:
                Text("themes.looking")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
            case .notEnough:
                Text("themes.notEnough")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
            }
            Button {
                Task { await store.play(theme, isDailyHunt: false, in: session) }
            } label: {
                Text("home.play")
            }
            .buttonStyle(Theme.PrimaryButtonStyle())
            .disabled(state != .playable)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .opacity(state == .playable ? 1 : 0.6)
        .accessibilityElement(children: .contain)
    }
}

/// "Today's hunt: <theme>" with a Play button, shown on Home.
@MainActor
struct TodayHuntCard: View {
    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var store: Store
    let theme: PhotoTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: theme.symbol)
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(Theme.background, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Theme.format("home.todayHunt", theme.localizedName))
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                    Text(LocalizedStringKey(theme.descriptionKey))
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                    if let badge = badgeText {
                        Text(badge)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
                }
                Spacer(minLength: 0)
                if locked {
                    Image(systemName: "lock.fill")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                        .accessibilityLabel(Text("themes.locked"))
                }
            }
            Button {
                Task { await store.play(theme, isDailyHunt: true, in: session) }
            } label: {
                Text("home.play")
            }
            .buttonStyle(Theme.PrimaryButtonStyle())
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var locked: Bool {
        ThemeAccess.access(for: theme, isDailyHunt: true) == .locked
    }

    /// "Free today" while the daily game is unplayed, else the free games left.
    private var badgeText: String? {
        guard !store.isUnlocked else { return nil }
        if theme == .festive, Festive.isFree { return Festive.freeUntilText }
        if store.dailyHuntAvailable { return Theme.loc("themes.freeToday") }
        if store.freeThemedGamesLeft > 0 { return Theme.format("themes.freeLeft", store.freeThemedGamesLeft) }
        return nil
    }
}
