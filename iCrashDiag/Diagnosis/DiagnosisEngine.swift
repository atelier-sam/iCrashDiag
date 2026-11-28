import Foundation

final class DiagnosisEngine: Sendable {
    let knowledgeBase: KnowledgeBase

    /// Hardware/critical faults from which a fault is called recurring regardless of their share.
    static let recurringHardwareMinimum = 3
    /// Share of hardware/critical faults among all faults that makes a hardware verdict on its own.
    static let hardwareShareThreshold = 0.3

    init(knowledgeBase: KnowledgeBase) {
        self.knowledgeBase = knowledgeBase
    }

    func diagnose(crash: CrashLog) -> Diagnosis? {
        // Analytics files describe usage, not a fault: never give them a diagnosis.
        guard !crash.category.isTelemetry else { return nil }

        var searchText = ""

        // Common fields. A panic is matched on its own description only, never on the fixed
        // header shared by every panic (see PanicText).
        if let ps = crash.panicString { searchText += PanicText.searchable(ps) + " " }
        let sensorText = Self.missingSensorText(crash.missingSensors)
        searchText += sensorText
        if let fs = crash.faultingService { searchText += fs + " " }
        if let gpr = crash.gpuRestartReason { searchText += gpr + " " }

        // Category-specific enrichment
        switch crash.category {
        case .appCrash:
            if let exc = crash.exceptionType { searchText += exc + " " }
            if let term = crash.terminationReason { searchText += term + " " }
            if let proc = crash.processName { searchText += proc + " " }
        case .jetsam:
            searchText += "JetsamEvent "
            if let reason = crash.faultingService { searchText += reason + " jettisoned " }
        case .gpuEvent:
            searchText += "GPUEvent gpu hang "
            if let proc = crash.processName { searchText += proc + " " }
        case .thermal:
            searchText += "ThermalEvent thermalState "
            if let level = crash.faultingService { searchText += level + " " }
        case .otaUpdate:
            searchText += "OTAEvent "
            if let err = crash.restoreError { searchText += "restore_error Error \(err) " }
            if let stage = crash.faultingService { searchText += stage + " " }
        case .watchdog:
            searchText += "watchdog timeout "
            if let proc = crash.faultingService { searchText += "no successful checkins from \(proc) " }
        case .kernelPanic, .diskResource, .resetRecord, .telemetry, .unknown:
            break
        }

        // A panic that names missing sensors is explained by those sensors: the watchdog timeout
        // of thermalmonitord that follows is the consequence, not the cause (iFixit kernel-panic
        // table; repair practice). Without this rule a generic "watchdog timeout" pattern won.
        let bySensor = sensorText.isEmpty ? nil : knowledgeBase.bestMatch(in: sensorText)
        guard !searchText.isEmpty, let best = bySensor ?? knowledgeBase.bestMatch(in: searchText) else { return nil }

        let severity = Severity(rawValue: best.severity) ?? .informational
        return Diagnosis(
            patternID: best.id,
            title: best.title,
            severity: severity,
            component: knowledgeBase.componentName(for: best.component),
            confidencePercent: best.confidence,
            probabilities: best.probabilities.map { Probability(cause: $0.cause, percent: $0.percent, description: $0.description) },
            repairSteps: best.repairSteps,
            testProcedure: best.testProcedure,
            affectedModels: best.modelsAffected,
            relatedPatterns: best.relatedPatterns,
            origin: FaultOrigin.resolve(declared: best.origin, severity: severity)
        )
    }

    /// The same logs with every diagnosis recomputed from this engine's knowledge base
    /// (after an OTA update, or on a session cached with an older one). Telemetry stays undiagnosed.
    func rediagnosed(_ logs: [CrashLog]) -> [CrashLog] {
        logs.map { log in
            var copy = log
            copy.diagnosis = diagnose(crash: log)
            return copy
        }
    }

