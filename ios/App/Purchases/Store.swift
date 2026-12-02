import StoreKit
import SwiftUI
import UIKit

/// The themes purchase: one non-consumable, "Stowaway Themes". Owns the
/// StoreKit 2 product, the entitlement and the free-trial counters that
/// `ThemeAccess` reads. Created once (`Store.shared`) at app launch so that
/// `Transaction.updates` is listened to from the start.
@MainActor final class Store: ObservableObject {
    static let shared = Store()
    static let productID = "org.highbough.stowaway.themes"

    enum PurchaseState: Equatable {
        case idle
        case purchasing
        case pending
        case failed(String)
    }

    /// A tap on a locked theme (or on "Unlock all themes", theme == nil).
    struct PaywallRequest: Identifiable {
        let id = UUID()
        let theme: PhotoTheme?
        let isDailyHunt: Bool
    }

    @Published private(set) var isUnlocked: Bool
    @Published private(set) var product: Product?
    @Published private(set) var isLoadingProduct = false
    @Published private(set) var purchaseState: PurchaseState = .idle
    @Published private(set) var isRestoring = false
    /// Result of the last restore, shown under the Restore button.
    @Published private(set) var restoreNote: String?
    @Published private(set) var freeThemedGamesLeft: Int
    /// Today's hunt has not been played yet today.
    @Published private(set) var dailyHuntAvailable: Bool
    @Published var paywallRequest: PaywallRequest?

    private static let unlockedCacheKey = "stowaway.themesUnlockedCache"
    private static let dailyPlayedKey = "stowaway.dailyHuntPlayedDay"
    private var updatesTask: Task<Void, Never>?

    private init() {
        let defaults = UserDefaults.standard
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-resetThemeTrial") {
            FreeGameCounter.reset()
            defaults.removeObject(forKey: Store.dailyPlayedKey)
            defaults.removeObject(forKey: Store.unlockedCacheKey)
        }
        #endif
        // The cache only avoids a locked flash at launch; the entitlement check below decides.
        isUnlocked = defaults.bool(forKey: Store.unlockedCacheKey)
        freeThemedGamesLeft = max(0, ThemeAccess.freeThemedGames - FreeGameCounter.read())
        dailyHuntAvailable = defaults.integer(forKey: Store.dailyPlayedKey) != DailyTheme.dayNumber(Date())

        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                await self?.handle(result)
            }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshCounters() }
        }
        Task { [weak self] in
            await self?.refreshEntitlements()
            await self?.loadProduct()
        }
    }

    // MARK: Product and entitlement

    func loadProduct() async {
        guard product == nil, !isLoadingProduct else { return }
        isLoadingProduct = true
        defer { isLoadingProduct = false }
        do {
            product = try await Product.products(for: [Store.productID]).first
        } catch {
            product = nil
        }
    }

    func refreshEntitlements() async {
        var unlocked = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Store.productID,
               transaction.revocationDate == nil {
                unlocked = true
            }
        }
        isUnlocked = unlocked
        UserDefaults.standard.set(unlocked, forKey: Store.unlockedCacheKey)
    }

    private func handle(_ result: VerificationResult<StoreKit.Transaction>) async {
        guard case .verified(let transaction) = result else { return }
        await transaction.finish()
        await refreshEntitlements()
        if purchaseState == .pending || purchaseState == .purchasing { purchaseState = .idle }
    }

    func purchase() async {
        guard let product, purchaseState != .purchasing else { return }
        purchaseState = .purchasing
        do {
            switch try await product.purchase() {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    await transaction.finish()
                    await refreshEntitlements()
                    purchaseState = .idle
                case .unverified:
                    purchaseState = .failed(Theme.loc("paywall.err.unverified"))
                }
            case .pending:
                purchaseState = .pending
            case .userCancelled:
                purchaseState = .idle
            @unknown default:
                purchaseState = .idle
            }
        } catch {
            purchaseState = .failed(error.localizedDescription)
        }
    }

    func restore() async {
        guard !isRestoring else { return }
        isRestoring = true
        restoreNote = nil
        defer { isRestoring = false }
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            restoreNote = Theme.loc(isUnlocked ? "paywall.restored" : "paywall.nothingToRestore")
        } catch {
            restoreNote = error.localizedDescription
        }
    }

    func clearMessages() {
        restoreNote = nil
        if case .failed = purchaseState { purchaseState = .idle }
    }

    // MARK: Free play counters (used by ThemeAccess)

    func refreshCounters() {
        freeThemedGamesLeft = max(0, ThemeAccess.freeThemedGames - FreeGameCounter.read())
        dailyHuntAvailable = UserDefaults.standard.integer(forKey: Store.dailyPlayedKey) != DailyTheme.dayNumber(Date())
    }

    func useFreeGame() {
        FreeGameCounter.write(FreeGameCounter.read() + 1)
        refreshCounters()
    }

    func useDailyHunt() {
        UserDefaults.standard.set(DailyTheme.dayNumber(Date()), forKey: Store.dailyPlayedKey)
        refreshCounters()
    }

    /// Starts a themed game, or shows the paywall when the theme is locked.
    func play(_ theme: PhotoTheme, isDailyHunt: Bool, in session: GameSession) async {
        refreshCounters()
        if ThemeAccess.access(for: theme, isDailyHunt: isDailyHunt) == .locked {
            paywallRequest = PaywallRequest(theme: theme, isDailyHunt: isDailyHunt)
        } else {
            await session.start(theme: theme, isDailyHunt: isDailyHunt)
        }
    }
}

/// How many free themed games were used. The Keychain copy survives a
/// reinstall; UserDefaults is only a cache for when the Keychain cannot be read.
enum FreeGameCounter {
    private static let service = "org.highbough.stowaway"
    private static let account = "freeThemedGamesUsed"
    private static let cacheKey = "stowaway.freeThemedGamesUsed"

    private static var identity: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read() -> Int {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data, let text = String(data: data, encoding: .utf8), let value = Int(text) {
            return max(0, value)
        }
        return max(0, UserDefaults.standard.integer(forKey: cacheKey))
    }

    static func write(_ value: Int) {
        UserDefaults.standard.set(value, forKey: cacheKey)
        let data = Data(String(value).utf8)
        let status = SecItemUpdate(identity as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = identity
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    #if DEBUG
    static func reset() {
        SecItemDelete(identity as CFDictionary)
        UserDefaults.standard.removeObject(forKey: cacheKey)
    }
    #endif
}
