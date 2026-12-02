import UIKit

// Shared types. FROZEN: this file is the contract between the hiding code,
// the game state and the views (see CONTRACT.md). Do not edit it.

/// One byte per pixel, row-major. Higher means nearer to the camera.
struct NearnessMap {
    let width: Int
    let height: Int
    var data: [UInt8]

    /// Value at (x, y), with coordinates clamped to the map.
    func at(_ x: Int, _ y: Int) -> UInt8 {
        let cx = min(max(x, 0), width - 1)
        let cy = min(max(y, 0), height - 1)
        return data[cy * width + cx]
    }
}

struct Species: Identifiable, Hashable {
    enum Ears: String {
        case round, pointy, antennae, horns
    }

    /// Stable key. The display name is the localised string "species.<id>".
    let id: String
    /// Base body colour, each 0...255.
    let red: Double
    let green: Double
    let blue: Double
    let ears: Ears

    static let all: [Species] = [
        Species(id: "moss", red: 108, green: 150, blue: 92, ears: .round),
        Species(id: "ember", red: 214, green: 120, blue: 70, ears: .pointy),
        Species(id: "plum", red: 140, green: 100, blue: 170, ears: .antennae),
        Species(id: "dusk", red: 90, green: 120, blue: 170, ears: .horns),
        Species(id: "biscuit", red: 200, green: 170, blue: 120, ears: .round),
    ]

    /// Key for `Text(LocalizedStringKey(...))` / `String(localized:)`.
    var nameKey: String { "species.\(id)" }
}

/// Where the creature ended up. Coordinates are pixels of `PreparedRound.image`.
struct HiddenTarget {
    /// Centre of the visible part of the creature.
    let x: Double
    let y: Double
    /// A tap within this distance of (x, y) finds the creature.
    let radius: Double
    /// Side of the creature's square sprite.
    let size: Int
    let species: Species
    /// true: tucked behind something in the photo. false: sitting in the open.
    let behind: Bool
}

struct PreparedRound: Identifiable {
    let id = UUID()
    /// The photo with the creature already drawn in. Scale 1, orientation .up,
    /// so `image.size` equals (pixelWidth, pixelHeight).
    let image: UIImage
    let pixelWidth: Int
    let pixelHeight: Int
    let target: HiddenTarget
}

struct RoundResult: Identifiable {
    let id = UUID()
    let found: Bool
    /// Seconds the round took (the full round length when not found).
    let seconds: Double
    let points: Int
    let species: Species
}

enum GameRules {
    static let roundSeconds: Double = 30
    static let missPenalty: Double = 3
    static let hintPenalty: Double = 5
    static let photosPerGame = 8
    /// Photos are scaled so their longest side is at most this many pixels.
    static let maxSide = 1280
    /// The hint ring's radius as a fraction of the image width.
    static let hintRadiusFraction: Double = 0.2
    /// Points for a find: base plus per second left.
    static let basePoints = 100
    static let pointsPerSecondLeft = 10
}
