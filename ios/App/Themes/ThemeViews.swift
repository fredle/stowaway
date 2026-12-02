import SwiftUI

/// The themes screen: one card per theme with its icon, photo count and Play.
@MainActor
struct ThemesView: View {
    @EnvironmentObject private var themes: ThemeModel

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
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
                    ForEach(PhotoTheme.allCases) { theme in
                        ThemeCardView(theme: theme)
                    }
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
}

@MainActor
struct ThemeCardView: View {
    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var themes: ThemeModel
    @ScaledMetric(relativeTo: .caption) private var descriptionHeight: CGFloat = 32
    let theme: PhotoTheme

    var body: some View {
        let state = themes.state(theme)
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: theme.symbol)
                .font(.title2)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text(LocalizedStringKey(theme.nameKey))
                .font(.headline)
                .foregroundStyle(Theme.text)
            Text(LocalizedStringKey(theme.descriptionKey))
                .font(.caption)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: descriptionHeight, alignment: .topLeading)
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
                Task { await session.start(theme: theme) }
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
                }
                Spacer(minLength: 0)
            }
            Button {
                Task { await session.start(theme: theme) }
            } label: {
                Text("home.play")
            }
            .buttonStyle(Theme.PrimaryButtonStyle())
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
