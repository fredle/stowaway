import UIKit

enum CreatureArt {
    /// A Santa hat (Festive). Colours are RGB 0...255; in a hidden-creature
    /// sprite they are pulled towards the photo like the body is.
    struct Hat {
        var red: [Double]
        var white: [Double]

        static let standard = Hat(red: FestiveHat.red, white: FestiveHat.white)
    }

    /// The creature on a transparent square, for the collection and results.
    /// `silhouette` draws it as a flat dark shape.
    static func image(species: Species, side: CGFloat, silhouette: Bool, hat: Bool = false) -> UIImage {
        let scale: CGFloat = 3
        let px = max(1, Int((max(side, 1) * scale).rounded()))
        let fpx = CGFloat(px)
        let body = [species.red, species.green, species.blue]
        var buf = [UInt8](repeating: 0, count: px * px * 4)
        buf.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Void in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(data: base, width: px, height: px, bitsPerComponent: 8,
                                      bytesPerRow: px * 4, space: PixelImage.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return }
            ctx.interpolationQuality = .high
            // y-down drawing space, so memory row 0 is the top (ears up).
            ctx.translateBy(x: 0, y: fpx)
            ctx.scaleBy(x: 1, y: -1)
            drawShapes(in: ctx, s: fpx, ears: species.ears, body: body, hat: hat ? .standard : nil)
            if silhouette {
                ctx.setBlendMode(.sourceIn)
                ctx.setFillColor(CGColor(srgbRed: 0.16, green: 0.16, blue: 0.19, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: fpx, height: fpx))
            }
        }
        let pixels = PixelImage(width: px, height: px, data: buf)
        guard let cg = pixels.makeCGImage(opaque: false) else { return UIImage() }
        return UIImage(cgImage: cg, scale: scale, orientation: .up)
    }

    /// Renders the creature as the prototype's sprite canvas does: centred
    /// rotation, optional mirror, 0.86 scale, then a gaussian blur of `blur`
    /// pixels (standard deviation). Returns S*S*4 un-premultiplied RGBA values
    /// in 0...255, rows top-down (like canvas getImageData).
    static func sprite(side: Int, ears: Species.Ears, body: [Double], hat: Hat? = nil,
                       rotation: Double, mirror: Bool, blur: Double) -> [Double] {
        let S = max(1, side)
        let fs = CGFloat(S)
        var buf = [UInt8](repeating: 0, count: S * S * 4)
        buf.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Void in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(data: base, width: S, height: S, bitsPerComponent: 8,
                                      bytesPerRow: S * 4, space: PixelImage.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return }
            ctx.translateBy(x: 0, y: fs)
            ctx.scaleBy(x: 1, y: -1)
            let half = fs / 2
            ctx.translateBy(x: half, y: half)
            ctx.rotate(by: CGFloat(rotation))
            if mirror { ctx.scaleBy(x: -1, y: 1) }
            ctx.scaleBy(x: 0.86, y: 0.86)
            ctx.translateBy(x: -half, y: -half)
            drawShapes(in: ctx, s: fs, ears: ears, body: body, hat: hat)
        }
        var f = buf.map { Double($0) }
        if blur >= 0.2 {
            f = gaussian(f, width: S, height: S, sigma: blur)
        }
        for p in 0..<(S * S) {
            let k = p * 4
            let a = f[k + 3]
            if a > 0.0001 {
                let m = 255 / a
                f[k] = min(255, f[k] * m)
                f[k + 1] = min(255, f[k + 1] * m)
                f[k + 2] = min(255, f[k + 2] * m)
                f[k + 3] = min(255, a)
            } else {
                f[k] = 0; f[k + 1] = 0; f[k + 2] = 0; f[k + 3] = 0
            }
        }
        return f
    }

    // MARK: - Drawing (port of drawCreature)

    /// Draws in a y-down space of side `s` (the caller flips the CTM).
    private static func drawShapes(in ctx: CGContext, s: CGFloat, ears: Species.Ears, body: [Double], hat: Hat? = nil) {
        func color(_ c: [Double], _ k: Double = 1) -> CGColor {
            func ch(_ v: Double) -> CGFloat {
                CGFloat(min(max((v * k).rounded(), 0), 255) / 255)
            }
            return CGColor(srgbRed: ch(c[0]), green: ch(c[1]), blue: ch(c[2]), alpha: 1)
        }
        func mix(_ a: [Double], _ b: [Double], _ t: Double) -> [Double] {
            [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]
        }
        func rect(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> CGRect {
            CGRect(x: (x - rx) * s, y: (y - ry) * s, width: 2 * rx * s, height: 2 * ry * s)
        }
        func e(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ fill: CGColor) {
            ctx.setFillColor(fill)
            ctx.fillEllipse(in: rect(x, y, rx, ry))
        }

        let base = color(body)
        let dark = color(body, 0.62)
        let light = color(mix(body, [255, 255, 255], 0.35))

        // ears
        switch ears {
        case .round:
            e(0.25, 0.27, 0.12, 0.12, base); e(0.75, 0.27, 0.12, 0.12, base)
            e(0.25, 0.27, 0.06, 0.06, dark); e(0.75, 0.27, 0.06, 0.06, dark)
        case .pointy, .horns:
            ctx.setFillColor(ears == .horns ? light : base)
            for sx: CGFloat in [0.28, 0.72] {
                let d: CGFloat = sx < 0.5 ? -1 : 1
                ctx.beginPath()
                ctx.move(to: CGPoint(x: (sx - 0.1) * s, y: 0.33 * s))
                ctx.addLine(to: CGPoint(x: (sx + 0.04 * d) * s, y: 0.06 * s))
                ctx.addLine(to: CGPoint(x: (sx + 0.1) * s, y: 0.33 * s))
                ctx.closePath()
                ctx.fillPath()
            }
        case .antennae:
            ctx.setStrokeColor(dark)
            ctx.setLineWidth(0.03 * s)
            ctx.setLineCap(.butt)
            for sx: CGFloat in [0.38, 0.62] {
                let tx: CGFloat = sx < 0.5 ? 0.28 : 0.72
                ctx.beginPath()
                ctx.move(to: CGPoint(x: sx * s, y: 0.28 * s))
                ctx.addLine(to: CGPoint(x: tx * s, y: 0.1 * s))
                ctx.strokePath()
                e(tx, 0.09, 0.05, 0.05, light)
            }
        }

        // feet
        e(0.36, 0.93, 0.11, 0.05, dark); e(0.64, 0.93, 0.11, 0.05, dark)

        // body with radial gradient
        ctx.saveGState()
        ctx.beginPath()
        ctx.addEllipse(in: rect(0.5, 0.58, 0.36, 0.36))
        ctx.clip()
        let colors = [color(body, 1.18), base, color(body, 0.7)] as CFArray
        let locations: [CGFloat] = [0, 0.7, 1]
        if let gradient = CGGradient(colorsSpace: PixelImage.sRGB, colors: colors, locations: locations) {
            ctx.drawRadialGradient(gradient,
                                   startCenter: CGPoint(x: 0.4 * s, y: 0.42 * s), startRadius: 0.05 * s,
                                   endCenter: CGPoint(x: 0.5 * s, y: 0.58 * s), endRadius: 0.45 * s,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        } else {
            ctx.setFillColor(base)
            ctx.fill(rect(0.5, 0.58, 0.36, 0.36))
        }
        ctx.restoreGState()

        // belly
        e(0.5, 0.72, 0.2, 0.17, light)

        // eyes (no highlight)
        let eyeWhite = CGColor(srgbRed: 230.0 / 255, green: 224.0 / 255, blue: 210.0 / 255, alpha: 1)
        let pupil = CGColor(srgbRed: 28.0 / 255, green: 26.0 / 255, blue: 24.0 / 255, alpha: 1)
        for ex: CGFloat in [0.37, 0.63] {
            e(ex, 0.47, 0.085, 0.095, eyeWhite)
            e(ex + 0.015, 0.48, 0.05, 0.055, pupil)
        }

        // mouth: arc from 0.15 pi to 0.85 pi below the centre (a smile in y-down space)
        ctx.setStrokeColor(dark)
        ctx.setLineWidth(0.018 * s)
        ctx.setLineCap(.round)
        ctx.beginPath()
        let r = 0.045 * s
        let cx = 0.5 * s
        let cy = 0.58 * s
        let steps = 16
        for i in 0...steps {
            let th = Double.pi * (0.15 + 0.7 * Double(i) / Double(steps))
            let p = CGPoint(x: cx + r * CGFloat(cos(th)), y: cy + r * CGFloat(sin(th)))
            if i == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
        }
        ctx.strokePath()

        if let hat { drawHat(in: ctx, s: s, hat: hat, color: color) }
    }

    /// A floppy Santa hat on top of the head: red cone leaning right, white
    /// brim and pom-pom, with a soft shade under the brim and on the cone.
    /// Drawn after the face, in the same unit space as the body.
    private static func drawHat(in ctx: CGContext, s: CGFloat, hat: Hat, color: ([Double], Double) -> CGColor) {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        func ell(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ fill: CGColor) {
            ctx.setFillColor(fill)
            ctx.fillEllipse(in: CGRect(x: (x - rx) * s, y: (y - ry) * s, width: 2 * rx * s, height: 2 * ry * s))
        }
        let red = color(hat.red, 1)
        let redShade = color(hat.red, 0.72)
        let white = color(hat.white, 1)
        let whiteShade = color(hat.white, 0.82)

        // cone
        let cone = CGMutablePath()
        cone.move(to: p(0.31, 0.31))
        cone.addQuadCurve(to: p(0.71, 0.11), control: p(0.33, 0.07))
        cone.addQuadCurve(to: p(0.69, 0.31), control: p(0.70, 0.22))
        cone.closeSubpath()
        ctx.addPath(cone)
        ctx.setFillColor(red)
        ctx.fillPath()
        // shade on the right side of the cone
        ctx.saveGState()
        ctx.addPath(cone)
        ctx.clip()
        ell(0.74, 0.27, 0.12, 0.2, redShade)
        ctx.restoreGState()

        // brim, with a shade just under it
        ell(0.5, 0.325, 0.2, 0.03, whiteShade)
        ell(0.5, 0.305, 0.2, 0.038, white)
        // pom-pom
        ell(0.715, 0.115, 0.055, 0.055, white)
        ell(0.73, 0.13, 0.03, 0.03, whiteShade)
    }

    // MARK: - Blur

    /// Separable gaussian on an RGBA float buffer; outside the buffer is transparent.
    private static func gaussian(_ src: [Double], width w: Int, height h: Int, sigma: Double) -> [Double] {
        let r = max(1, Int((sigma * 3).rounded(.up)))
        var kernel = [Double](repeating: 0, count: 2 * r + 1)
        var sum = 0.0
        for i in -r...r {
            let v = exp(-Double(i * i) / (2 * sigma * sigma))
            kernel[i + r] = v
            sum += v
        }
        for i in 0..<kernel.count { kernel[i] /= sum }

        var tmp = [Double](repeating: 0, count: src.count)
        for y in 0..<h {
            for x in 0..<w {
                var a0 = 0.0, a1 = 0.0, a2 = 0.0, a3 = 0.0
                for t in -r...r {
                    let xx = x + t
                    if xx < 0 || xx >= w { continue }
                    let k = (y * w + xx) * 4
                    let kw = kernel[t + r]
                    a0 += src[k] * kw; a1 += src[k + 1] * kw; a2 += src[k + 2] * kw; a3 += src[k + 3] * kw
                }
                let o = (y * w + x) * 4
                tmp[o] = a0; tmp[o + 1] = a1; tmp[o + 2] = a2; tmp[o + 3] = a3
            }
        }
        var out = [Double](repeating: 0, count: src.count)
        for y in 0..<h {
            for x in 0..<w {
                var a0 = 0.0, a1 = 0.0, a2 = 0.0, a3 = 0.0
                for t in -r...r {
                    let yy = y + t
                    if yy < 0 || yy >= h { continue }
                    let k = (yy * w + x) * 4
                    let kw = kernel[t + r]
                    a0 += tmp[k] * kw; a1 += tmp[k + 1] * kw; a2 += tmp[k + 2] * kw; a3 += tmp[k + 3] * kw
                }
                let o = (y * w + x) * 4
                out[o] = a0; out[o + 1] = a1; out[o + 2] = a2; out[o + 3] = a3
            }
        }
        return out
    }
}
