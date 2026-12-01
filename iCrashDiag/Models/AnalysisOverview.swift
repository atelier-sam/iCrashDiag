import Foundation

/// Everything the analysis screen shows, computed once from the logs and the report.
///
/// WHY one value: the former overview computed its numbers tile by tile, each over a different
/// set of logs (369 files, 322 faults, 313 "hardware events", 276 reboots on the same screen),
/// and nothing said how they related. Here every count comes from one pass, and `filesRead`
/// = `faults` + `otherLogs` + `telemetry` holds by construction.
struct AnalysisOverview: Sendable {

    /// One cause of faults: a knowledge-base pattern and the faults it explains.
    struct Cause: Identifiable, Sendable {
        let patternID: String
        let title: String
        let severity: Severity
        let component: String
        let count: Int
        let first: Date
        let last: Date
        /// Hardware origin (`FaultOrigin`): only then is `component` a part to check.
        var pointsAtHardware: Bool = false

        var id: String { patternID }

        /// "GPU hang — graphics processor lockup" → "GPU hang"; "SMC BSC failure on battery
        /// keys (TB0T / TB0V): battery data path not answering" → "SMC BSC failure on battery
        /// keys (TB0T / TB0V)". The full title stays in the detail and the tooltip.
        var shortTitle: String { Self.shorten(title) }

        static func shorten(_ title: String) -> String {
            var cut = title.endIndex
            for separator in [" — ", ": "] {
                if let r = title.range(of: separator), r.lowerBound < cut { cut = r.lowerBound }
            }
            let short = title[..<cut].trimmingCharacters(in: .whitespaces)
            return short.isEmpty ? title : short
        }
    }

    /// What, in the logs of the dominant cause, shows that cause.
    struct Evidence: Identifiable, Sendable {
        enum Kind: Sendable { case panicLine, missingSensor, silentService }
        let kind: Kind
        let text: String
        /// Logs of the dominant cause that carry it.
        let count: Int

        var id: String { "\(kind)|\(text)" }
    }

    let filesRead: Int
    /// Logs that feed the verdict (`CrashLog.countsAsFault`).
    let faults: Int
    /// Listed, never judged: reset records, resource excess, simulated reports, unknown types.
    let otherLogs: Int
    /// Apple analytics set aside.
    let telemetry: Int
    /// Faults no knowledge-base pattern explains.
    let unexplainedFaults: Int
    /// Faults that restarted the device (kernel panics, watchdogs).
    let reboots: Int
    /// In the report's order: severity band, then count.
    let causes: [Cause]
    /// The cause the verdict names (`AnalysisReport.dominantDiagnosis`), if any.
    let dominant: Cause?
    /// First to last fault (all logs when there is no fault).
    let period: DateInterval?
    let primaryDevice: String?
    let iosVersion: String?
    let evidence: [Evidence]
    let timeline: FaultTimeline

    // MARK: Restarts and errors
    //
    // WHY two groups: « 321 pannes » for an iPhone that restarted 250 times and logged 71 app
    // errors made it look ravaged (Sam, 2026-12-01: « la plupart ne sont pas des vraies pannes :
    // c'est juste des erreurs »). A restart (`CrashLog.isRebootEvent`) is the fault the customer
    // lives; the rest is listed, folded, never headlined. `var` with defaults: built by `make`,
    // and a test can still write an overview with the memberwise init.

    /// Causes of the restarts, most frequent first; `count` is that cause's restarts.
    var restartCauses: [Cause] = []
    /// Causes of the errors that did not restart the iPhone; `count` is that cause's errors.
    var errorCauses: [Cause] = []
    /// Restarts no pattern explains.
    var unexplainedRestarts: Int = 0

    /// Faults that did not restart the iPhone: app crashes, memory kills, GPU, update errors.
    var errors: Int { max(0, faults - reboots) }

    /// The restart causes in plain sight: the verdict's cause, and any other HARDWARE cause that
    /// recurs (`recurringHardwareThreshold`), three at most. With none of those, the first three.
    /// WHY: an iPhone usually has one fault, and five causes on the first screen buried it
    /// (Sam, 2026-11-23: « sur un problème, sur un iPhone, il y a une seule chose »); a second
    /// recurring hardware cause (flex AND battery) is a second fault, so it stays visible.
    var shownRestartCauses: [Cause] {
        let marked = restartCauses.filter {
            $0.patternID == dominant?.patternID
                || ($0.pointsAtHardware && $0.count >= Self.recurringHardwareThreshold)
        }
        return Array((marked.isEmpty ? restartCauses : marked).prefix(3))
    }

