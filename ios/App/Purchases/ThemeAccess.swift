import Foundation

/// The single gate every themed Play goes through.
///
/// - Purchased: everything is allowed.
/// - Festive is allowed for everyone from 1 Dec to 6 Jan (`Festive`), and
///   uses up no free game.
/// - Otherwise Today's hunt is allowed once per calendar day (it does not use
///   up a free game), then any theme while free themed games are left.
/// - Otherwise the theme is locked and the paywall is shown.
/// The normal mixed game and friend challenges never come here.
@MainActor enum ThemeAccess {
    static let freeThemedGames = 3

    enum Access: Equatable {
        case allowed
        /// Free play; `left` is the number of free themed games left now.
        case allowedFree(left: Int)
        case locked
    }

    static func access(for theme: PhotoTheme, isDailyHunt: Bool) -> Access {
        let store = Store.shared
        if store.isUnlocked { return .allowed }
        if theme == .festive && Festive.isFree { return .allowed }
        if isDailyHunt && store.dailyHuntAvailable { return .allowedFree(left: store.freeThemedGamesLeft) }
        if store.freeThemedGamesLeft > 0 { return .allowedFree(left: store.freeThemedGamesLeft) }
        return .locked
    }

    /// Called by `GameSession` once round 1 of a themed game is shown.
    static func consume(theme: PhotoTheme, isDailyHunt: Bool) {
        let store = Store.shared
        if store.isUnlocked { return }
        if theme == .festive && Festive.isFree { return }
        if isDailyHunt && store.dailyHuntAvailable {
            store.useDailyHunt()
        } else if store.freeThemedGamesLeft > 0 {
            store.useFreeGame()
        }
    }
}
