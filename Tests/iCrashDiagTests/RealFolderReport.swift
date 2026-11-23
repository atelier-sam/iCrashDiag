import Foundation
import Testing
@testable import iCrashDiag

/// Opt-in bench: runs the real parse → diagnose → report pipeline on a folder of .ips files
/// and prints what the app would show. Enabled only when ICD_REPORT_FOLDER is set, because
/// real crash folders are customer data and never live in the repository.
///
///     ICD_REPORT_FOLDER=/path/to/extraction swift test --filter RealFolderReport
@Suite("RealFolderReport")
struct RealFolderReport {

    static var repoKnowledgeDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("iCrashDiag/Resources/knowledge", isDirectory: true)
    }

    @Test("print the report for ICD_REPORT_FOLDER",
          .enabled(if: ProcessInfo.processInfo.environment["ICD_REPORT_FOLDER"] != nil))
    func printReport() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ICD_REPORT_FOLDER"] ?? "/")
        let kb = KnowledgeBase(directory: Self.repoKnowledgeDir)
        let parser = CrashParserEngine(knowledgeBase: kb)
        let engine = DiagnosisEngine(knowledgeBase: kb)

        var files: [URL] = []
        if let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) {
            for case let u as URL in e where u.pathExtension.lowercased() == "ips" { files.append(u) }
        }
        let crashes = files.compactMap { try? parser.parseFile(url: $0) }
        let report = engine.analyzeAll(crashes: crashes)

        print("KB patterns: \(kb.patterns.count) (version \(kb.version))")
        print("files .ips: \(files.count) — parsed: \(crashes.count)")
        print("crashes: \(report.totalCrashes) · other logs: \(report.otherLogsCount) · telemetry set aside: \(report.telemetryCount) · hardware events: \(report.hardwareEvents)")
        print("categories: \(report.categoryBreakdown.sorted { $0.value > $1.value })")
        for p in report.topPatterns.prefix(8) {
            print("  pattern \(p.count)× [\(p.severity)] \(p.patternID) — \(p.title)")
        }
        // Counted log by log: `topPatterns` covers faults only, other logs are diagnosed too.
        let undiagnosed = crashes.count { !$0.category.isTelemetry && engine.diagnose(crash: $0) == nil }
        print("undiagnosed (non-telemetry): \(undiagnosed)")

        // Diagnoses given by a pattern written for another kind of log (measures whether
        // matching should be restricted by category).
        let patternCategory = Dictionary(uniqueKeysWithValues: kb.patterns.map { ($0.id, $0.category) })
        var cross: [String: Int] = [:]
        for c in crashes {
            guard let d = engine.diagnose(crash: c), let pc = patternCategory[d.patternID] else { continue }
            let own = String(describing: c.category)
            if pc != own { cross["\(own) ← \(pc):\(d.patternID)", default: 0] += 1 }
        }
        for (k, n) in cross.sorted(by: { $0.value > $1.value }).prefix(10) { print("  cross \(n)× \(k)") }
        print("VERDICT level=\(report.overallVerdict.level) confidence=\(report.overallVerdict.confidence) — \(report.overallVerdict.summary)")

        // What the overview shows: period, reboots, evidence, timeline (same model as the chart).
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        if let range = report.dateRange { print("period: \(f.string(from: range.start)) → \(f.string(from: range.end))") }
        print("reboots: \(crashes.filter { $0.countsAsFault && $0.isRebootEvent }.count)")
        print("devices: \(report.deviceModels) · os: \(report.osVersions)")
        print("sensors: \(report.sensorFrequency.sorted { $0.value > $1.value }.prefix(5)) · services: \(report.serviceFrequency.sorted { $0.value > $1.value }.prefix(5))")
        // The screen's own model, over logs diagnosed the way the app stores them.
        let diagnosed = crashes.map { c -> CrashLog in var d = c; d.diagnosis = engine.diagnose(crash: c); return d }
        let o = AnalysisOverview.make(logs: diagnosed, report: report)
        let r0 = DateFormatter(); r0.dateFormat = "d MMM HH:mm"; r0.locale = Locale(identifier: "fr_FR")
        print("OVERVIEW files=\(o.filesRead) faults=\(o.faults) other=\(o.otherLogs) telemetry=\(o.telemetry) unexplained=\(o.unexplainedFaults) days=\(o.periodDays()) device=\(o.primaryDevice ?? "-") ios=\(o.iosVersion ?? "-")")
        for c in o.causes {
            print("  cause \(c.count)× [\(c.severity)] \(c.shortTitle) | \(r0.string(from: c.first)) → \(r0.string(from: c.last)) | \(c.component)")
        }
        for e in o.evidence { print("  evidence \(e.kind) ×\(e.count): \(e.text)") }
        print("timeline \(o.timeline.unit): " + o.timeline.buckets.map { "\(f.string(from: $0.start)):\($0.main)/\($0.other)" }.joined(separator: " "))
        let r = DateFormatter(); r.dateFormat = "yyyy-MM-dd HH:mm"
        for c in crashes.filter({ !$0.category.isTelemetry }).sorted(by: { $0.timestamp > $1.timestamp }).prefix(14) {
            print("  recent \(r.string(from: c.timestamp)) [\(c.category.rawValue)] fault=\(c.countsAsFault) \(c.processName ?? "-") — \(engine.diagnose(crash: c)?.title ?? "(none)")")
        }
    }
}
