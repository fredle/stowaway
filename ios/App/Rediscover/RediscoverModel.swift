import Photos
import UIKit

/// A part of the library the player can browse. Browsing is never paywalled;
/// only the "Hunt in these photos" button goes through `ThemeAccess`.
enum RediscoverSection: Hashable, Identifiable {
    case onThisDay, favourites, portraits, theme(PhotoTheme), recent

    var id: String {
        switch self {
        case .onThisDay: return "onThisDay"
        case .favourites: return "favourites"
        case .portraits: return "portraits"
        case .theme(let theme): return "theme.\(theme.rawValue)"
        case .recent: return "recent"
        }
    }

    /// The hunt theme this section maps to; Recent plays the normal mixed game.
    var huntTheme: PhotoTheme? {
        switch self {
        case .onThisDay: return .onThisDay
        case .favourites: return .favourites
        case .portraits: return .portraits
        case .theme(let theme): return theme
        case .recent: return nil
        }
    }

    var nameKey: String {
        huntTheme?.nameKey ?? "rediscover.recent"
    }

    var symbol: String {
        huntTheme?.symbol ?? "clock"
    }
}

/// The photos of one section, read lazily. Views never touch PHAsset: they ask
/// for a thumbnail, a large image or a date by position.
@MainActor
struct RediscoverPhotos {
    private enum Backing {
        case fetch(PHFetchResult<PHAsset>)
        case list([PHAsset])
        #if DEBUG
        case demo([(image: UIImage, date: Date)])
        #endif
    }

    private let backing: Backing

    static let empty = RediscoverPhotos(list: [])

    init(fetch: PHFetchResult<PHAsset>) { backing = .fetch(fetch) }
    init(list: [PHAsset]) { backing = .list(list) }
    #if DEBUG
    init(demo: [(image: UIImage, date: Date)]) { backing = .demo(demo) }
    #endif

    var count: Int {
        switch backing {
        case .fetch(let result): return result.count
        case .list(let list): return list.count
        #if DEBUG
        case .demo(let list): return list.count
        #endif
        }
    }

    private func asset(at index: Int) -> PHAsset? {
        guard index >= 0, index < count else { return nil }
        switch backing {
        case .fetch(let result): return result.object(at: index)
        case .list(let list): return list[index]
        #if DEBUG
        case .demo: return nil
        #endif
        }
    }

    /// Stable id for a position (for SwiftUI task identity).
    func identifier(at index: Int) -> String {
        if let asset = asset(at: index) { return asset.localIdentifier }
        return "demo\(index)"
    }

    func date(at index: Int) -> Date? {
        #if DEBUG
        if case .demo(let list) = backing, index >= 0, index < list.count { return list[index].date }
        #endif
        return asset(at: index)?.creationDate
    }

    func year(at index: Int) -> Int? {
        date(at: index).map { Calendar.current.component(.year, from: $0) }
    }

    /// A grid thumbnail of about `side` pixels (the view crops it square).
    func thumbnail(at index: Int, side: CGFloat) async -> UIImage? {
        #if DEBUG
        if case .demo(let list) = backing, index >= 0, index < list.count { return list[index].image }
        #endif
        guard let asset = asset(at: index) else { return nil }
        return await RediscoverThumbs.shared.thumbnail(asset, side: side)
    }

    /// A large image for the viewer; iCloud download allowed.
    func large(at index: Int) async -> UIImage? {
        #if DEBUG
        if case .demo(let list) = backing, index >= 0, index < list.count { return list[index].image }
        #endif
        guard let asset = asset(at: index) else { return nil }
        return await RediscoverThumbs.shared.large(asset)
    }

    /// Warms the thumbnail cache for the first photos of a section.
    func prefetch(side: CGFloat, limit: Int = 60) {
        var assets: [PHAsset] = []
        for i in 0..<min(count, limit) {
            if let asset = asset(at: i) { assets.append(asset) }
        }
        guard !assets.isEmpty else { return }
        RediscoverThumbs.shared.prefetch(assets, side: side)
    }
}

