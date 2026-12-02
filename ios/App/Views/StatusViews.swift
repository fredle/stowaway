import SwiftUI
import UIKit

/// A centred icon, title and explanation with action buttons underneath.
@MainActor
struct MessageScreenView<Actions: View>: View {
    let systemImage: String
    let titleKey: String
    let bodyKey: String?
    let actions: Actions

    init(systemImage: String, titleKey: String, bodyKey: String? = nil,
         @ViewBuilder actions: () -> Actions) {
        self.systemImage = systemImage
        self.titleKey = titleKey
        self.bodyKey = bodyKey
        self.actions = actions()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: systemImage)
                    .font(.system(size: 56))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text(LocalizedStringKey(titleKey))
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                if let bodyKey = bodyKey {
                    Text(LocalizedStringKey(bodyKey))
                        .font(.body)
                        .foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center)
                }
                VStack(spacing: 12) {
                    actions
                }
                .padding(.top, 8)
            }
            .padding(Theme.padding * 1.5)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// Shown while the first (or next) photo is being prepared.
@MainActor
struct PreparingView: View {
    @EnvironmentObject private var session: GameSession

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            ProgressView()
                .progressViewStyle(.circular)
                .controlSize(.large)
                .tint(Theme.accent)
            Text("prep.title")
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            Text("prep.body")
                .font(.body)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            Button {
                session.quit()
            } label: {
                Text("common.quit")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(Theme.SecondaryButtonStyle())
        }
        .padding(Theme.padding * 1.5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
    }
}

/// Photo access was denied.
@MainActor
struct NoAccessView: View {
    @EnvironmentObject private var session: GameSession

    var body: some View {
        MessageScreenView(systemImage: "photo.on.rectangle.angled",
                          titleKey: "noaccess.title",
                          bodyKey: "noaccess.body") {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text("noaccess.button")
            }
            .buttonStyle(Theme.PrimaryButtonStyle())
            SamplePlayButton()
            Button {
                session.quit()
            } label: {
                Text("common.back")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(Theme.SecondaryButtonStyle())
        }
    }
}

/// "Play with sample photos": a game from the bundled pack, no photo access needed.
@MainActor
struct SamplePlayButton: View {
    @EnvironmentObject private var session: GameSession

    var body: some View {
        Button {
            Task { await session.startSamples() }
        } label: {
            Label("sample.play", systemImage: "photo.on.rectangle")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(Theme.PrimaryButtonStyle())
    }
}

/// Access is fine but there is nothing usable to play with.
@MainActor
struct NoPhotosView: View {
    @EnvironmentObject private var session: GameSession

    var body: some View {
        MessageScreenView(systemImage: "photo",
                          titleKey: "nophotos.title",
                          bodyKey: "nophotos.body") {
            SamplePlayButton()
            Button {
                session.quit()
            } label: {
                Text("common.back")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(Theme.SecondaryButtonStyle())
        }
    }
}
