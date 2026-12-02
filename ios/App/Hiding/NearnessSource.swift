import Foundation
import CoreGraphics
import CoreML
import CoreVideo
import Vision

/// Builds the nearness map (higher = nearer) for a photo, in this order:
/// the bundled depth model if present, Vision subject instances, then flat.
enum NearnessSource {
    /// Map with the same width and height as `image`.
    static func map(for image: CGImage) -> NearnessMap {
        let W = image.width
        let H = image.height
        if let m = depthModelMap(image, width: W, height: H) { return m }
        if let m = subjectMap(image, width: W, height: H) { return m }
        return NearnessMap(width: W, height: H, data: [UInt8](repeating: background, count: W * H))
    }

    /// Nearness of everything that is not a subject (Vision path and flat map).
    private static let background: UInt8 = 40

    // MARK: - 1. Core ML depth model (optional, not in the repo)

    private static let depthModel: MLModel? = {
        guard let url = Bundle.main.url(forResource: "DepthAnythingV2SmallF16", withExtension: "mlmodelc") else {
            return nil
        }
        return try? MLModel(contentsOf: url, configuration: MLModelConfiguration())
    }()

    private static func depthModelMap(_ image: CGImage, width W: Int, height H: Int) -> NearnessMap? {
        guard let model = depthModel else { return nil }
        let desc = model.modelDescription
        guard let input = desc.inputDescriptionsByName.first(where: { $0.value.type == .image }),
              let constraint = input.value.imageConstraint else { return nil }
        // Any other required input is something we cannot supply.
        let required = desc.inputDescriptionsByName.filter { !$0.value.isOptional }
        guard required.count <= 1 else { return nil }

        do {
            let value = try MLFeatureValue(cgImage: image, constraint: constraint, options: nil)
            let provider = try MLDictionaryFeatureProvider(dictionary: [input.key: value])
            let out = try model.prediction(from: provider)

            let outputs = desc.outputDescriptionsByName
            let name = outputs.first(where: { $0.value.type == .image })?.key
                ?? outputs.first(where: { $0.value.type == .multiArray })?.key
            guard let outName = name, let fv = out.featureValue(for: outName) else { return nil }

            var planeOut: (w: Int, h: Int, v: [Float])? = nil
            if let pb = fv.imageBufferValue {
                planeOut = plane(of: pb)
            } else if let arr = fv.multiArrayValue {
                planeOut = plane(of: arr)
            }
            guard let p = planeOut else { return nil }

            var lo = Float.greatestFiniteMagnitude
            var hi = -Float.greatestFiniteMagnitude
            for v in p.v where v.isFinite {
                if v < lo { lo = v }
                if v > hi { hi = v }
            }
            guard hi > lo, (hi - lo).isFinite else { return nil }
            let scaled = resized(p.v, p.w, p.h, to: W, H)
            let k = 255 / (hi - lo)
            var data = [UInt8](repeating: 0, count: W * H)
            for i in 0..<(W * H) {
                let v = scaled[i]
                let t = v.isFinite ? (v - lo) * k : 0
                data[i] = UInt8(min(max(t, 0), 255).rounded())
            }
            return NearnessMap(width: W, height: H, data: data)
        } catch {
            return nil
        }
    }

    // MARK: - 2. Vision foreground instances

