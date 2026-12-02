import UIKit
import CoreImage

/// An RGBA8 pixel buffer: sRGB, premultiplied alpha (RGBA byte order, alpha
/// last), rows top-down in memory, 4 bytes per pixel, no row padding.
struct PixelImage {
    static let sRGB: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    let width: Int
    let height: Int
    var data: [UInt8]

    init(width: Int, height: Int, data: [UInt8]) {
        self.width = width
        self.height = height
        self.data = data
    }

    /// Draws `photo` upright (orientation applied) with its longest side at
    /// most `maxSide` pixels, on a white background so every pixel is opaque.
    init?(photo: UIImage, maxSide: Int) {
        guard let cg = PixelImage.cgImage(of: photo) else { return nil }
        let orientation = photo.imageOrientation
        let swap: Bool
        switch orientation {
        case .left, .leftMirrored, .right, .rightMirrored:
            swap = true
        default:
            swap = false
        }
        let ow = swap ? cg.height : cg.width
        let oh = swap ? cg.width : cg.height
        guard ow > 0, oh > 0 else { return nil }
        let k = min(1.0, Double(maxSide) / Double(max(ow, oh)))
        let w = max(1, Int((Double(ow) * k).rounded()))
        let h = max(1, Int((Double(oh) * k).rounded()))
        let fw = CGFloat(w)
        let fh = CGFloat(h)

        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok = buf.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: PixelImage.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: fw, height: fh))
            ctx.interpolationQuality = .high

            // CG space is y-up; drawing a CGImage unrotated puts its top row in
            // memory row 0. These transforms apply the UIImage orientation.
            var t = CGAffineTransform.identity
            switch orientation {
            case .down, .downMirrored:
                t = t.translatedBy(x: fw, y: fh).rotated(by: .pi)
            case .left, .leftMirrored:
                t = t.translatedBy(x: fw, y: 0).rotated(by: .pi / 2)
            case .right, .rightMirrored:
                t = t.translatedBy(x: 0, y: fh).rotated(by: -.pi / 2)
            default:
                break
            }
            switch orientation {
            case .upMirrored, .downMirrored:
                t = t.translatedBy(x: fw, y: 0).scaledBy(x: -1, y: 1)
            case .leftMirrored, .rightMirrored:
                t = t.translatedBy(x: fh, y: 0).scaledBy(x: -1, y: 1)
            default:
                break
            }
            ctx.concatenate(t)
            if swap {
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: fh, height: fw))
            } else {
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: fw, height: fh))
            }
            return true
        }
        guard ok else { return nil }
        self.init(width: w, height: h, data: buf)
    }

    /// A CGImage over a copy of the pixels. `opaque` ignores the alpha byte.
    func makeCGImage(opaque: Bool) -> CGImage? {
        guard width > 0, height > 0, data.count >= width * height * 4 else { return nil }
        guard let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: PixelImage.sRGB,
                       bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
    }

    private static func cgImage(of photo: UIImage) -> CGImage? {
        if let cg = photo.cgImage { return cg }
        if let ci = photo.ciImage {
            return CIContext(options: nil).createCGImage(ci, from: ci.extent)
        }
        return nil
    }
}
