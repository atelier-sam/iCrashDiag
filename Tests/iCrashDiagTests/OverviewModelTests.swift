import Foundation
import Testing
@testable import iCrashDiag

/// What the analysis screen computes from the logs: timeline buckets and the evidence lines.
/// Numbers taken from Sam's iPhone SE extraction (2026-11-23): 1-10 April, mic1 dominant.
@Suite("OverviewModel")
struct OverviewModelTests {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris") ?? .current
        return c
    }

    private func date(_ s: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s) ?? .distantPast
    }

    @Test("a 10-day folder is drawn per day, gaps included, main cause split from the rest")
    func dailyBuckets() {
        let t = FaultTimeline.make(faults: [
            (date: date("2026-04-01 01:50"), patternID: "mic1_missing"),
            (date: date("2026-04-01 13:33"), patternID: "ota_failure_undocumented_code"),
            (date: date("2026-04-04 10:00"), patternID: nil),
            (date: date("2026-04-10 11:43"), patternID: "mic1_missing"),
        ], mainPatternID: "mic1_missing", calendar: calendar)

        #expect(t.unit == .day)
        #expect(t.buckets.count == 10)
        #expect(t.buckets.first?.main == 1 && t.buckets.first?.other == 1)
        #expect(t.buckets[1].total == 0)            // 2 April: empty, but drawn
        #expect(t.buckets[3].other == 1)            // unexplained fault counts as "other"
        #expect(t.buckets.last?.main == 1)
        #expect(t.peak == 2)
    }

    @Test("eight months are drawn per week, three years per month")
    func coarserUnits() {
        let eightMonths = FaultTimeline.make(faults: [
            (date: date("2026-04-01 00:00"), patternID: nil), (date: date("2026-11-23 00:00"), patternID: nil),
        ], mainPatternID: nil, calendar: calendar)
        #expect(eightMonths.unit == .week)
        #expect((30...40).contains(eightMonths.buckets.count))

        let threeYears = FaultTimeline.make(faults: [
            (date: date("2023-11-01 00:00"), patternID: nil), (date: date("2026-11-01 00:00"), patternID: nil),
        ], mainPatternID: nil, calendar: calendar)
        #expect(threeYears.unit == .month)
        #expect(threeYears.buckets.count == 37)
    }

    @Test("no fault, no bar; a corrupted date cannot build an endless timeline")
    func edges() {
        #expect(FaultTimeline.make(faults: [], mainPatternID: nil) == .empty)
        let corrupted = FaultTimeline.make(faults: [
            (date: Date(timeIntervalSince1970: 0), patternID: nil), (date: date("2026-04-01 00:00"), patternID: nil),
        ], mainPatternID: nil, calendar: calendar)
        #expect(corrupted.buckets.count <= 400)
    }

    /// An overview whose restarts are `restarts` and whose errors are `errors`.
    private func overview(restarts: [AnalysisOverview.Cause], errors: [AnalysisOverview.Cause] = [],
                          dominant: String?, unexplainedRestarts: Int = 0) -> AnalysisOverview {
        let reboots = restarts.reduce(unexplainedRestarts) { $0 + $1.count }
        return AnalysisOverview(filesRead: 0, faults: reboots + errors.reduce(0) { $0 + $1.count }, otherLogs: 0,
                                telemetry: 0, unexplainedFaults: unexplainedRestarts, reboots: reboots,
                                causes: restarts + errors, dominant: (restarts + errors).first { $0.patternID == dominant },
                                period: nil, primaryDevice: nil, iosVersion: nil, evidence: [], timeline: .empty,
                                restartCauses: restarts, errorCauses: errors, unexplainedRestarts: unexplainedRestarts)
    }

    private func cause(_ id: String, _ severity: Severity, _ count: Int) -> AnalysisOverview.Cause {
        .init(patternID: id, title: id, severity: severity, component: "", count: count, first: .distantPast, last: .distantPast,
              pointsAtHardware: FaultOrigin.legacy(severity) == .hardware)
    }

    @Test("Sam's iPhone SE: only mic1 is in sight among the restarts, the errors are counted apart")
    func oneFaultOnScreen() {
        let o = overview(restarts: [cause("mic1_missing", .hardware, 276), cause("gpu_hang", .hardware, 1)],
                         errors: [cause("ota_failure", .software, 36), cause("jetsam", .informational, 8)],
                         dominant: "mic1_missing", unexplainedRestarts: 2)
        #expect(o.shownRestartCauses.map(\.patternID) == ["mic1_missing"])
        #expect(o.foldedRestartCauses.map(\.patternID) == ["gpu_hang"])
        #expect(o.foldedRestarts == 1 + 2)
        #expect(o.reboots == 279)
        #expect(o.errors == 44)
    }

    @Test("a second RECURRING hardware cause of restarts is a second fault and stays in sight")
    func secondHardwareFault() {
        let o = overview(restarts: [cause("mic1_missing", .hardware, 40), cause("battery_smc", .critical, 3),
                                    cause("gpu_hang", .hardware, 2)], dominant: "mic1_missing")
        #expect(o.shownRestartCauses.map(\.patternID) == ["mic1_missing", "battery_smc"])
        #expect(o.foldedRestartCauses.map(\.patternID) == ["gpu_hang"])
    }

    @Test("no dominant cause: the first restart causes are shown, nothing is lost")
    func noDominant() {
        let o = overview(restarts: [cause("panic_a", .software, 4), cause("panic_b", .software, 1)], dominant: nil)
        #expect(o.shownRestartCauses.map(\.patternID) == ["panic_a", "panic_b"])
        #expect(o.foldedRestarts == 0)
    }

    @Test("the customer iPhone 15: 250 restarts are the faults, the app crash is an error, the period follows the restarts")
    func restartsApartFromErrors() throws {
        let logs = try Fixtures.parse([
            Fixtures.kernelPanic(reason: Fixtures.smcCoilIPhone15Reason, product: "iPhone15,4", date: "2026-11-30 15:19:52.00 +0100"),
            Fixtures.kernelPanic(reason: Fixtures.smcCoilIPhone15Reason, product: "iPhone15,4", date: "2026-12-01 12:20:00.00 +0100"),
            Fixtures.appCrash(process: "MobileSafari", date: "2026-11-20 00:00:15.00 +0100"),
        ])
        let engine = DiagnosisEngine(knowledgeBase: Fixtures.knowledgeBase)
        let diagnosed = logs.map { var l = $0; l.diagnosis = engine.diagnose(crash: l); return l }
        let o = AnalysisOverview.make(logs: diagnosed, report: engine.analyzeAll(crashes: diagnosed), calendar: calendar)
        #expect(o.reboots == 2)
        #expect(o.errors == 1)
        #expect(o.restartCauses.map(\.patternID) == ["ref:wireless_coil"])
        #expect(o.restartCauses.first?.count == 2)
        #expect(!o.errorCauses.contains { $0.patternID == "ref:wireless_coil" })
        // The app crash of 20 November does not stretch the period: it starts at the first restart.
        #expect(o.period.map { calendar.component(.day, from: $0.start) } == 30)
    }

    @Test("the list groups logs that say the same thing: one row per decoded code, per crashing app")
    func logsGroupedByWhatTheySay() throws {
        let otherWord = Fixtures.smcCoilIPhone15Reason.replacingOccurrences(of: "0x200000", with: "0x100000")
        let logs = try Fixtures.parse([
            Fixtures.kernelPanic(reason: Fixtures.smcCoilIPhone15Reason, product: "iPhone15,4", date: "2026-11-29 10:00:00.00 +0100"),
            Fixtures.kernelPanic(reason: Fixtures.smcCoilIPhone15Reason, product: "iPhone15,4", date: "2026-12-01 14:08:00.00 +0100"),
            Fixtures.kernelPanic(reason: Fixtures.smcCoilIPhone15Reason, product: "iPhone15,4", date: "2026-11-30 12:00:00.00 +0100"),
            Fixtures.kernelPanic(reason: otherWord, product: "iPhone15,4", date: "2026-11-30 13:00:00.00 +0100"),
            Fixtures.appCrash(process: "MobileSafari", date: "2026-11-20 00:00:15.00 +0100"),
            Fixtures.appCrash(process: "MobileSafari", date: "2026-11-21 00:00:15.00 +0100"),
            Fixtures.appCrash(process: "SpringBoard", date: "2026-11-22 00:00:15.00 +0100"),
        ])
        let engine = DiagnosisEngine(knowledgeBase: Fixtures.knowledgeBase)
        let diagnosed = logs.map { var l = $0; l.diagnosis = engine.diagnose(crash: l); return l }
        let groups = LogGroup.group(diagnosed)

        #expect(groups.map(\.count) == [3, 2, 1, 1])
        #expect(groups.reduce(0) { $0 + $1.count } == diagnosed.count)     // nothing lost
        let coil = try #require(groups.first)
        #expect(coil.latest?.diagnosis?.patternID == "ref:wireless_coil")
        #expect(coil.restarts == 3)
        // Newest first inside a group; the period runs from the first to the last.
        #expect(coil.latest.map { calendar.component(.day, from: $0.timestamp) } == 1)
        #expect(coil.first.map { calendar.component(.day, from: $0) } == 29)
        // The other SMC word is its own row, never folded into the coil's.
        #expect(groups.filter { $0.logs.allSatisfy { $0.category == .kernelPanic } }.count == 2)
        #expect(groups[1].logs.allSatisfy { $0.processName == "MobileSafari" })
    }

    @Test("short cause titles, iOS version, panic line evidence")
    func overviewHelpers() throws {
        #expect(AnalysisOverview.Cause.shorten("GPU hang — graphics processor lockup") == "GPU hang")
        #expect(AnalysisOverview.Cause.shorten("SMC BSC failure on battery keys (TB0T / TB0V): battery data path not answering")
                == "SMC BSC failure on battery keys (TB0T / TB0V)")
        #expect(AnalysisOverview.Cause.shorten("Bottom microphone thermal sensor failure (mic1)")
                == "Bottom microphone thermal sensor failure (mic1)")

        #expect(AnalysisOverview.mainIOSVersion([
            "iPhone OS 26.3.1 (23D8133)": 261, "23D8133": 36, "26.3.1": 10, "Watch OS 26.6": 400,
        ]) == "26.3.1")

        let logs = try Fixtures.parse([
            Fixtures.kernelPanic(reason: Fixtures.thermalmonitordTG0BReason),
            Fixtures.kernelPanic(reason: Fixtures.thermalmonitordTG0BReason.replacingOccurrences(of: "in 180 seconds", with: "in 181 seconds")),
        ])
        let evidence = AnalysisOverview.evidence(in: logs)
        let line = try #require(evidence.first { $0.kind == .panicLine })
        #expect(line.count == 2)
        #expect(line.text.hasPrefix("userspace watchdog timeout: no successful checkins from thermalmonitord"))
        #expect(evidence.contains { $0.kind == .missingSensor && $0.text == "TG0B" && $0.count == 2 })
    }

    @Test("missing sensors stop at the end of the JSON string of a watchdog report")
    func sensorsInsideJSON() {
        #expect(CrashParserEngine.extractMissingSensors(
            from: #"...checkins from thermalmonitord","Missing sensor(s): mic1","120 seconds since last successful checkin"#
        ) == ["mic1"])
        #expect(CrashParserEngine.extractMissingSensors(from: "Missing sensor(s): TG0B, mic1\nnext") == ["TG0B", "mic1"])
        #expect(CrashParserEngine.extractMissingSensors(from: "no sensor line") == [])
    }
}
