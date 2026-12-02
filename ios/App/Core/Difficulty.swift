import Foundation

/// Easy / Normal / Hard (see DIFFICULTY.md). Normal is the original game.
/// Friend challenges always use `.normal`: the creature is baked into the shared picture.
enum Difficulty: String, CaseIterable, Identifiable, Sendable {
    case easy, normal, hard

    var id: String { rawValue }

    /// UserDefaults / @AppStorage key holding the raw value.
    static let storageKey = "stowaway.difficulty"

    /// The saved choice (Normal when unset).
    static var stored: Difficulty {
        Difficulty(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .normal
    }

    /// Localised name: "difficulty.<raw>".
    var nameKey: String { "difficulty.\(rawValue)" }

    /// Multiplier on the creature's size, behind and in the open.
    var creatureScale: Double {
        switch self {
        case .easy: return 1.5
        case .normal: return 1.0
        case .hard: return 0.75
        }
    }

    /// How much of the creature shows when tucked behind something, and the
    /// least share of its eyes that must show.
    struct VisibilityWindow {
        let visible: ClosedRange<Double>
        let eyesMin: Double
    }

    /// Windows to try in order; if none yields a spot the next one is used,
    /// and only after the last does the creature sit in the open.
    var windows: [VisibilityWindow] {
        let normal = VisibilityWindow(visible: 0.38...0.80, eyesMin: 0.35)
        switch self {
        case .easy: return [VisibilityWindow(visible: 0.75...0.95, eyesMin: 0.80), normal]
        case .normal: return [normal]
        case .hard: return [VisibilityWindow(visible: 0.20...0.50, eyesMin: 0.25), normal]
        }
    }

    /// Blend of the body colour toward the local photo colour, tucked behind.
    var camouflageBehind: Double {
        switch self {
        case .easy: return 0.15
        case .normal: return 0.40
        case .hard: return 0.60
        }
    }

    /// Same, sitting in the open.
    var camouflageOpen: Double {
        switch self {
        case .easy: return 0.30
        case .normal: return 0.60
        case .hard: return 0.80
        }
    }

    var roundSeconds: Double {
        switch self {
        case .easy: return 60
        case .normal: return GameRules.roundSeconds
        case .hard: return 20
        }
    }

    /// Seconds lost on a wrong tap (Easy: none, just a gentle ripple).
    var missPenalty: Double {
        switch self {
        case .easy: return 0
        case .normal: return GameRules.missPenalty
        case .hard: return 5
        }
    }

    /// Normal only: Easy has the automatic glow, Hard has no help.
    var hasHintButton: Bool { self == .normal }

    /// Easy only: seconds into a round before the area around the creature glows.
    var glowAfter: Double? { self == .easy ? 15 : nil }

    var photosPerGame: Int {
        switch self {
        case .easy: return 5
        case .normal, .hard: return GameRules.photosPerGame
        }
    }
}
