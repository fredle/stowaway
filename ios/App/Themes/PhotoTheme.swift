import Foundation
import Vision

/// A themed hunt: the game's photos come from one theme instead of the whole
/// library. Ids are stable (they are stored in the on-device index and in
/// UserDefaults); names and descriptions are localised under
/// "theme.<id>.name" and "theme.<id>.desc".
enum PhotoTheme: String, CaseIterable, Identifiable, Sendable {
    // Found from Vision classification labels (needs the photo index).
    case pets, beach, food, nature, snow, city, sunsets
    // Found from PhotoKit metadata alone (instant).
    case favourites, portraits, onThisDay, lastYear

    enum Kind { case label, metadata }
    enum Tier { case free, pro }

    var id: String { rawValue }

    var kind: Kind {
        switch self {
        case .pets, .beach, .food, .nature, .snow, .city, .sunsets: return .label
        case .favourites, .portraits, .onThisDay, .lastYear: return .metadata
        }
    }

    var tier: Tier {
        switch self {
        case .pets, .beach, .food, .nature, .favourites, .onThisDay: return .free
        case .snow, .city, .sunsets, .portraits, .lastYear: return .pro
        }
    }

    var symbol: String {
        switch self {
        case .pets: return "pawprint.fill"
        case .beach: return "beach.umbrella.fill"
        case .food: return "fork.knife"
        case .nature: return "leaf.fill"
        case .snow: return "snowflake"
        case .city: return "building.2.fill"
        case .sunsets: return "sunset.fill"
        case .favourites: return "heart.fill"
        case .portraits: return "person.crop.circle.fill"
        case .onThisDay: return "calendar"
        case .lastYear: return "clock.arrow.circlepath"
        }
    }

    var nameKey: String { "theme.\(rawValue).name" }
    var descriptionKey: String { "theme.\(rawValue).desc" }
    var localizedName: String { Theme.loc(nameKey) }

    static var labelThemes: [PhotoTheme] { allCases.filter { $0.kind == .label } }
    static var metadataThemes: [PhotoTheme] { allCases.filter { $0.kind == .metadata } }

    // MARK: Label themes

    /// A photo matches when any of the theme's labels reaches this confidence.
    var threshold: Float {
        switch self {
        case .pets: return 0.3
        case .beach: return 0.3
        case .food: return 0.3
        case .nature: return 0.3
        case .snow: return 0.3
        case .city: return 0.3
        case .sunsets: return 0.3
        case .favourites, .portraits, .onThisDay, .lastYear: return 1
        }
    }

    /// Candidate Vision identifiers per label theme. Only those in
    /// `VNClassifyImageRequest.supportedIdentifiers()` are used at runtime.
    var candidateIdentifiers: [String] {
        switch self {
        case .pets:
            return ["dog", "puppy", "cat", "adult_cat", "kitten", "pet", "hamster", "rabbit", "bulldog",
                    "retriever", "dachshund", "sheepdog", "goldfish"]
        case .beach:
            return ["beach", "ocean", "sea", "shore", "shoreline", "coast", "sand", "seashell", "pier"]
        case .food:
            return ["food", "dessert", "meal", "breakfast", "lunch", "dinner", "fruit", "vegetable", "bread",
                    "cake", "pizza", "pasta", "salad", "sandwich", "sushi", "hamburger", "soup", "steak",
                    "pastry", "cookie", "donut", "ice_cream"]
        case .nature:
            return ["mountain", "forest", "flower", "plant", "landscape", "nature", "tree", "hill", "valley",
                    "meadow", "lake", "waterfall", "grass", "garden", "cliff", "canyon"]
        case .snow:
            return ["snow", "winter", "winter_sport", "skiing", "snowboarding", "snowman", "snowmobile",
                    "ski_equipment", "ice", "iceberg", "glacier", "blizzard"]
        case .city:
            return ["building", "street", "skyscraper", "cityscape", "city", "skyline", "urban", "architecture",
                    "bridge", "tower", "road", "alley"]
        case .sunsets:
            return ["sunset_sunrise", "sunset", "sunrise", "dusk", "dawn", "twilight", "evening"]
        case .favourites, .portraits, .onThisDay, .lastYear:
            return []
        }
    }
}

/// The candidate tables reduced to what this OS's classifier really knows.
enum ThemeLabels {
    struct Resolved: Sendable {
        var kept: [PhotoTheme: [String]] = [:]
        var dropped: [PhotoTheme: [String]] = [:]
        /// identifier -> label themes that list it.
        var lookup: [String: [PhotoTheme]] = [:]
        /// Changes when the usable labels change (classifier revision), so the index is rebuilt.
        var signature = ""
    }

    static let resolved: Resolved = {
        let request = VNClassifyImageRequest()
        let supported: Set<String>? = (try? request.supportedIdentifiers()).map { Set($0) }
        var result = Resolved()
        for theme in PhotoTheme.labelThemes {
            var kept: [String] = []
            var dropped: [String] = []
            for identifier in theme.candidateIdentifiers {
                if supported?.contains(identifier) ?? true { kept.append(identifier) } else { dropped.append(identifier) }
            }
            result.kept[theme] = kept
            result.dropped[theme] = dropped
            for identifier in kept { result.lookup[identifier, default: []].append(theme) }
        }
        let text = PhotoTheme.labelThemes
            .map { "\($0.rawValue):\(result.kept[$0, default: []].sorted().joined(separator: ","))" }
            .joined(separator: ";")
        var hash: UInt64 = 14695981039346656037
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        result.signature = "r\(request.revision)-\(String(hash, radix: 16))"
        return result
    }()

    /// Label themes that match one photo's classification results.
    static func themes(for observations: [VNClassificationObservation]) -> [PhotoTheme] {
        let lookup = resolved.lookup
        var found = Set<PhotoTheme>()
        for observation in observations {
            guard let themes = lookup[observation.identifier] else { continue }
            for theme in themes where observation.confidence >= theme.threshold { found.insert(theme) }
        }
        return PhotoTheme.labelThemes.filter { found.contains($0) }
    }
}

/// The single gate every themed Play goes through. Everything is unlocked for
/// now; a later purchase check only has to change this function.
enum ThemeAccess {
    static func isUnlocked(_ theme: PhotoTheme) -> Bool {
        true
    }
}

/// One featured theme per calendar day, picked once and stored with the date.
enum DailyTheme {
    private static let dayKey = "stowaway.dailyThemeDay"
    private static let idKey = "stowaway.dailyThemeID"

    private static func dayNumber(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }

    /// Today's stored theme; if none is stored yet, picks one deterministically
    /// from `playable` (nil while nothing is playable, so it is tried again later).
    static func resolve(playable: [PhotoTheme], now: Date = Date()) -> PhotoTheme? {
        let defaults = UserDefaults.standard
        let today = dayNumber(now)
        if defaults.integer(forKey: dayKey) == today,
           let stored = defaults.string(forKey: idKey), let theme = PhotoTheme(rawValue: stored) {
            return theme
        }
        guard !playable.isEmpty else { return nil }
        let pick = Int((UInt64(today) &* 2654435761) % UInt64(playable.count))
        let theme = playable[pick]
        defaults.set(today, forKey: dayKey)
        defaults.set(theme.rawValue, forKey: idKey)
        return theme
    }
}