    /// Builds the report shown in the overview.
    ///
    /// Three populations, never mixed (WHY: see `CrashCategory.countsInVerdict`):
    /// - telemetry: only counted (`telemetryCount`), nothing else;
    /// - faults (`CrashLog.countsAsFault`): the only input of the verdict and of `totalCrashes`;
    /// - other logs (resource excess, reset records, simulated reports, unknown types): listed,
    ///   never judged.
    func analyzeAll(crashes: [CrashLog]) -> AnalysisReport {
        // Skip re-diagnosis for crashes already diagnosed during streaming
        let diagnosed = crashes.map { crash in
            var c = crash
            if c.diagnosis == nil { c.diagnosis = diagnose(crash: c) }
            return c
        }

        let telemetryCount = diagnosed.count { $0.category.isTelemetry }
        let logs = diagnosed.filter { !$0.category.isTelemetry }
        let faults = logs.filter(\.countsAsFault)

        let dates = logs.map(\.timestamp).sorted()
        let dateRange: DateRange? = dates.count >= 2 ? DateRange(start: dates[0], end: dates[dates.count - 1]) : nil

        var deviceModels: [String: Int] = [:]
        for c in logs where c.deviceModel != "Unknown" || c.deviceName != nil {
            deviceModels[c.deviceName ?? c.deviceModel, default: 0] += 1
        }

        var osVersions: [String: Int] = [:]
        for c in logs { osVersions[c.osVersion, default: 0] += 1 }

        var categoryBreakdown: [String: Int] = [:]
        for c in logs { categoryBreakdown[c.category.rawValue, default: 0] += 1 }

        // Patterns are counted over faults only. WHY: 2 simulated SpringBoard reports (process
        // not killed) were listed as "critical" next to a hardware verdict and contradicted it.
        let faultPatterns = Self.patternFrequencies(of: faults)
        let topPatterns = faultPatterns

        var sensorFrequency: [String: Int] = [:]
        for c in logs {
            for s in c.missingSensors { sensorFrequency[s, default: 0] += 1 }
        }

        var serviceFrequency: [String: Int] = [:]
        for c in logs {
            if let s = c.faultingService { serviceFrequency[s, default: 0] += 1 }
        }

        var crashesPerDay: [String: Int] = [:]
        for c in faults { crashesPerDay[Self.dayFormatter.string(from: c.timestamp), default: 0] += 1 }

        // Dominant = first of faultPatterns: hardware faults before software, then frequency.
        // WHY not severity first: on a customer iPhone 16, 2 "critical" SpringBoard app crashes
        // outranked 81 hardware SMC panics and the verdict named the wrong part.
        let dominantFrequency = faultPatterns.first
        let dominant = dominantFrequency.flatMap { top in
            faults.first { $0.diagnosis?.patternID == top.patternID }?.diagnosis
        }

        let hardwareEvents = faults.count { $0.diagnosis?.pointsAtHardware ?? false }
        let level = Self.verdictLevel(faults: faults.count, hardwareEvents: hardwareEvents)
        let confidence = applyConfidenceModifiers(
            baseConfidence: dominant?.confidencePercent ?? 50,
            totalCrashes: faults.count,
            topPattern: dominantFrequency,
            totalPatterns: faultPatterns.count
        )

        let verdictSummary: String
        if let dom = dominant, let top = dominantFrequency {
            // A part is named only for a hardware origin (`FaultOrigin`).
            verdictSummary = dom.pointsAtHardware
                ? "\(top.count)/\(faults.count) crashes: \(dom.title) — \(dom.component)"
                : "\(top.count)/\(faults.count) crashes: \(dom.title)"
        } else if faults.isEmpty {
            verdictSummary = "No crash among \(logs.count) logs"
        } else {
            verdictSummary = "No known pattern across \(faults.count) crashes"
        }

        return AnalysisReport(
            totalCrashes: faults.count,
            otherLogsCount: logs.count - faults.count,
            telemetryCount: telemetryCount,
            hardwareEvents: hardwareEvents,
            dateRange: dateRange,
            deviceModels: deviceModels,
            osVersions: osVersions,
            categoryBreakdown: categoryBreakdown,
            topPatterns: topPatterns,
            sensorFrequency: sensorFrequency,
            serviceFrequency: serviceFrequency,
            crashesPerDay: crashesPerDay,
            dominantDiagnosis: dominant,
            overallVerdict: Verdict(level: level, confidence: confidence, summary: verdictSummary)
        )
    }

    /// One line per sensor in both spellings used by the knowledge base, so that a pattern
    /// written for the second sensor of a list matches as well as one for the first.
    static func missingSensorText(_ sensors: [String]) -> String {
        sensors.map { "Missing sensor: \($0)\nMissing sensor(s): \($0)\n" }.joined()
    }

    /// Verdict level from fault counts alone (pure, unit-tested).
    static func verdictLevel(faults: Int, hardwareEvents: Int) -> VerdictLevel {
        guard faults > 0 else { return .clear }
        guard hardwareEvents > 0 else { return .software }
        let share = Double(hardwareEvents) / Double(faults)
        if hardwareEvents >= recurringHardwareMinimum || share >= hardwareShareThreshold {
            return .hardware
        }
        return .isolatedHardware
    }

    /// Pattern frequencies in three bands — hardware faults (critical + hardware), software,
    /// informational — and by frequency inside a band, then severity, then id.
    /// WHY bands and not severity rank: "critical" vs "hardware" is a KB nuance; the technician
    /// needs the part that fails most often first.
    static func patternFrequencies(of logs: [CrashLog]) -> [PatternFrequency] {
        var counts: [String: (title: String, count: Int, severity: Severity, component: String, origin: FaultOrigin?)] = [:]
        for c in logs {
            guard let d = c.diagnosis else { continue }
            if var existing = counts[d.patternID] {
                existing.count += 1
                counts[d.patternID] = existing
            } else {
                counts[d.patternID] = (d.title, 1, d.severity, d.component, d.origin)
            }
        }
        return counts.map { key, val in
            PatternFrequency(patternID: key, title: val.title, count: val.count, severity: val.severity,
                             component: val.component, origin: val.origin)
        }
        .sorted { a, b in
            if band(a) != band(b) { return band(a) < band(b) }
            if a.count != b.count { return a.count > b.count }
            if a.severity.rank != b.severity.rank { return a.severity.rank < b.severity.rank }
            return a.patternID < b.patternID
        }
    }

    /// 0 = hardware origin, 1 = any other fault (a critical one of software or undetermined
    /// origin ranks first inside it, by `severity.rank`), 2 = informational.
    private static func band(_ p: PatternFrequency) -> Int {
        if p.pointsAtHardware { return 0 }
        return p.severity == .informational ? 2 : 1
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private func applyConfidenceModifiers(baseConfidence: Int, totalCrashes: Int, topPattern: PatternFrequency?, totalPatterns: Int) -> Int {
        var confidence = baseConfidence
        if let top = topPattern, top.count >= 10 { confidence += 5 }
        if let top = topPattern, top.count >= 50 { confidence = min(confidence, baseConfidence + 5) }
        if totalPatterns > 3 { confidence -= 10 }
        if totalCrashes == 1 { confidence -= 15 }
        return max(0, min(100, confidence))
    }
}