    /// The other restart causes, folded under "Other causes".
    var foldedRestartCauses: [Cause] {
        let shown = Set(shownRestartCauses.map(\.patternID))
        return restartCauses.filter { !shown.contains($0.patternID) }
    }

    /// Restarts behind the fold: its causes and the unexplained restarts.
    var foldedRestarts: Int { foldedRestartCauses.reduce(unexplainedRestarts) { $0 + $1.count } }

    /// A hardware cause seen in at least this many logs is a fault of its own, not an accident.
    static let recurringHardwareThreshold = 3

    /// Calendar days covered by `period`, both ends included (1 April → 10 April = 10).
    func periodDays(calendar: Calendar = .current) -> Int {
        guard let period else { return 0 }
        let from = calendar.startOfDay(for: period.start)
        let to = calendar.startOfDay(for: period.end)
        return (calendar.dateComponents([.day], from: from, to: to).day ?? 0) + 1
    }

    static func make(logs: [CrashLog], report: AnalysisReport, calendar: Calendar = .current) -> AnalysisOverview {
        let faultLogs = logs.filter(\.countsAsFault)

        var dates: [String: (first: Date, last: Date)] = [:]
        for log in faultLogs {
            guard let id = log.diagnosis?.patternID else { continue }
            let d = log.timestamp
            let e = dates[id] ?? (d, d)
            dates[id] = (min(e.first, d), max(e.last, d))
        }
        let causes = report.topPatterns.compactMap { p -> Cause? in
            guard let span = dates[p.patternID] else { return nil }
            return Cause(patternID: p.patternID, title: p.title, severity: p.severity,
                         component: p.component, count: p.count, first: span.first, last: span.last,
                         pointsAtHardware: p.pointsAtHardware)
        }
        let dominantID = report.dominantDiagnosis?.patternID
        let dominant = causes.first { $0.patternID == dominantID }

        let restartLogs = faultLogs.filter(\.isRebootEvent)
        let errorLogs = faultLogs.filter { !$0.isRebootEvent }
        /// The causes of `group`, with their counts and dates in it, most frequent first (the
        /// report's order between equals).
        func grouped(_ group: [CrashLog]) -> [Cause] {
            var seen: [String: (count: Int, first: Date, last: Date)] = [:]
            for log in group {
                guard let id = log.diagnosis?.patternID else { continue }
                let d = log.timestamp
                let e = seen[id] ?? (0, d, d)
                seen[id] = (e.count + 1, min(e.first, d), max(e.last, d))
            }
            let ordered = causes.compactMap { c -> Cause? in
                guard let s = seen[c.patternID] else { return nil }
                return Cause(patternID: c.patternID, title: c.title, severity: c.severity, component: c.component,
                             count: s.count, first: s.first, last: s.last, pointsAtHardware: c.pointsAtHardware)
            }
            return ordered.enumerated().sorted { a, b in
                a.element.count != b.element.count ? a.element.count > b.element.count : a.offset < b.offset
            }.map(\.element)
        }

        // The period and the timeline follow the restarts when there are some: they are what
        // the customer lived, and errors would stretch the dates.
        let headline = restartLogs.isEmpty ? faultLogs : restartLogs
        let periodSource = headline.isEmpty ? logs.filter { !$0.category.isTelemetry } : headline
        let period: DateInterval? = {
            guard let a = periodSource.map(\.timestamp).min(), let b = periodSource.map(\.timestamp).max() else { return nil }
            return DateInterval(start: a, end: b)
        }()

        let dominantLogs = dominantID.map { id in faultLogs.filter { $0.diagnosis?.patternID == id } } ?? []

        return AnalysisOverview(
            filesRead: logs.count,
            faults: report.totalCrashes,
            otherLogs: report.otherLogsCount,
            telemetry: report.telemetryCount,
            unexplainedFaults: faultLogs.count { $0.diagnosis == nil },
            reboots: faultLogs.count(where: \.isRebootEvent),
            causes: causes,
            dominant: dominant,
            period: period,
            primaryDevice: report.deviceModels.max { $0.value < $1.value }?.key,
            iosVersion: mainIOSVersion(report.osVersions),
            evidence: evidence(in: dominantLogs),
            timeline: FaultTimeline.make(faults: headline.map { (date: $0.timestamp, patternID: $0.diagnosis?.patternID) },
                                         mainPatternID: dominantID, calendar: calendar),
            restartCauses: grouped(restartLogs),
            // A pattern that also restarted the iPhone stays with the restarts: one row per
            // cause in the rail (its list shows all its logs either way).
            errorCauses: grouped(errorLogs).filter { e in !restartLogs.contains { $0.diagnosis?.patternID == e.patternID } },
            unexplainedRestarts: restartLogs.count { $0.diagnosis == nil }
        )
    }

