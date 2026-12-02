import Foundation

@MainActor final class GameStore: ObservableObject {
    /// Best score per difficulty (Normal's is the original "bestScore").
    @Published private(set) var bests: [Difficulty: Int]
    @Published private(set) var gamesPlayed: Int
    @Published private(set) var streakDays: Int
    @Published private(set) var found: [String: Int]

    private let defaults = UserDefaults.standard
    private static func bestKey(_ difficulty: Difficulty) -> String {
        difficulty == .normal ? "stowaway.bestScore" : "stowaway.bestScore.(difficulty.rawValue)"
    }
    private let playedKey = "stowaway.gamesPlayed"
    private let streakKey = "stowaway.streakDays"
    private let lastDayKey = "stowaway.lastGameDay"   // start of day, seconds since 1970; 0 = never
    private let foundKey = "stowaway.found"

    init() {
        let d = UserDefaults.standard
        var loaded: [Difficulty: Int] = [:]
        for difficulty in Difficulty.allCases {
            loaded[difficulty] = d.integer(forKey: GameStore.bestKey(difficulty))
        }
        bests = loaded
        gamesPlayed = d.integer(forKey: "stowaway.gamesPlayed")
        found = (d.dictionary(forKey: "stowaway.found") as? [String: Int]) ?? [:]

        let storedStreak = d.integer(forKey: "stowaway.streakDays")
        let lastInterval = d.double(forKey: "stowaway.lastGameDay")
        if lastInterval > 0 {
            let calendar = Calendar.current
            let last = calendar.startOfDay(for: Date(timeIntervalSince1970: lastInterval))
            let today = calendar.startOfDay(for: Date())
            let gap = calendar.dateComponents([.day], from: last, to: today).day ?? 0
            streakDays = gap <= 1 ? storedStreak : 0
        } else {
            streakDays = 0
        }
    }

    func best(for difficulty: Difficulty) -> Int {
        bests[difficulty] ?? 0
    }

    /// A creature found in a friend's challenge: counts for the collection only.
    func recordChallengeFound(_ species: Species) {
        var counts = found
        counts[species.id, default: 0] += 1
        found = counts
        defaults.set(found, forKey: foundKey)
    }

    func record(results: [RoundResult], score: Int, difficulty: Difficulty) {
        gamesPlayed += 1
        if score > best(for: difficulty) { bests[difficulty] = score }

        var counts = found
        for r in results where r.found {
            counts[r.species.id, default: 0] += 1
        }
        found = counts

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let lastInterval = defaults.double(forKey: lastDayKey)
        if lastInterval > 0 {
            let last = calendar.startOfDay(for: Date(timeIntervalSince1970: lastInterval))
            let gap = calendar.dateComponents([.day], from: last, to: today).day ?? 0
            if gap == 0 {
                streakDays = max(streakDays, 1)
            } else if gap == 1 {
                streakDays += 1
            } else {
                streakDays = 1
            }
        } else {
            streakDays = 1
        }

        defaults.set(best(for: difficulty), forKey: GameStore.bestKey(difficulty))
        defaults.set(gamesPlayed, forKey: playedKey)
        defaults.set(streakDays, forKey: streakKey)
        defaults.set(today.timeIntervalSince1970, forKey: lastDayKey)
        defaults.set(found, forKey: foundKey)
    }
}

#if DEBUG
extension GameStore {
    /// Store-screenshot staging: sets the shown stats without touching UserDefaults.
    func debugSet(best: Int, games: Int, streak: Int, found: [String: Int]) {
        bests = [.normal: best]
        gamesPlayed = games
        streakDays = streak
        self.found = found
    }
}
#endif
