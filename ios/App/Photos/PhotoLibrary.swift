import Photos
import UIKit

enum PhotoAccess { case unknown, granted, limited, denied }

struct PhotoRef: Hashable { let localIdentifier: String }

/// Resumes a checked continuation at most once, whatever thread calls it.
private final class PhotoLoadGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UIImage?, Never>?

    init(_ continuation: CheckedContinuation<UIImage?, Never>) {
        self.continuation = continuation
    }

    func resume(_ image: UIImage?) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: image)
    }
}

@MainActor final class PhotoLibrary: ObservableObject {
    @Published private(set) var access: PhotoAccess

    init() {
        access = PhotoLibrary.map(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    nonisolated private static func map(_ status: PHAuthorizationStatus) -> PhotoAccess {
        switch status {
        case .authorized: return .granted
        case .limited: return .limited
        case .denied, .restricted: return .denied
        case .notDetermined: return .unknown
        @unknown default: return .denied
        }
    }

    func requestAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        access = PhotoLibrary.map(status)
    }

    /// Up to `count` random still photos, screenshots excluded. Empty if none.
    func pickRandom(count: Int) async -> [PhotoRef] {
        guard count > 0 else { return [] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "(mediaSubtypes & %d) == 0",
            PHAssetMediaSubtype.photoScreenshot.rawValue
        )
        let result = PHAsset.fetchAssets(with: .image, options: options)
        let total = result.count
        guard total > 0 else { return [] }

        let wanted = min(count, total)
        var indexes: [Int] = []
        if total <= wanted * 4 {
            indexes = Array(Array(0..<total).shuffled().prefix(wanted))
        } else {
            var seen = Set<Int>()
            while seen.count < wanted {
                let i = Int.random(in: 0..<total)
                if seen.insert(i).inserted { indexes.append(i) }
            }
        }

        var refs: [PhotoRef] = []
        for i in indexes {
            let asset = result.object(at: i)
            refs.append(PhotoRef(localIdentifier: asset.localIdentifier))
        }
        return refs
    }

    /// Like `pickRandom`, but samples about 5x `count` photos, scores them on
    /// device and returns the best `count` (a little random among close scores,
    /// near-duplicates skipped). Falls back to rejected, then plain random
    /// photos, so it never returns fewer than `pickRandom` would.
    func pickSmart(count: Int) async -> [PhotoRef] {
        guard count > 0 else { return [] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "(mediaSubtypes & %d) == 0",
            PHAssetMediaSubtype.photoScreenshot.rawValue
        )
        let result = PHAsset.fetchAssets(with: .image, options: options)
        let total = result.count
        guard total > 0 else { return [] }

        // Random distinct sample, ~5x count.
        let sampleSize = min(total, count * 5)
        var indexes: [Int]
        if total <= sampleSize * 2 {
            indexes = Array(Array(0..<total).shuffled().prefix(sampleSize))
        } else {
            var seen = Set<Int>()
            indexes = []
            while seen.count < sampleSize {
                let i = Int.random(in: 0..<total)
                if seen.insert(i).inserted { indexes.append(i) }
            }
        }
        var candidates: [(id: String, meta: PhotoMeta)] = []
        for i in indexes {
            let asset = result.object(at: i)
            var meta = PhotoMeta()
            meta.pixelWidth = asset.pixelWidth
            meta.pixelHeight = asset.pixelHeight
            meta.isScreenshot = asset.mediaSubtypes.contains(.photoScreenshot)
            meta.isDepthEffect = asset.mediaSubtypes.contains(.photoDepthEffect)
            meta.isFavorite = asset.isFavorite
            meta.hasLocation = asset.location != nil
            candidates.append((asset.localIdentifier, meta))
        }

        // Score 4 at a time, off the main thread; stop starting new ones after
        // the time budget (unscored photos then only serve as plain fill).
        let started = Date()
        let budget: TimeInterval = 4
        let limit = 4
        var scored: [(id: String, score: PhotoScore)] = []
        var next = 0
        await withTaskGroup(of: (String, PhotoScore).self) { group in
            func addNext() {
                guard next < candidates.count, Date().timeIntervalSince(started) < budget else { return }
                let c = candidates[next]
                next += 1
                group.addTask(priority: .userInitiated) {
                    (c.id, await PhotoScorer.score(assetID: c.id, meta: c.meta))
                }
            }
            for _ in 0..<limit { addNext() }
            while let done = await group.next() {
                scored.append((done.0, done.1))
                addNext()
            }
        }

        // Best first, with a little jitter so close scores vary between games.
        let jittered = scored.map { ($0, $0.score.score + Double.random(in: -0.08...0.08)) }
        let ordered = jittered.sorted { $0.1 > $1.1 }.map { $0.0 }

        var chosen: [(id: String, score: PhotoScore)] = []
        var skippedDuplicates: [(id: String, score: PhotoScore)] = []
        for item in ordered where !item.score.reject {
            guard chosen.count < count else { break }
            let isDuplicate = chosen.contains { other in
                (PhotoScorer.distance(item.score, other.score) ?? .infinity) < PhotoScorer.duplicateDistance
            }
            if isDuplicate { skippedDuplicates.append(item) } else { chosen.append(item) }
        }
        var refs = chosen.map { PhotoRef(localIdentifier: $0.id) }
        var used = Set(refs)

        func fill(_ ids: [String]) {
            for id in ids where refs.count < count {
                let ref = PhotoRef(localIdentifier: id)
                if used.insert(ref).inserted { refs.append(ref) }
            }
        }
        fill(skippedDuplicates.map { $0.id })
        fill(ordered.filter { $0.score.reject && $0.score.analysed }.map { $0.id })
        // Unscored (iCloud-only, out of time) and anything else from the sample.
        fill(candidates.map { $0.id }.shuffled())
        if refs.count < count {
            // Plain random from the whole library, as pickRandom would.
            for i in Array(0..<total).shuffled() where refs.count < count {
                let ref = PhotoRef(localIdentifier: result.object(at: i).localIdentifier)
                if used.insert(ref).inserted { refs.append(ref) }
            }
        }
        return refs
    }

    /// Longest side about GameRules.maxSide; iCloud download allowed. nil on failure.
    func load(_ ref: PhotoRef) async -> UIImage? {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [ref.localIdentifier], options: nil)
        guard let asset = fetched.firstObject else { return nil }
        let w = CGFloat(asset.pixelWidth)
        let h = CGFloat(asset.pixelHeight)
        guard w > 0, h > 0 else { return nil }
        let scale = min(1, CGFloat(GameRules.maxSide) / max(w, h))
        let target = CGSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))

        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isSynchronous = false

        return await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            let gate = PhotoLoadGate(continuation)
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: target,
                contentMode: .aspectFit,
                options: options
            ) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
                let cancelled = (info?[PHImageCancelledKey] as? NSNumber)?.boolValue ?? false
                let failed = info?[PHImageErrorKey] != nil
                if degraded && !cancelled && !failed && image != nil {
                    return   // wait for the final image
                }
                gate.resume(cancelled || failed ? nil : image)
            }
        }
    }
}
