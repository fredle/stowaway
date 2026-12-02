import Foundation

/// Port of the prototype's findSpot: look for a nearness edge and return a
/// spot just behind the nearer object, or an open spot when there is none.
enum SpotFinder {
    struct Spot {
        /// Centre of the creature's square, image pixels.
        let cx: Double
        let cy: Double
        /// Side of the creature's square, pixels (not yet rounded).
        let size: Double
        /// Nearness at the creature (the far side of the edge); 255 in the open.
        let nearness: Double
        /// Fraction of the footprint left showing.
        let visible: Double
        let behind: Bool
    }

    static func find(in map: NearnessMap, difficulty: Difficulty = .normal) -> Spot {
        // Try the difficulty's own visibility window first, then the
        // next-closer one, before giving up and sitting in the open.
        for window in difficulty.windows {
            if let spot = search(in: map, window: window, scale: difficulty.creatureScale) {
                return spot
            }
        }
        return openSpot(in: map, scale: difficulty.creatureScale)
    }

    private static func search(in map: NearnessMap, window: Difficulty.VisibilityWindow,
                               scale: Double) -> Spot? {
        let W = Double(map.width)
        let H = Double(map.height)
        func at(_ x: Double, _ y: Double) -> Double {
            Double(map.at(Int(x), Int(y)))
        }
        let g = max(4.0, (W / 160).rounded())
        var best: Spot? = nil
        var bestScore = -Double.infinity

        for _ in 0..<6000 {
            let x = rnd(0.08 * W, 0.92 * W)
            let y = rnd(0.12 * H, 0.92 * H)
            let gx = at(x + g, y) - at(x - g, y)
            let gy = at(x, y + g) - at(x, y - g)
            let mag = (gx * gx + gy * gy).squareRoot()
            if mag < 20 { continue }
            let fx = -gx / mag   // unit vector pointing to the far side
            let fy = -gy / mag
            let df = at(x + fx * 2.5 * g, y + fy * 2.5 * g)
            let dn = at(x - fx * 2.5 * g, y - fy * 2.5 * g)
            if dn - df < 24 { continue }
            let S = W * (0.035 + 0.055 * (df / 255)) * scale
            let off = rnd(0.05, 0.3)
            let cx = x + fx * S * off
            let cy = y + fy * S * off
            if cx < S * 0.6 || cy < S * 0.6 || cx > W - S * 0.6 || cy > H - S * 0.6 { continue }

            // Sample the creature footprint: how much shows, how much hangs
            // over deeper background.
            var n = 0, vis = 0, far = 0, eyes = 0, eyesN = 0
            for j in 0..<12 {
                for i in 0..<12 {
                    let u = (Double(i) + 0.5) / 12 - 0.5
                    let v = (Double(j) + 0.5) / 12 - 0.5
                    if u * u + v * v > 0.2 { continue }
                    let d = at(cx + u * S, cy + v * S)
                    n += 1
                    let shown = d <= df + 10
                    if shown { vis += 1 }
                    if d < df - 22 { far += 1 }
                    if v > -0.2 && v < 0.05 {
                        eyesN += 1
                        if shown { eyes += 1 }
                    }
                }
            }
            if n == 0 || eyesN == 0 { continue }
            let visF = Double(vis) / Double(n)
            let farF = Double(far) / Double(n)
            let eyeF = Double(eyes) / Double(eyesN)
            if !window.visible.contains(visF) || eyeF < window.eyesMin { continue }
            let upBonus: Double = fy <= 0.3 ? 15 : 0
            let score = min(dn - df, 90) * 0.5 + upBonus - farF * 45 + rnd(0, 22)
            if best == nil || score > bestScore {
                best = Spot(cx: cx, cy: cy, size: S, nearness: df, visible: visF, behind: true)
                bestScore = score
            }
        }
        return best
    }

    /// No usable edge: sit in the open, small, lower half, leaning on camouflage.
    private static func openSpot(in map: NearnessMap, scale: Double) -> Spot {
        let W = Double(map.width)
        let H = Double(map.height)
        let cx = rnd(0.15 * W, 0.85 * W)
        let cy = rnd(0.5 * H, 0.88 * H)
        let d = Double(map.at(Int(cx), Int(cy)))
        return Spot(cx: cx, cy: cy, size: W * (0.035 + 0.045 * (d / 255)) * scale,
                    nearness: 255, visible: 1, behind: false)
    }

    private static func rnd(_ a: Double, _ b: Double) -> Double {
        a + Double.random(in: 0..<1) * (b - a)
    }
}
