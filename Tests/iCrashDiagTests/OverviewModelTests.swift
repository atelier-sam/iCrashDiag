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

    private func overview(causes: [AnalysisOverview.Cause], dominant: String?, unexplained: Int = 0) -> AnalysisOverview {
        AnalysisOverview(filesRead: 0, faults: causes.reduce(unexplained) { $0 + $1.count }, otherLogs: 0, telemetry: 0,
                         unexplainedFaults: unexplained, reboots: 0, causes: causes,
                         dominant: causes.first { $0.patternID == dominant }, period: nil, primaryDevice: nil,
                         iosVersion: nil, evidence: [], timeline: .empty)
    }

    private func cause(_ id: String, _ severity: Severity, _ count: Int) -> AnalysisOverview.Cause {
        .init(patternID: id, title: id, severity: severity, component: "", count: count, first: .distantPast, last: .distantPast,
              pointsAtHardware: FaultOrigin.legacy(severity) == .hardware)
    }

    @Test("Sam's iPhone SE: only mic1 reaches the synthesis, the four others are folded")
    func oneFaultOnScreen() {
        let o = overview(causes: [
            cause("mic1_missing", .hardware, 276), cause("gpu_hang", .hardware, 1),
            cause("ota_failure", .software, 36), cause("objc_exception", .software, 1), cause("jetsam", .informational, 8),
        ], dominant: "mic1_missing", unexplained: 2)
        #expect(o.significantCauses.map(\.patternID) == ["mic1_missing"])
        #expect(o.minorCauses.count == 4)
        #expect(o.minorFaults == 1 + 36 + 1 + 8 + 2)
    }

    @Test("a second RECURRING hardware cause is a second fault and stays on screen")
    func secondHardwareFault() {
        let o = overview(causes: [
            cause("mic1_missing", .hardware, 40), cause("battery_smc", .critical, 3), cause("gpu_hang", .hardware, 2),
        ], dominant: "mic1_missing")
        #expect(o.significantCauses.map(\.patternID) == ["mic1_missing", "battery_smc"])
        #expect(o.minorCauses.map(\.patternID) == ["gpu_hang"])
    }

    @Test("no dominant cause: nothing is singled out, every cause stays in the browser")
    func noDominant() {
        let o = overview(causes: [cause("objc_exception", .software, 4)], dominant: nil, unexplained: 5)
        #expect(o.significantCauses.isEmpty)
        #expect(o.minorFaults == 9)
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
