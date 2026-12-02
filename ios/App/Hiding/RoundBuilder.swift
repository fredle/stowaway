import UIKit

enum RoundBuilder {
    /// Scales `photo` to GameRules.maxSide, normalises orientation, finds a
    /// spot, draws the creature in. Safe to call off the main actor; does its
    /// heavy work off the main thread. nil if the image cannot be processed.
    static func build(from photo: UIImage, difficulty: Difficulty = .normal, festive: Bool = false) async -> PreparedRound? {
        let task = Task.detached(priority: .userInitiated) { () -> PreparedRound? in
            RoundBuilder.make(from: photo, difficulty: difficulty, festive: festive)
        }
        return await task.value
    }

    private static func make(from photo: UIImage, difficulty: Difficulty, festive: Bool) -> PreparedRound? {
        guard var pixels = PixelImage(photo: photo, maxSide: GameRules.maxSide),
              pixels.width >= 16, pixels.height >= 16,
              let source = pixels.makeCGImage(opaque: true) else { return nil }
        let map = NearnessSource.map(for: source)
        guard map.width == pixels.width, map.height == pixels.height,
              map.data.count == pixels.width * pixels.height else { return nil }
        let spot = SpotFinder.find(in: map, difficulty: difficulty)
        let species = Species.all.randomElement() ?? Species.all[0]
        let target = Compositor.hide(in: &pixels, map: map, spot: spot, species: species,
                                    difficulty: difficulty, festive: festive)
        guard let cg = pixels.makeCGImage(opaque: true) else { return nil }
        let image = UIImage(cgImage: cg, scale: 1, orientation: .up)
        return PreparedRound(image: image, pixelWidth: pixels.width,
                             pixelHeight: pixels.height, target: target)
    }
}
