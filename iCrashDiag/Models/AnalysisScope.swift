import Foundation

/// What the analysis window shows. One choice, made in the sidebar or by clicking a cause.
///
/// WHY one value: the former window filtered through four independent systems (sidebar
/// categories, sidebar severity, quick-filter chips, a "Reboots Only" toggle) plus a sort menu;
/// nothing said which one was active, and their counts disagreed (Sam's iPhone SE, 2026-11-23:
/// 369, 351, 341, 322, 313, 278 and 276 on the same screen). Every scope below maps to one of
/// the counts of `AnalysisOverview`, so the sidebar numbers add up.
enum AnalysisScope: Hashable, Sendable {
    /// The overview: verdict, causes, timeline, evidence, what to do.
    case synthesis
    /// Every log except Apple telemetry (faults + other logs).
    case allLogs
    /// The faults explained by one knowledge-base pattern (same set as `Cause.count`).
    case cause(String)
    /// Faults no pattern explains.
    case unexplained
    /// Logs listed but never judged: reset records, resource excess, simulated reports, unknown types.
    case otherLogs
    /// Apple analytics, set aside from everything else.
    case telemetry

    func contains(_ log: CrashLog) -> Bool {
        switch self {
        case .synthesis: false
        case .allLogs: !log.category.isTelemetry
        case .cause(let id): log.countsAsFault && log.diagnosis?.patternID == id
        case .unexplained: log.countsAsFault && log.diagnosis == nil
        case .otherLogs: !log.category.isTelemetry && !log.countsAsFault
        case .telemetry: log.category.isTelemetry
        }
    }

    /// The logs of this scope that match `search`, newest first unless `newestFirst` is false.
    func logs(in all: [CrashLog], search: String = "", newestFirst: Bool = true) -> [CrashLog] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let matching = all.filter { contains($0) && (query.isEmpty || Self.matches($0, query)) }
        return matching.sorted { newestFirst ? $0.timestamp > $1.timestamp : $0.timestamp < $1.timestamp }
    }

    /// Searches what a row and its detail show: cause, kind of log, file, process, service, sensors.
    static func matches(_ log: CrashLog, _ lowercasedQuery: String) -> Bool {
        let fields: [String?] = [
            log.fileName, log.category.rawValue, log.category.label, log.diagnosis?.title,
            log.diagnosis?.component, log.processName, log.faultingService, log.exceptionType,
            log.missingSensors.joined(separator: " "), log.restoreError.map { "error \($0)" },
        ]
        return fields.contains { $0?.lowercased().contains(lowercasedQuery) == true }
    }
}

extension Diagnosis {
    /// The title without its explanation, as the sidebar and the list show it.
    var shortTitle: String { AnalysisOverview.Cause.shorten(title) }

    /// Repair steps without the "1. " the knowledge base writes in front of each: the interface
    /// numbers them itself.
    var numberedSteps: [String] { repairSteps.map(Self.dropLeadingNumber) }

    static func dropLeadingNumber(_ step: String) -> String {
        guard let r = step.range(of: #"^\s*\d+[.)]\s+"#, options: .regularExpression) else { return step }
        return String(step[r.upperBound...])
    }
}

/// Logs of one calendar day, for the list's sections.
struct LogDay: Identifiable, Sendable {
    let day: Date
    let logs: [CrashLog]
    var id: Date { day }

    /// Keeps the order of `logs` (already sorted), one group per calendar day.
    static func group(_ logs: [CrashLog], calendar: Calendar = .current) -> [LogDay] {
        var days: [LogDay] = []
        for log in logs {
            let day = calendar.startOfDay(for: log.timestamp)
            if let last = days.last, last.day == day {
                days[days.count - 1] = LogDay(day: day, logs: last.logs + [log])
            } else {
                days.append(LogDay(day: day, logs: [log]))
            }
        }
        return days
    }
}

/// Logs that say the same thing, as one row of the list: "250 × SMC S.sensor array [1] =
/// 0x200000, 29 Nov → 1 Dec". WHY: a customer's iPhone writes the same panic hundreds of
/// times; a list of 250 identical rows by date hid the one log that differed (Sam, 2026-12-02:
/// « regrouper les erreurs et afficher uniquement les causes »). Each log stays one click away.
struct LogGroup: Identifiable, Sendable {
    /// What the logs share: the cause and its decoded line, or the kind of log and its summary.
    let id: String
    /// Most recent first.
    let logs: [CrashLog]

    var count: Int { logs.count }
    var latest: CrashLog? { logs.first }
    var first: Date? { logs.last?.timestamp }
    var last: Date? { logs.first?.timestamp }
    var restarts: Int { logs.count(where: \.isRebootEvent) }

