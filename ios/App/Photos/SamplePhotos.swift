import UIKit

/// The bundled sample pack (`App/Resources/SamplePhotos/sample-01.jpg ...`),
/// for players who refuse photo access or have too few photos. Nothing here
/// touches PhotoKit, so using it never raises the permission prompt.
/// Sample refs reuse `PhotoRef`, with the file name (`sample-07`) as identifier.
enum SamplePhotos {
    static let count = 24
    private static let lastGameKey = "stowaway.lastSampleGame"

    static var allIDs: [String] {
        (1...count).map { String(format: "sample-%02d", $0) }
    }

    /// Random distinct photos for one game: up to `count`, none repeated, and
    /// photos from the previous sample game come last (so they are only used
    /// when the pool is too small). The first `gameSize` are remembered as
    /// "last game".
    static func pick(count wanted: Int, gameSize: Int) -> [PhotoRef] {
        let defaults = UserDefaults.standard
        let last = Set(defaults.stringArray(forKey: lastGameKey) ?? [])
        let all = allIDs
        let fresh = all.filter { !last.contains($0) }.shuffled()
        let seen = all.filter { last.contains($0) }.shuffled()
        let ordered = Array((fresh + seen).prefix(max(0, wanted)))
        defaults.set(Array(ordered.prefix(gameSize)), forKey: lastGameKey)
        return ordered.map { PhotoRef(localIdentifier: $0) }
    }

    /// The photo as an image, longest side at most `GameRules.maxSide`. nil if missing.
    static func load(_ ref: PhotoRef) async -> UIImage? {
        let id = ref.localIdentifier
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let url = Bundle.main.url(forResource: id, withExtension: "jpg", subdirectory: "SamplePhotos")
                ?? Bundle.main.url(forResource: id, withExtension: "jpg")
            guard let url, let image = UIImage(contentsOfFile: url.path) else { return nil }
            let longest = max(image.size.width, image.size.height) * image.scale
            guard longest > CGFloat(GameRules.maxSide) else { return image }
            let k = CGFloat(GameRules.maxSide) / longest
            let size = CGSize(width: (image.size.width * image.scale * k).rounded(),
                              height: (image.size.height * image.scale * k).rounded())
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }.value
    }
}