    private static func subjectMap(_ image: CGImage, width W: Int, height H: Int) -> NearnessMap? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil   // also the simulator
        }
        guard let obs = request.results?.first else { return nil }
        let instances = obs.allInstances
        if instances.isEmpty { return nil }

        let bg = Float(background)
        var nearness = [Float](repeating: bg, count: W * H)
        var any = false
        for instance in instances {
            guard let pb = try? obs.generateScaledMaskForImage(forInstances: IndexSet(integer: instance), from: handler),
                  let p = plane(of: pb) else { continue }
            let mask = resized(p.v, p.w, p.h, to: W, H)
            // Lowest row of the instance: lower in the frame = nearer.
            var bottom = -1
            var y = H - 1
            while y >= 0 && bottom < 0 {
                let row = y * W
                for x in 0..<W where mask[row + x] > 0.5 {
                    bottom = y
                    break
                }
                y -= 1
            }
            if bottom < 0 { continue }
            let level = 150 + 80 * Float(bottom) / Float(max(H - 1, 1))
            for i in 0..<(W * H) {
                let m = min(max(mask[i], 0), 1)
                if m <= 0 { continue }
                let v = bg + (level - bg) * m
                if v > nearness[i] { nearness[i] = v }
            }
            any = true
        }
        if !any { return nil }
        var data = [UInt8](repeating: 0, count: W * H)
        for i in 0..<(W * H) {
            data[i] = UInt8(min(max(nearness[i], 0), 255).rounded())
        }
        return NearnessMap(width: W, height: H, data: data)
    }

    // MARK: - Buffer helpers

    /// One channel of a pixel buffer as Float.
    private static func plane(of pb: CVPixelBuffer) -> (w: Int, h: Int, v: [Float])? {
        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        guard w > 0, h > 0 else { return nil }
        let format = CVPixelBufferGetPixelFormatType(pb)
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(pb)
        var out = [Float](repeating: 0, count: w * h)

        switch format {
        case kCVPixelFormatType_OneComponent32Float, kCVPixelFormatType_DepthFloat32,
             kCVPixelFormatType_DisparityFloat32:
            for y in 0..<h {
                let row = (base + y * rowBytes).assumingMemoryBound(to: Float.self)
                for x in 0..<w { out[y * w + x] = row[x] }
            }
        case kCVPixelFormatType_OneComponent16Half, kCVPixelFormatType_DepthFloat16,
             kCVPixelFormatType_DisparityFloat16:
            for y in 0..<h {
                let row = (base + y * rowBytes).assumingMemoryBound(to: UInt16.self)
                for x in 0..<w { out[y * w + x] = halfToFloat(row[x]) }
            }
        case kCVPixelFormatType_OneComponent8:
            for y in 0..<h {
                let row = (base + y * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<w { out[y * w + x] = Float(row[x]) }
            }
        case kCVPixelFormatType_32BGRA, kCVPixelFormatType_32ARGB:
            for y in 0..<h {
                let row = (base + y * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<w { out[y * w + x] = Float(row[x * 4 + 1]) }
            }
        default:
            return nil
        }
        return (w, h, out)
    }

    /// The last two dimensions of a multi-array (height, width) as Float.
    private static func plane(of arr: MLMultiArray) -> (w: Int, h: Int, v: [Float])? {
        let shape = arr.shape.map { $0.intValue }
        let n = shape.count
        guard n >= 2 else { return nil }
        for i in 0..<(n - 2) where shape[i] < 1 { return nil }
        let h = shape[n - 2]
        let w = shape[n - 1]
        guard w > 1, h > 1, w * h <= 8_000_000 else { return nil }
        var out = [Float](repeating: 0, count: w * h)
        var key = [NSNumber](repeating: NSNumber(value: 0), count: n)
        for y in 0..<h {
            key[n - 2] = NSNumber(value: y)
            for x in 0..<w {
                key[n - 1] = NSNumber(value: x)
                out[y * w + x] = arr[key].floatValue
            }
        }
        return (w, h, out)
    }

    /// Bilinear resize of a single-channel Float plane.
    private static func resized(_ src: [Float], _ sw: Int, _ sh: Int, to W: Int, _ H: Int) -> [Float] {
        if sw == W && sh == H { return src }
        var out = [Float](repeating: 0, count: W * H)
        let kx = Float(sw) / Float(W)
        let ky = Float(sh) / Float(H)
        for y in 0..<H {
            let fy = max(0, (Float(y) + 0.5) * ky - 0.5)
            let y0 = min(Int(fy), sh - 1)
            let y1 = min(y0 + 1, sh - 1)
            let ty = fy - Float(y0)
            for x in 0..<W {
                let fx = max(0, (Float(x) + 0.5) * kx - 0.5)
                let x0 = min(Int(fx), sw - 1)
                let x1 = min(x0 + 1, sw - 1)
                let tx = fx - Float(x0)
                let a = src[y0 * sw + x0] + (src[y0 * sw + x1] - src[y0 * sw + x0]) * tx
                let b = src[y1 * sw + x0] + (src[y1 * sw + x1] - src[y1 * sw + x0]) * tx
                out[y * W + x] = a + (b - a) * ty
            }
        }
        return out
    }

    /// IEEE 754 half to Float without the Float16 type (unavailable on some targets).
    private static func halfToFloat(_ h: UInt16) -> Float {
        let sign: Float = (h & 0x8000) != 0 ? -1 : 1
        let exp = Int((h >> 10) & 0x1F)
        let mant = Float(h & 0x3FF)
        if exp == 0 { return sign * mant * 5.9604645e-8 }   // subnormal: mant * 2^-24
        if exp == 31 { return mant == 0 ? sign * Float.infinity : Float.nan }
        return sign * (1 + mant / 1024) * Float(pow(2.0, Double(exp - 15)))
    }
}
