import Photos
import UIKit
import Vision

/// Facts from PhotoKit about one photo. Defaults for plain files.
struct PhotoMeta: Sendable {
    var pixelWidth = 0
    var pixelHeight = 0
    var isScreenshot = false
    var isDepthEffect = false
    var isFavorite = false
    var hasLocation = false
    /// Late-December photo of a past year, in December (Festive.boosts).
    var festiveBoost = false
}

struct PhotoScore: @unchecked Sendable {
    var score: Double
    var reject: Bool
    var reason: String
    /// For near-duplicate checks; nil when the photo could not be analysed.
    var featurePrint: VNFeaturePrintObservation?
    /// false when the thumbnail could not be loaded (for example iCloud-only).
    var analysed = true
}

/// Scores a photo for how well it will play in the hide-and-seek game, from a
/// small thumbnail, entirely on device. Nothing is uploaded.
enum PhotoScorer {
    static let thumbSide: CGFloat = 384
    static let minShortSide = 800
    /// Feature-print distance below which two photos count as near-duplicates.
    /// Conservative: unrelated photos are around 1 or more apart, burst frames
    /// of one scene are well under 0.3.
    static let duplicateDistance: Float = 0.3

    private static let candidateBadLabels = ["document", "text", "receipt", "screenshot", "whiteboard", "paper"]

    /// Only the candidate identifiers that this OS's classifier really has.
    private static let badLabels: Set<String> = {
        let request = VNClassifyImageRequest()
        guard let supported = try? request.supportedIdentifiers() else { return [] }
        let known = Set(supported)
        return Set(candidateBadLabels.filter { known.contains($0) })
    }()

    // MARK: - Entry points

    /// Scores a library photo. Call off the main thread.
    static func score(assetID id: String, meta: PhotoMeta) async -> PhotoScore {
        guard let thumb = await thumbnail(id), let cg = thumb.cgImage else {
            return PhotoScore(score: -2, reject: true, reason: metadataReject(meta) ?? "unavailable",
                              featurePrint: nil, analysed: false)
        }
        return analyse(cg, meta: meta)
    }

    /// Scores any image (debug hook). No PhotoKit metadata signals.
    static func score(image: UIImage) -> PhotoScore {
        guard let cg = image.cgImage else {
            return PhotoScore(score: -2, reject: true, reason: "unreadable", featurePrint: nil, analysed: false)
        }
        var meta = PhotoMeta()
        meta.pixelWidth = cg.width
        meta.pixelHeight = cg.height
        return analyse(downscaled(cg), meta: meta)
    }

    static func distance(_ a: PhotoScore, _ b: PhotoScore) -> Float? {
        guard let fa = a.featurePrint, let fb = b.featurePrint else { return nil }
        var d: Float = 0
        do { try fa.computeDistance(&d, to: fb) } catch { return nil }
        return d
    }

    /// Vision's classification labels for one image (used by the theme index).
    static func classify(_ cg: CGImage) -> [VNClassificationObservation] {
        let request = VNClassifyImageRequest()
        #if targetEnvironment(simulator)
        request.usesCPUOnly = true
        #endif
        do {
            try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
        } catch {
            #if DEBUG
            print("THEME classify error: \(error)")
            #endif
        }
        return request.results ?? []
    }

    // MARK: - Analysis

    private static func metadataReject(_ meta: PhotoMeta) -> String? {
        if meta.isScreenshot { return "screenshot" }
        if meta.pixelWidth > 0, min(meta.pixelWidth, meta.pixelHeight) < minShortSide { return "tiny" }
        return nil
    }