@MainActor
struct RediscoverSectionInfo: Identifiable {
    let section: RediscoverSection
    let photos: RediscoverPhotos

    nonisolated var id: String { section.id }
    var count: Int { photos.count }
}

/// The sections that have at least one photo, in display order: On this day,
/// Favourites, Portraits, label themes by count, Recent. Works with limited
/// access (PhotoKit only returns what the player allowed).
@MainActor final class RediscoverModel: ObservableObject {
    @Published private(set) var sections: [RediscoverSectionInfo] = []
    @Published private(set) var loaded = false
    /// DEBUG `-demoRediscover`: fixed sections for screenshots; refreshes are ignored.
    private var staged = false

    /// A hunt needs at least this many photos.
    static let minimumForHunt = 3

    func refresh() async {
        guard !staged else { return }
        var list: [RediscoverSectionInfo] = []
        // In December, last Christmases come first (the Rediscover side of the Festive boost).
        if Festive.boostActive() {
            let photos = await photos(for: .theme(.festive))
            if photos.count > 0 { list.append(RediscoverSectionInfo(section: .theme(.festive), photos: photos)) }
        }
        for section in [RediscoverSection.onThisDay, .favourites, .portraits] {
            let photos = await photos(for: section)
            if photos.count > 0 { list.append(RediscoverSectionInfo(section: section, photos: photos)) }
        }
        var themed: [RediscoverSectionInfo] = []
        for theme in PhotoTheme.labelThemes {
            let photos = await photos(for: .theme(theme))
            if photos.count > 0 { themed.append(RediscoverSectionInfo(section: .theme(theme), photos: photos)) }
        }
        list.append(contentsOf: themed.sorted { $0.count > $1.count })
        let recent = await photos(for: .recent)
        if recent.count > 0 { list.append(RediscoverSectionInfo(section: .recent, photos: recent)) }
        guard !Task.isCancelled else { return }
        sections = list
        loaded = true
    }

    func photos(for section: RediscoverSection) async -> RediscoverPhotos {
        switch section {
        case .onThisDay, .favourites, .portraits:
            guard let theme = section.huntTheme else { return .empty }
            let options = PhotoLibrary.metadataOptions(theme)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            return RediscoverPhotos(fetch: PHAsset.fetchAssets(with: .image, options: options))
        case .recent:
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "(mediaSubtypes & %d) == 0",
                                            PHAssetMediaSubtype.photoScreenshot.rawValue)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            return RediscoverPhotos(fetch: PHAsset.fetchAssets(with: .image, options: options))
        case .theme(let theme) where theme.kind == .metadata:
            let options = PhotoLibrary.metadataOptions(theme)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            return RediscoverPhotos(fetch: PHAsset.fetchAssets(with: .image, options: options))
        case .theme(let theme):
            let ids = await PhotoIndex.shared.identifiers(for: theme)
            guard !ids.isEmpty else { return .empty }
            let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            var assets: [PHAsset] = []
            assets.reserveCapacity(result.count)
            result.enumerateObjects { asset, _, _ in assets.append(asset) }
            if assets.count < ids.count {
                let present = Set(assets.map { $0.localIdentifier })
                await PhotoIndex.shared.forget(ids.filter { !present.contains($0) })
            }
            assets.sort { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
            return RediscoverPhotos(list: assets)
        }
    }

