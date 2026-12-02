import Foundation

/// Port of the prototype's hideCreature: draws the creature into the photo at
/// `spot` so it takes on the photo's tone range, colour cast, focus, grain and
/// a contact shadow, and returns the tap target.
enum Compositor {
    static func hide(in image: inout PixelImage, map D: NearnessMap,
                     spot: SpotFinder.Spot, species: Species,
                     difficulty: Difficulty = .normal, festive: Bool = false) -> HiddenTarget {
        let W = image.width
        let H = image.height
        let px = image.data   // the untouched photo, for reading
        let S = max(2, min(Int(spot.size.rounded()), W, H))
        let Sd = Double(S)
        let x0 = min(max(Int((spot.cx - Sd / 2).rounded()), 0), W - S)
        let y0 = min(max(Int((spot.cy - Sd / 2).rounded()), 0), H - S)
        let dc = spot.nearness
        func near(_ x: Int, _ y: Int) -> Double { Double(D.at(x, y)) }

        // Photo patch under the creature, RGB as Double.
        var P = [Double](repeating: 0, count: S * S * 3)
        for j in 0..<S {
            for i in 0..<S {
                let s = ((y0 + j) * W + x0 + i) * 4
                let k = (j * S + i) * 3
                P[k] = Double(px[s]); P[k + 1] = Double(px[s + 1]); P[k + 2] = Double(px[s + 2])
            }
        }

        // Local colour and brightness behind the creature.
        var r = 0.0, g = 0.0, b = 0.0
        var n = 0
        for j in stride(from: 0, to: S, by: 3) {
            for i in stride(from: 0, to: S, by: 3) {
                if near(x0 + i, y0 + j) > dc + 10 { continue }
                let k = (j * S + i) * 3
                r += P[k]; g += P[k + 1]; b += P[k + 2]
                n += 1
            }
        }
        let local: [Double] = n > 0 ? [r / Double(n), g / Double(n), b / Double(n)] : [128, 128, 128]
        let luma = (0.3 * local[0] + 0.59 * local[1] + 0.11 * local[2]) / 255
        let camo = spot.behind ? difficulty.camouflageBehind : difficulty.camouflageOpen
        let base = [species.red, species.green, species.blue]
        let body = [0, 1, 2].map { base[$0] + (local[$0] - base[$0]) * camo }

        // Tone range, sharpness and grain of the photo around the spot.
        let wx0 = clamp(Double(Int(Double(x0) - Sd / 2)), 0, Double(max(0, W - 2)))
        let wy0 = clamp(Double(Int(Double(y0) - Sd / 2)), 0, Double(max(0, H - 1)))
        let wxi = Int(wx0), wyi = Int(wy0)
        let ww = min(2 * S, W - wxi - 1)
        let wh = min(2 * S, H - wyi)
        func lum(_ x: Int, _ y: Int) -> Double {
            let k = (y * W + x) * 4
            return 0.3 * Double(px[k]) + 0.59 * Double(px[k + 1]) + 0.11 * Double(px[k + 2])
        }
        var ls: [Double] = []
        ls.reserveCapacity(max(0, (wh / 2 + 1) * (ww / 2 + 1)))
        var edge = 0.0
        if ww > 1 && wh > 0 {
            for j in stride(from: 0, to: wh, by: 2) {
                for i in stride(from: 0, to: ww - 1, by: 2) {
                    let l = lum(wxi + i, wyi + j)
                    ls.append(l)
                    edge += abs(l - lum(wxi + i + 1, wyi + j))
                }
            }
        }
        var tLo = 0.0, tHi = 255.0
        var sharp = 1.0
        if !ls.isEmpty {
            ls.sort()
            tLo = ls[Int(Double(ls.count) * 0.04)] * 0.85
            tHi = min(255, ls[min(ls.count - 1, Int(Double(ls.count) * 0.96))] * 1.03 + 4)
            sharp = edge / Double(ls.count)   // about 1 for soft areas, 8 or more for crisp ones
        }
        if tHi - tLo < 80 {
            let m = (tHi + tLo) / 2
            tLo = max(0, m - 40)
            tHi = min(255, m + 40)
        }
        let blurPx = clamp(1.8 - sharp / 5, 0.5, 1.8) * Sd / 90
        let grainAmp = clamp(sharp * 0.7, 2, 9)
        let cast = local.map { 1 + 0.35 * ($0 / max(luma * 255, 1) - 1) }

        // In the open: a soft shadow on the ground under the feet.
        if !spot.behind {
            for j in 0..<S {
                for i in 0..<S {
                    let ex = (Double(i) - Sd / 2) / (0.36 * Sd)
                    let ey = (Double(j) - 0.88 * Sd) / (0.08 * Sd)
                    let e = ex * ex + ey * ey
                    if e >= 1 { continue }
                    let k = (j * S + i) * 3
                    let m = 1 - 0.38 * (1 - e)
                    P[k] *= m; P[k + 1] *= m; P[k + 2] *= m
                }
            }
        }

        // Festive: a Santa hat that camouflages like the body (same pull towards the local colour).
        let hat: CreatureArt.Hat? = festive
            ? CreatureArt.Hat(red: zip(FestiveHat.red, local).map { $0 + ($1 - $0) * camo },
                              white: zip(FestiveHat.white, local).map { $0 + ($1 - $0) * camo })
            : nil
        var C = CreatureArt.sprite(side: S, ears: species.ears, body: body, hat: hat,
                                   rotation: rnd(-0.2, 0.2), mirror: Double.random(in: 0..<1) < 0.5,
                                   blur: blurPx)
        let satK = clamp(saturation(px) / 0.22, 0, 1)   // grey photo, grey creature

        // Composite, letting nearer photo pixels cover the creature.
        var sx = 0.0, sy = 0.0, sw = 0.0
        let rr = Sd * 0.14
        let ring: [(Double, Double)] = [(1, 0), (0.7, 0.7), (0, 1), (-0.7, 0.7),
                                        (-1, 0), (-0.7, -0.7), (0, -1), (0.7, -0.7)]
        for j in 0..<S {
            for i in 0..<S {
                let k = (j * S + i) * 4
                var a = C[k + 3] / 255
                if a <= 0 { continue }
                let d = near(x0 + i, y0 + j)
                a *= 1 - clamp((d - (dc + 5)) / 8, 0, 1)
                if a <= 0 { continue }
                let grain = rnd(-grainAmp, grainAmp)
                // The object in front shades the part of the creature next to it.
                var occ = 0
                for (dx, dy) in ring {
                    let xx = min(max(Int(Double(x0 + i) + dx * rr), 0), W - 1)
                    let yy = min(max(Int(Double(y0 + j) + dy * rr), 0), H - 1)
                    if near(xx, yy) > dc + 10 { occ += 1 }
                }
                let shade = 1 - 0.5 * (Double(occ) / 8)
                let cl = 0.3 * C[k] + 0.59 * C[k + 1] + 0.11 * C[k + 2]
                for q in 0..<3 {
                    let v = cl + (C[k + q] - cl) * satK
                    C[k + q] = (tLo + (v / 255) * (tHi - tLo)) * cast[q] * shade
                }
                let p = (j * S + i) * 3
                for q in 0..<3 {
                    P[p + q] = P[p + q] * (1 - a) + clamp(C[k + q] + grain, 0, 255) * a
                }
                sx += Double(i) * a
                sy += Double(j) * a
                sw += a
            }
        }

        // Write the patch back.
        for j in 0..<S {
            for i in 0..<S {
                let dst = ((y0 + j) * W + x0 + i) * 4
                let k = (j * S + i) * 3
                image.data[dst] = UInt8(clamp(P[k].rounded(), 0, 255))
                image.data[dst + 1] = UInt8(clamp(P[k + 1].rounded(), 0, 255))
                image.data[dst + 2] = UInt8(clamp(P[k + 2].rounded(), 0, 255))
                image.data[dst + 3] = 255
            }
        }

        return HiddenTarget(
            x: sw > 0 ? Double(x0) + sx / sw : spot.cx,
            y: sw > 0 ? Double(y0) + sy / sw : spot.cy,
            radius: max(Sd * 0.6, Double(W) * 0.035),
            size: S,
            species: species,
            behind: spot.behind
        )
    }

    /// Mean saturation of the photo, 0 (greyscale) to 1, sampling every 97th pixel.
    private static func saturation(_ px: [UInt8]) -> Double {
        var s = 0.0
        var n = 0
        var i = 0
        let step = 4 * 97
        while i + 2 < px.count {
            let r = px[i], g = px[i + 1], b = px[i + 2]
            let mx = max(r, g, b)
            let mn = min(r, g, b)
            s += mx > 0 ? Double(mx - mn) / Double(mx) : 0
            n += 1
            i += step
        }
        return n > 0 ? s / Double(n) : 0
    }

    private static func clamp(_ v: Double, _ a: Double, _ b: Double) -> Double {
        max(a, min(b, v))
    }

    private static func rnd(_ a: Double, _ b: Double) -> Double {
        a + Double.random(in: 0..<1) * (b - a)
    }
}