    /// Most frequent version number in `osVersions`, whose keys mix "iPhone OS 26.3.1 (23D8133)",
    /// "26.3.1" and bare builds ("23D8133", no number to read). Watch versions are left out:
    /// an iPhone extraction also carries the logs of its paired watch.
    static func mainIOSVersion(_ osVersions: [String: Int]) -> String? {
        var votes: [String: Int] = [:]
        for (key, count) in osVersions where !key.localizedCaseInsensitiveContains("watch") {
            guard let r = key.range(of: #"\b\d{1,2}\.\d+(\.\d+)?\b"#, options: .regularExpression) else { continue }
            votes[String(key[r]), default: 0] += count
        }
        return votes.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key
    }

    /// The panic line, missing sensors and silent services found in the dominant cause's logs.
    static func evidence(in logs: [CrashLog]) -> [Evidence] {
        // Panic lines are grouped by their core: what comes before " (" and with standalone
        // numbers ignored. Sam's iPhone SE: "…thermalmonitord (2 induced crashes)" ×169 and
        // "…thermalmonitord (2 induced crashes) in 180 seconds" ×54, 181 s ×11… are one panic.
        var stems: [String: (count: Int, lines: [String: Int])] = [:]
        var sensors: [String: Int] = [:]
        var services: [String: Int] = [:]
        for log in logs {
            if let panic = log.panicString, let full = panicLine(panic) {
                let line = full.range(of: " (").map { String(full[..<$0.lowerBound]) } ?? full
                let stem = line.replacingOccurrences(of: #"\b\d+\b"#, with: "#", options: .regularExpression)
                var group = stems[stem] ?? (0, [:])
                group.count += 1
                group.lines[line, default: 0] += 1
                stems[stem] = group
            }
            for sensor in Set(log.missingSensors) { sensors[sensor, default: 0] += 1 }
            // Only for panics and watchdogs: an OTA log stores its error code in the same field.
            if log.category == .kernelPanic || log.category == .watchdog, let service = log.faultingService {
                services[service, default: 0] += 1
            }
        }
        func top(_ counts: [String: Int], _ kind: Evidence.Kind, _ n: Int) -> [Evidence] {
            counts.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }
                .prefix(n).map { Evidence(kind: kind, text: $0.key, count: $0.value) }
        }
        // The group's most frequent concrete line is shown, with the whole group's count.
        let panic = stems.values.max { $0.count < $1.count }.flatMap { group in
            group.lines.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }
                .map { Evidence(kind: .panicLine, text: $0.key, count: group.count) }
        }
        return (panic.map { [$0] } ?? []) + top(sensors, .missingSensor, 3) + top(services, .silentService, 2)
    }

    /// "panic(cpu 1 caller 0xfffffff0…): userspace watchdog timeout: no successful checkins from
    /// thermalmonitord in 180 seconds" → "userspace watchdog timeout: no successful checkins
    /// from thermalmonitord in 180 seconds". First line of the panic's own reason, without the
    /// cpu/address prefix that differs on every panic.
    static func panicLine(_ panic: String) -> String? {
        let reason = PanicText.reason(of: panic)
        guard let firstLine = reason.split(separator: "\n", omittingEmptySubsequences: true).first else { return nil }
        var line = firstLine.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("panic("), let r = line.range(of: "): ") { line = String(line[r.upperBound...]) }
        line = line.trimmingCharacters(in: .whitespaces)
        // A line without a letter ("{", "}") is the start of a JSON body, not a reason.
        guard line.contains(where: \.isLetter) else { return nil }
        return line.count > 160 ? String(line.prefix(159)) + "…" : line
    }
}