    #if DEBUG
    /// `-demoRediscover`: sections built from image files, with believable counts.
    func debugStage(images: [UIImage]) {
        guard !images.isEmpty else { return }
        staged = true
        let calendar = Calendar.current
        let now = Date()
        func pick(_ count: Int, offset: Int, years: Bool) -> RediscoverPhotos {
            var out: [(image: UIImage, date: Date)] = []
            for i in 0..<count {
                let image = images[(offset + i) % images.count]
                var date = now
                if years {
                    date = calendar.date(byAdding: .year, value: -(1 + i / 3), to: now) ?? now
                    date = calendar.date(byAdding: .day, value: (i % 3) - 1, to: date) ?? date
                } else {
                    date = calendar.date(byAdding: .day, value: -3 * i, to: now) ?? now
                }
                out.append((image, date))
            }
            return RediscoverPhotos(demo: out)
        }
        func info(_ section: RediscoverSection, _ count: Int, _ offset: Int, years: Bool = false) -> RediscoverSectionInfo {
            RediscoverSectionInfo(section: section, photos: pick(count, offset: offset, years: years))
        }
        sections = [
            info(.onThisDay, 8, 0, years: true),
            info(.favourites, 18, 1),
            info(.portraits, 9, 5),
            info(.theme(.pets), 41, 2),
            info(.theme(.nature), 27, 3),
            info(.theme(.beach), 12, 4),
            info(.recent, 2400, 6),
        ]
        loaded = true
    }
    #endif
}

/// Thumbnails and large images through one caching image manager.
@MainActor final class RediscoverThumbs {
    static let shared = RediscoverThumbs()

    private let manager = PHCachingImageManager()

    private init() {
        manager.allowsCachingHighQualityImages = false
    }

    func thumbnail(_ asset: PHAsset, side: CGFloat) async -> UIImage? {
        await request(asset, size: CGSize(width: side, height: side), mode: .aspectFill, options: Self.thumbOptions())
    }

    func large(_ asset: PHAsset) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        return await request(asset, size: CGSize(width: 2000, height: 2000), mode: .aspectFit, options: options)
    }

    func prefetch(_ assets: [PHAsset], side: CGFloat) {
        manager.stopCachingImagesForAllAssets()
        manager.startCachingImages(for: assets, targetSize: CGSize(width: side, height: side),
                                   contentMode: .aspectFill, options: Self.thumbOptions())
    }

    /// Must match between caching and requests, or the cache is not used.
    private static func thumbOptions() -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        return options
    }

    private func request(_ asset: PHAsset, size: CGSize, mode: PHImageContentMode,
                         options: PHImageRequestOptions) async -> UIImage? {
        let box = RediscoverRequestBox(manager: manager)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
                let gate = RediscoverImageGate(continuation)
                let id = manager.requestImage(for: asset, targetSize: size, contentMode: mode,
                                              options: options) { image, info in
                    let degraded = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
                    let cancelled = (info?[PHImageCancelledKey] as? NSNumber)?.boolValue ?? false
                    let failed = info?[PHImageErrorKey] != nil
                    if degraded && !cancelled && !failed && image != nil { return }   // wait for the final image
                    gate.resume(cancelled || failed ? nil : image)
                }
                box.set(id)
            }
        } onCancel: {
            box.cancel()
        }
    }
}

/// Cancels an image request from any thread.
private final class RediscoverRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private let manager: PHImageManager
    private var id = PHInvalidImageRequestID
    private var cancelled = false

    init(manager: PHImageManager) { self.manager = manager }

    func set(_ newID: PHImageRequestID) {
        lock.lock()
        id = newID
        let wasCancelled = cancelled
        lock.unlock()
        if wasCancelled { manager.cancelImageRequest(newID) }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let current = id
        lock.unlock()
        if current != PHInvalidImageRequestID { manager.cancelImageRequest(current) }
    }
}

/// Resumes a checked continuation at most once, whatever thread calls it.
private final class RediscoverImageGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UIImage?, Never>?

    init(_ continuation: CheckedContinuation<UIImage?, Never>) { self.continuation = continuation }

    func resume(_ image: UIImage?) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: image)
    }
}

extension Theme {
    /// Localised plural string with one integer argument (String Catalog plural variations).
    static func plural(_ key: String, _ n: Int) -> String {
        String.localizedStringWithFormat(NSLocalizedString(key, comment: ""), n)
    }
}
