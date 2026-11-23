import Foundation

/// Faults counted per day, week or month, split between the dominant cause and the rest.
///
/// WHY a model type and not chart code: the overview chart, the bench (`RealFolderReport`) and
/// the tests read the same buckets. The former chart bucketed by day whatever the span, so a
/// folder covering eight months drew 240 hairline bars, and the period it showed came from a
/// date that could be "now" (OTA logs without timestamp, fixed 2026-11-23).
struct FaultTimeline: Sendable, Equatable {

    enum Unit: Sendable, Equatable {
        case day, week, month

        var component: Calendar.Component {
            switch self {
            case .day: .day
            case .week: .weekOfYear
            case .month: .month
            }
        }
    }

    struct Bucket: Identifiable, Sendable, Equatable {
        let start: Date
        /// Faults explained by the dominant cause.
        let main: Int
        /// Every other fault (other causes and unexplained ones).
        let other: Int

        var id: Date { start }
        var total: Int { main + other }
    }

    let unit: Unit
    /// Continuous from the first fault to the last: empty days are drawn, so a gap is visible.
    let buckets: [Bucket]

    var peak: Int { buckets.map(\.total).max() ?? 0 }

    static let empty = FaultTimeline(unit: .day, buckets: [])

    /// Days up to 2 months, weeks up to 2 years, months beyond: always ≤ ~100 bars.
    static func unit(forSpanFrom start: Date, to end: Date, calendar: Calendar) -> Unit {
        let days = calendar.dateComponents([.day], from: start, to: end).day ?? 0
        if days <= 62 { return .day }
        if days <= 730 { return .week }
        return .month
    }

    /// - Parameters:
    ///   - faults: date and pattern of every fault (logs with `countsAsFault`).
    ///   - mainPatternID: the dominant cause, counted in `main`; nil puts everything in `other`.
    static func make(faults: [(date: Date, patternID: String?)],
                     mainPatternID: String?,
                     calendar: Calendar = .current) -> FaultTimeline {
        guard let first = faults.map(\.date).min(), let last = faults.map(\.date).max() else { return .empty }
        let unit = unit(forSpanFrom: first, to: last, calendar: calendar)

        func bucketStart(_ date: Date) -> Date {
            calendar.dateInterval(of: unit.component, for: date)?.start ?? calendar.startOfDay(for: date)
        }

        var counts: [Date: (main: Int, other: Int)] = [:]
        for fault in faults {
            let key = bucketStart(fault.date)
            var entry = counts[key, default: (0, 0)]
            if let main = mainPatternID, fault.patternID == main { entry.main += 1 } else { entry.other += 1 }
            counts[key] = entry
        }

        var buckets: [Bucket] = []
        var cursor = bucketStart(first)
        let end = bucketStart(last)
        // Hard stop: a corrupted date (year 1 or 9999) must not build millions of buckets.
        while cursor <= end && buckets.count < 400 {
            let entry = counts[cursor] ?? (0, 0)
            buckets.append(Bucket(start: cursor, main: entry.main, other: entry.other))
            guard let next = calendar.date(byAdding: unit.component, value: 1, to: cursor) else { break }
            cursor = next
        }
        return FaultTimeline(unit: unit, buckets: buckets)
    }
}
