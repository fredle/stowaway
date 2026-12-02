import SwiftUI

/// The Festive (Christmas) season, in one place. FESTIVE.md at the repo root
/// describes the same rules for the Android port; keep the two in step.
///
/// - Free window: the Festive theme is playable by everyone, without the
///   purchase, from 1 December to 6 January inclusive (device local date).
///   Outside it, Festive behaves like every other paid theme.
/// - Light snow on Home and the creature's Santa hat on Home follow the same window.
/// - Smart-pick boost: during December, photos taken on 20-31 December of a
///   past year score a little higher (see `PhotoScorer`, `PhotoMeta.festiveBoost`).
enum Festive {
    // MARK: Dates (the only place they are written)

    static let seasonStartMonth = 12
    static let seasonStartDay = 1
    /// Last free day, inclusive.
    static let seasonEndMonth = 1
    static let seasonEndDay = 6

    /// The smart-pick boost: only while the current month is this one ...
    static let boostMonth = 12
    /// ... for photos taken from this day of that month, in a past year.
    static let boostFromDay = 20
    /// Added to the photo score (depth effect and favourite are +0.3 each).
    static let boostScore = 0.25

    // MARK: Season

    /// DEBUG launch argument `-festive on|off` forces the season; anything else follows the date.
    private static var forced: Bool? {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "festive")?.lowercased() {
        case "on": return true
        case "off": return false
        default: return nil
        }
        #else
        return nil
        #endif
    }

    /// 1 December to 6 January, by the device's calendar and local date.
    static func isInSeason(_ now: Date = Date()) -> Bool {
        if let forced { return forced }
        let c = Calendar.current.dateComponents([.month, .day], from: now)
        guard let month = c.month, let day = c.day else { return false }
        if month == seasonStartMonth { return day >= seasonStartDay }
        if month == seasonEndMonth { return day <= seasonEndDay }
        return false
    }

    /// Festive is playable without the purchase.
    static var isFree: Bool { isInSeason() }

    /// "6 January" in the player's language: the next last free day.
    static func endDateText(_ now: Date = Date()) -> String {
        let calendar = Calendar.current
        var year = calendar.component(.year, from: now)
        if calendar.component(.month, from: now) == seasonStartMonth { year += 1 }
        let parts = DateComponents(year: year, month: seasonEndMonth, day: seasonEndDay)
        guard let date = calendar.date(from: parts) else { return "" }
        return date.formatted(.dateTime.day().month(.wide))
    }

    /// "Free until 6 January". Only meaningful inside the window.
    static var freeUntilText: String {
        Theme.format("festive.freeUntil", endDateText())
    }

    // MARK: Smart picks

    /// December only (or forced on in DEBUG).
    static func boostActive(_ now: Date = Date()) -> Bool {
        if let forced { return forced }
        return Calendar.current.component(.month, from: now) == boostMonth
    }

    /// A photo taken 20-31 December of an earlier year, while the boost is active.
    static func boosts(_ photoDate: Date?, now: Date = Date()) -> Bool {
        guard boostActive(now), let photoDate else { return false }
        let calendar = Calendar.current
        let c = calendar.dateComponents([.year, .month, .day], from: photoDate)
        guard let year = c.year, let month = c.month, let day = c.day else { return false }
        return month == boostMonth && day >= boostFromDay && year < calendar.component(.year, from: now)
    }

    /// Photo-library date ranges of the festive theme: 1 December to 6 January
    /// (the end is exclusive: 7 January), for the last 40 seasons.
    static func dateRanges(now: Date = Date()) -> [(from: Date, to: Date)] {
        let calendar = Calendar.current
        let thisYear = calendar.component(.year, from: now)
        var out: [(Date, Date)] = []
        for year in (thisYear - 40)...thisYear {
            guard let from = calendar.date(from: DateComponents(year: year, month: seasonStartMonth, day: seasonStartDay)),
                  let to = calendar.date(from: DateComponents(year: year + 1, month: seasonEndMonth, day: seasonEndDay + 1))
            else { continue }
            out.append((from, to))
        }
        return out
    }
}

/// The creature's Santa hat, drawn with the creature (see `CreatureArt`).
enum FestiveHat {
    /// Cloth red and fur white as RGB 0...255.
    static let red: [Double] = [196, 42, 50]
    static let white: [Double] = [246, 244, 238]
}

/// Gentle falling snow. Not interactive. With Reduce Motion on, the flakes
/// are drawn once and do not move.
struct SnowView: View {
    var flakes = 36
    /// Overall strength, 0...1.
    var opacity = 0.85
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                Canvas { context, size in draw(context, size, time: 3) }
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    Canvas { context, size in
                        draw(context, size, time: timeline.date.timeIntervalSinceReferenceDate)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func unit(_ i: Int, _ salt: Double) -> Double {
        let v = sin(Double(i) * 12.9898 + salt * 78.233) * 43758.5453
        return v - v.rounded(.down)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, time: TimeInterval) {
        guard size.width > 0, size.height > 0 else { return }
        for i in 0..<flakes {
            let radius = 1.4 + unit(i, 1) * 2.6
            let fall = 0.035 + unit(i, 2) * 0.05          // screens per second
            let phase = unit(i, 3)
            let progress = (time * fall + phase).truncatingRemainder(dividingBy: 1)
            let y = progress * (size.height + 20) - 10
            let sway = sin(time * (0.4 + unit(i, 4) * 0.5) + phase * 6.28) * (6 + unit(i, 5) * 10)
            let x = unit(i, 6) * size.width + sway
            let alpha = (0.45 + unit(i, 7) * 0.5) * opacity
            let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(alpha)))
        }
    }
}
