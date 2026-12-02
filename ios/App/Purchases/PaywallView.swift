import StoreKit
import SwiftUI

/// Sheet shown when a locked theme's Play is tapped, or from "Unlock all themes".
/// On success it closes and starts the game the person asked for.
@MainActor
struct PaywallView: View {
    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    let request: Store.PaywallRequest

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                    .padding(.top, 8)
                Text("paywall.title")
                    .font(.system(.title, design: .rounded).weight(.heavy))
                    .multilineTextAlignment(.center)
                Text("paywall.subtitle")
                    .font(.body)
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .leading)],
                          alignment: .leading, spacing: 10) {
                    ForEach(PhotoTheme.allCases) { theme in
                        HStack(spacing: 10) {
                            Image(systemName: theme.symbol)
                                .foregroundStyle(Theme.accent)
                                .frame(width: 24)
                                .accessibilityHidden(true)
                            Text(LocalizedStringKey(theme.nameKey))
                                .font(.subheadline)
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                purchaseArea

                Text("paywall.fine")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)

                Button {
                    dismiss()
                } label: {
                    Text("paywall.notNow")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(Theme.SecondaryButtonStyle())
            }
            .padding(Theme.padding * 1.25)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents([.large])
        .task { await store.loadProduct() }
        .onAppear { store.clearMessages() }
        .onChange(of: store.isUnlocked) { _, unlocked in
            if unlocked { finishUnlocked() }
        }
    }

    @ViewBuilder
    private var purchaseArea: some View {
        VStack(spacing: 12) {
            if let product = store.product {
                Button {
                    Task { await store.purchase() }
                } label: {
                    Text(Theme.format("paywall.buy", product.displayPrice))
                }
                .buttonStyle(Theme.PrimaryButtonStyle(large: true))
                .disabled(store.purchaseState == .purchasing || store.purchaseState == .pending)
            } else if let price = PaywallView.debugPrice {
                // DEBUG only (always nil in Release): the simulator cannot load
                // the product, so App Review screenshots use a staged price.
                Button {} label: { Text(Theme.format("paywall.buy", price)) }
                    .buttonStyle(Theme.PrimaryButtonStyle(large: true))
            } else if store.isLoadingProduct {
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.accent)
                    Text("paywall.loading").foregroundStyle(Theme.secondary)
                }
                .padding(.vertical, 18)
            } else {
                Text("paywall.unavailable")
                    .font(.subheadline)
                    .foregroundStyle(Theme.miss)
                    .multilineTextAlignment(.center)
                Button {
                    Task { await store.loadProduct() }
                } label: {
                    Text("paywall.retry")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(Theme.SecondaryButtonStyle())
            }

            switch store.purchaseState {
            case .idle:
                EmptyView()
            case .purchasing:
                HStack(spacing: 8) {
                    ProgressView().tint(Theme.accent)
                    Text("paywall.purchasing").foregroundStyle(Theme.secondary)
                }
                .font(.subheadline)
            case .pending:
                Text("paywall.pending")
                    .font(.subheadline)
                    .foregroundStyle(Theme.accent)
                    .multilineTextAlignment(.center)
            case .failed(let message):
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.miss)
                    .multilineTextAlignment(.center)
            }

            RestoreButton()
        }
    }

    private func finishUnlocked() {
        let request = request
        store.paywallRequest = nil
        dismiss()
        if let theme = request.theme {
            Task { await session.start(theme: theme, isDailyHunt: request.isDailyHunt) }
        }
    }
}

/// "Restore purchases" with the result line under it.
@MainActor
struct RestoreButton: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        VStack(spacing: 6) {
            Button {
                Task { await store.restore() }
            } label: {
                Text("paywall.restore")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
            }
            .disabled(store.isRestoring)
            if store.isRestoring {
                ProgressView().tint(Theme.accent)
            } else if let note = store.restoreNote {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

extension PaywallView {
    /// `-demoPaywallPrice <text>` (DEBUG builds only) stands in for the App Store price.
    static var debugPrice: String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let at = args.firstIndex(of: "-demoPaywallPrice"), at + 1 < args.count { return args[at + 1] }
        #endif
        return nil
    }
}
