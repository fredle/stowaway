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