    /// Groups `logs` by what they say. Order: the most frequent first, then the most recent;
    /// a group's logs keep the newest first.
    static func group(_ logs: [CrashLog]) -> [LogGroup] {
        var order: [String] = []
        var buckets: [String: [CrashLog]] = [:]
        for log in logs.sorted(by: { $0.timestamp > $1.timestamp }) {
            let key = key(for: log)
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(log)
        }
        return order.compactMap { key in buckets[key].map { LogGroup(id: key, logs: $0) } }
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                return (a.last ?? .distantPast) > (b.last ?? .distantPast)
            }
    }

    /// A decoded log groups by its pattern AND its decoded line: two SMC words on the same
    /// part are two rows. A keyword reading groups by its pattern and kind of log; an
    /// unexplained log by its kind and its summary (process, silent service, sensor…).
    static func key(for log: CrashLog) -> String {
        if let diagnosis = log.diagnosis {
            let evidence = diagnosis.evidence?.joined(separator: "|") ?? ""
            return "p:\(diagnosis.patternID)|\(log.category.rawValue)|\(evidence)"
        }
        return "c:\(log.category.rawValue)|\(LogSummary.detail(for: log))"
    }
}

/// The short text of a list row: what the log says, without opening it.
enum LogSummary {

    /// Second line of a row. "thermalmonitord not responding, mic1 missing", "Error 39",
    /// "SpringBoard — EXC_CRASH"… Empty when the log carries nothing more than its kind.
    static func detail(for log: CrashLog) -> String {
        var parts: [String] = []
        switch log.category {
        case .kernelPanic, .watchdog, .thermal:
            if let service = log.faultingService {
                parts.append(String(format: localized("%@ not responding"), service))
            }
            if !log.missingSensors.isEmpty {
                let key = log.missingSensors.count == 1 ? "sensor %@ missing" : "sensors %@ missing"
                parts.append(String(format: localized(key), log.missingSensors.joined(separator: ", ")))
            }
            if parts.isEmpty, let panic = log.panicString, let line = AnalysisOverview.panicLine(panic) {
                parts.append(line)
            }
        case .otaUpdate:
            if let error = log.restoreError { parts.append(String(format: localized("Update error %d"), error)) }
        case .jetsam:
            if let largest = log.largestProcess { parts.append(String(format: localized("largest process: %@"), largest)) }
        case .appCrash, .gpuEvent, .diskResource, .resetRecord, .telemetry, .unknown:
            if let process = log.processName { parts.append(process) }
            if let exception = log.exceptionType { parts.append(exception) }
            if log.category == .gpuEvent, let reason = log.gpuRestartReason { parts.append(reason) }
        }
        return parts.joined(separator: ", ")
    }

    /// "What the log says", for the detail pane: the raw values that explain it, one per line.
    static func facts(for log: CrashLog) -> [String] {
        var lines: [String] = []
        let panicLine = log.panicString.flatMap(AnalysisOverview.panicLine)
        if let panicLine { lines.append(panicLine) }
        for sensor in log.missingSensors {
            lines.append(String(format: localized("Missing sensor: %@"), sensor))
        }
        switch log.category {
        case .kernelPanic, .watchdog, .thermal:
            // The panic line usually names the silent service already.
            if let service = log.faultingService, panicLine?.contains(service) != true {
                lines.append(String(format: localized("Service not responding: %@"), service))
            }
        case .otaUpdate:
            if let error = log.restoreError { lines.append(String(format: localized("Update error %d"), error)) }
            if let stage = log.faultingService, !stage.hasPrefix("Error ") {
                lines.append(String(format: localized("Update step: %@"), stage))
            }
        case .jetsam:
            if let process = log.processName { lines.append(String(format: localized("Process stopped: %@"), process)) }
            if let reason = log.faultingService { lines.append(String(format: localized("Reason: %@"), reason)) }
            if let largest = log.largestProcess { lines.append(String(format: localized("Largest process: %@"), largest)) }
        case .appCrash, .gpuEvent, .diskResource, .resetRecord, .telemetry, .unknown:
            if let process = log.processName { lines.append(String(format: localized("Process: %@"), process)) }
            if let exception = log.exceptionType { lines.append(String(format: localized("Exception: %@"), exception)) }
            if let termination = log.terminationReason { lines.append(String(format: localized("Termination: %@"), termination)) }
            if let reason = log.gpuRestartReason { lines.append(String(format: localized("GPU restart: %@"), reason)) }
        }
        return lines
    }

    /// "panic-full-2026-04-10-104506.0002.ips · iPhone SE (2nd gen) · iOS 26.3.1 (23D8133)"
    static func source(of log: CrashLog) -> String {
        let device = log.deviceName ?? (log.deviceModel == "Unknown" ? nil : log.deviceModel)
        let ios = AnalysisOverview.mainIOSVersion([log.osVersion: 1]).map { version in
            log.buildVersion.map { "iOS \(version) (\($0))" } ?? "iOS \(version)"
        }
        return [log.fileName, device, ios].compactMap { $0 }.joined(separator: " · ")
    }

    private static func localized(_ key: String) -> String {
        NSLocalizedString(key, bundle: .main, comment: "")
    }
}