    private static func analyse(_ cg: CGImage, meta: PhotoMeta) -> PhotoScore {
        var score = 0.0
        var notes: [String] = []
        var reject = metadataReject(meta)

        if meta.isDepthEffect { score += 0.3; notes.append("portrait") }
        if meta.isFavorite { score += 0.3; notes.append("fav") }
        if meta.hasLocation { score += 0.1 }
        if meta.festiveBoost { score += Festive.boostScore; notes.append("festive") }

        // Pixels: brightness and sharpness.
        if let q = lumaStats(cg) {
            if q.mean < 0.12 { reject = reject ?? "dark" }
            else if q.mean > 0.92 { reject = reject ?? "blown-out" }
            if q.variance < 40 {
                score -= 0.5 * (1 - q.variance / 40)
                notes.append("soft")
            }
            if q.variance < 4 { reject = reject ?? "blurry" }
            notes.append(String(format: "luma %.2f lap %.0f", q.mean, q.variance))
        }

        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        let classify = VNClassifyImageRequest()
        let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
        let featurePrintRequest = VNGenerateImageFeaturePrintRequest()
        #if targetEnvironment(simulator)
        // The simulator has no neural engine; CPU-only lets Vision run there.
        classify.usesCPUOnly = true
        saliency.usesCPUOnly = true
        featurePrintRequest.usesCPUOnly = true
        #endif
        do {
            try handler.perform([classify, saliency, featurePrintRequest])
        } catch {
            #if DEBUG
            print("SCORE vision error: \(error)")
            #endif
        }

        if let labels = classify.results {
            let top = labels.sorted { $0.confidence > $1.confidence }.prefix(3)
            if let hit = top.first(where: { badLabels.contains($0.identifier) && $0.confidence > 0.35 }) {
                reject = reject ?? hit.identifier
            }
            if let first = top.first { notes.append("\(first.identifier) \(String(format: "%.2f", first.confidence))") }
        }

        if let obs = saliency.results?.first,
           let biggest = obs.salientObjects?.map({ $0.boundingBox.width * $0.boundingBox.height }).max(),
           biggest >= 0.05, biggest <= 0.6 {
            score += 0.25
            notes.append("subject")
        }

        if #available(iOS 18.0, *) {
            let aesthetics = VNCalculateImageAestheticsScoresRequest()
            if (try? handler.perform([aesthetics])) != nil, let obs = aesthetics.results?.first {
                if obs.isUtility { reject = reject ?? "utility" }
                score += Double(obs.overallScore) * 0.6
                notes.append(String(format: "aes %.2f", obs.overallScore))
            }
        }

        let print = featurePrintRequest.results?.first
        return PhotoScore(score: score, reject: reject != nil,
                          reason: ([reject].compactMap { $0 } + notes).joined(separator: "; "),
                          featurePrint: print)
    }

    // MARK: - Pixels

    private static func downscaled(_ cg: CGImage) -> CGImage {
        let longest = CGFloat(max(cg.width, cg.height))
        guard longest > thumbSide else { return cg }
        let s = thumbSide / longest
        let w = max(1, Int((CGFloat(cg.width) * s).rounded()))
        let h = max(1, Int((CGFloat(cg.height) * s).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return cg }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? cg
    }

    /// Mean luma (0...1) and variance of a 4-neighbour Laplacian of the luma (0...255 scale).
    private static func lumaStats(_ cg: CGImage) -> (mean: Double, variance: Double)? {
        let w = cg.width, h = cg.height
        guard w >= 3, h >= 3 else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var sum = 0.0
        for p in pixels { sum += Double(p) }
        let mean = sum / Double(w * h) / 255
        var lsum = 0.0, lsq = 0.0, n = 0.0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let l = 4 * Int(pixels[i]) - Int(pixels[i - 1]) - Int(pixels[i + 1]) - Int(pixels[i - w]) - Int(pixels[i + w])
                let d = Double(l)
                lsum += d
                lsq += d * d
                n += 1
            }
        }
        let m = lsum / n
        return (mean, lsq / n - m * m)
    }

    // MARK: - Thumbnail

    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<UIImage?, Never>?
        init(_ c: CheckedContinuation<UIImage?, Never>) { continuation = c }
        func resume(_ image: UIImage?) {
            lock.lock()
            let c = continuation
            continuation = nil
            lock.unlock()
            c?.resume(returning: image)
        }
    }

    /// Small thumbnail, local data only (iCloud-only photos give nil).
    static func thumbnail(_ id: String, side: CGFloat = thumbSide) async -> UIImage? {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = fetched.firstObject else { return nil }
        let w = CGFloat(asset.pixelWidth), h = CGFloat(asset.pixelHeight)
        guard w > 0, h > 0 else { return nil }
        let s = min(1, side / max(w, h))
        let target = CGSize(width: max(1, (w * s).rounded()), height: max(1, (h * s).rounded()))
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .fastFormat
        options.resizeMode = .fast
        options.isSynchronous = false
        return await withCheckedContinuation { (c: CheckedContinuation<UIImage?, Never>) in
            let gate = Gate(c)
            PHImageManager.default().requestImage(for: asset, targetSize: target, contentMode: .aspectFit, options: options) { image, info in
                let cancelled = (info?[PHImageCancelledKey] as? NSNumber)?.boolValue ?? false
                let failed = info?[PHImageErrorKey] != nil
                gate.resume(cancelled || failed ? nil : image)
            }
        }
    }
}
