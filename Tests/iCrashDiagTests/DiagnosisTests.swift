import Foundation
import Testing
@testable import iCrashDiag

/// Walls around the Nov 2026 diagnosis regressions, found on a customer iPhone 16:
/// - every kernel panic diagnosed "Secure Boot failure" (header lines matched);
/// - 151 Siri analytics files shown as "Thermal event" and outvoting 81 panics;
/// - "No Hardware Issue" displayed next to 81 hardware events.
@Suite("Diagnosis")
struct DiagnosisTests {

    let engine = DiagnosisEngine(knowledgeBase: Fixtures.knowledgeBase)

    // MARK: - Classification

    @Test("bug types map to the right category", arguments: [
        (210, CrashCategory.kernelPanic), (409, .watchdog), (298, .jetsam), (308, .appCrash),
        (309, .appCrash), (284, .gpuEvent), (183, .otaUpdate), (145, .diskResource),
        (202, .diskResource), (115, .resetRecord), (313, .telemetry), (226, .telemetry),
        (225, .telemetry), (237, .telemetry), (233, .telemetry), (303, .telemetry),
        (211, .telemetry), (288, .telemetry), (999, .unknown),
    ])
    func bugTypeMapping(bugType: Int, expected: CrashCategory) {
        #expect(CrashCategory.from(bugType: bugType) == expected)
    }

    // MARK: - Dates and OTA logs (Sam's iPhone SE, 2026-11-23: 36 OTA logs of 1-2 April
    // dated "now" and diagnosed "possible hardware issue — NAND" because of a header key)

    @Test("a log without header timestamp takes the date of its file name, never 'now'")
    func dateFromFileName() throws {
        let logs = try Fixtures.parse(named: [
            (name: "OTAUpdate-2026-04-01-01-50-18.ips",
             contents: Fixtures.otaUpdate(restoreError: 39, message: "MobileSoftwareUpdateErrorDomain error 39 - Failed to load update brain trust cache")),
        ])
        let date = try #require(logs.first?.timestamp)
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        #expect([c.year, c.month, c.day, c.hour, c.minute, c.second] == [2026, 4, 1, 1, 50, 18])
    }

    @Test("file-name dates: dashed time, compact time, none", arguments: [
        ("OTAUpdate-2026-04-01-01-50-18.ips", "2026-04-01 01:50:18"),
        ("ExcUserFault_ICQFollowup-2026-04-07-030206.ips", "2026-04-07 03:02:06"),
        ("panic-full-2026-04-01-012345.0002.ips", "2026-04-01 01:23:45"),
        ("stacks+videocodecd.ips", nil),
    ] as [(String, String?)])
    func fileNameDates(name: String, expected: String?) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        #expect(CrashParserEngine.dateFromFileName(name).map(f.string(from:)) == expected)
    }

    @Test("an OTA failure with an undocumented code is not a hardware diagnosis")
    func otaUndocumentedCodeIsSoftware() throws {
        let logs = try Fixtures.parse(named: [
            (name: "OTAUpdate-2026-04-01-01-50-18.ips",
             contents: Fixtures.otaUpdate(restoreError: 39, message: "MobileSoftwareUpdateErrorDomain error 39 - Failed to load update brain trust cache")),
        ])
        let log = try #require(logs.first)
        let d = try #require(engine.diagnose(crash: log))
        #expect(d.patternID == "ota_failure_undocumented_code")
        #expect(d.severity == .software)
    }

    @Test("a documented hardware restore code still points at hardware")
    func otaError4013IsHardware() throws {
        let logs = try Fixtures.parse(named: [
            (name: "OTAUpdate-2026-04-02-10-00-00.ips", contents: Fixtures.otaUpdate(restoreError: 4013, message: "restore failed")),
        ])
        let log = try #require(logs.first)
        let d = try #require(engine.diagnose(crash: log))
        #expect(d.pointsAtHardware)
    }

    @Test("a keyword ending with a digit never matches a longer number")
    func numericKeywordEdges() {
        #expect(KnowledgeBase.text("restore_error Error 9 ", contains: "Error 9"))
        #expect(!KnowledgeBase.text("restore_error Error 90 ", contains: "Error 9"))
        #expect(!KnowledgeBase.text("code 14014", contains: "error 4014"))
        #expect(KnowledgeBase.text("x error 4014.", contains: "error 4014"))
        #expect(!KnowledgeBase.text("error 140", contains: "error 14"))
        #expect(!KnowledgeBase.text("v24014", contains: "4014 mode"))
    }

    @Test("SiriSearchFeedback (313) is telemetry, never a thermal event")
    func siriIsTelemetry() throws {
        let logs = try Fixtures.parse([Fixtures.telemetry(bugType: 313)])
        #expect(logs.first?.category == .telemetry)
        #expect(engine.diagnose(crash: try #require(logs.first)) == nil)
    }

    @Test("category decoding tolerates renamed and unknown values")
    func tolerantCategoryDecoding() throws {
        let decode = { (raw: String) in try JSONDecoder().decode(CrashCategory.self, from: Data("\"\(raw)\"".utf8)) }
        #expect(try decode("Kernel Panic") == .kernelPanic)
        #expect(try decode("Disk Resource") == .diskResource)
        #expect(try decode("Something From The Future") == .unknown)
    }

    // MARK: - Panic text

    @Test("panic reason stops at the fixed header")
    func panicReasonExcludesHeader() {
        let full = Fixtures.smcBatteryReason + Fixtures.panicHeader
        let searchable = PanicText.searchable(full)
        #expect(searchable.contains("SMC BSC failure, TB0T"))
        #expect(!searchable.lowercased().contains("secure boot"))
        #expect(!searchable.contains("iBoot"))
        #expect(!searchable.contains("IOSecureBootFamily"), "loaded kexts must not be searched")
        #expect(searchable.contains("com.apple.driver.AppleSMC"), "backtrace kexts stay searchable")
    }

    // MARK: - Matching

    @Test("SMC BSC TB0T panic → battery data path, not Secure Boot")
    func smcBatteryPanic() throws {
        let crash = try #require(try Fixtures.parse([Fixtures.kernelPanic(reason: Fixtures.smcBatteryReason)]).first)
        let d = try #require(engine.diagnose(crash: crash))
        // Decoded since 2026-12-01: SMC word 169 on an iPhone 16 → the battery line of the table.
        #expect(d.patternID == "ref:battery")
        #expect(d.severity == .hardware)
    }

    @Test("missing TG0B in a thermalmonitord watchdog → battery temperature sensor")
    func missingTG0B() throws {
        let crash = try #require(try Fixtures.parse([Fixtures.kernelPanic(reason: Fixtures.thermalmonitordTG0BReason)]).first)
        #expect(crash.missingSensors.contains("TG0B"))
        let d = try #require(engine.diagnose(crash: crash))
        #expect(d.patternID == "battery_temp_missing")
    }

    @Test("a stackshot watchdog reads its reason, model and build, never the stackshot")
    func stackshotWatchdog() throws {
        let crash = try #require(try Fixtures.parse([Fixtures.stackshotWatchdog()]).first)
        #expect(crash.category == .watchdog)
        #expect(crash.deviceModel == "iPhone12,8")
        #expect(crash.buildVersion == "23D771330a")
        #expect(crash.missingSensors == ["mic1"])
        #expect(crash.faultingService == "thermalmonitord")
        // The panic text is the termination reason: the stackshot's process names stay out of it.
        #expect(crash.panicString?.contains("Secure Boot") == false)
        let line = try #require(crash.panicString.flatMap(AnalysisOverview.panicLine))
        #expect(line.hasPrefix("(1 monitored services unresponsive)"))
        // mic1 on an iPhone SE 2 → the charge port flex line of the reference table.
        #expect(engine.diagnose(crash: crash)?.patternID == "ref:charge_port_flex")
    }

    @Test("a JSON body never gives '{' as panic line")
    func jsonBodyHasNoPanicLine() {
        #expect(AnalysisOverview.panicLine("{\n  \"deployVersion\" : 210") == nil)
    }

    @Test("an unexplained panic is never blamed on Secure Boot")
    func unexplainedPanicIsNotSecureBoot() throws {
        let crash = try #require(try Fixtures.parse([Fixtures.kernelPanic(reason: Fixtures.unexplainedReason)]).first)
        let id = engine.diagnose(crash: crash)?.patternID
        #expect(id != "sep_secure_boot" && id != "sep_secure_boot_failure", "got \(id ?? "nil")")
    }

    @Test("short keywords match whole words only")
    func shortKeywordsAreWholeWords() {
        #expect(KnowledgeBase.text("baseband sim error", contains: "sim"))
        #expect(KnowledgeBase.text("sim", contains: "sim"))
        #expect(!KnowledgeBase.text("simulated workload", contains: "sim"))
        #expect(!KnowledgeBase.text("fasdf", contains: "asd"))
        #expect(KnowledgeBase.text("(asd) stalled", contains: "asd"))
        #expect(KnowledgeBase.text("simulated workload", contains: "simulated"))
        #expect(KnowledgeBase.text("Baseband SIM error", contains: "sim"), "both sides lowercased")
        #expect(KnowledgeBase.text("sim", contains: "sim") && !KnowledgeBase.text("si", contains: "sim"))
        #expect(!KnowledgeBase.text("simé", contains: "sim"), "an accented letter continues the word")
        #expect(KnowledgeBase.text("x sim sim2", contains: "sim"), "a later whole-word hit is found")
        #expect(KnowledgeBase.text("sim2 — sim", contains: "sim"))
        #expect(KnowledgeBase.text("PMU→reset", contains: "pmu"), "an arrow is a boundary")
        #expect(KnowledgeBase.text("état—SIM—erreur", contains: "sim"), "a dash is a boundary")
        #expect(!KnowledgeBase.text("ésim", contains: "sim"), "an accented letter before continues the word")
        #expect(KnowledgeBase.text("température élevée", contains: "élevée"))
    }

    @Test("a 21 KB panic description is matched in milliseconds")
    func matchingIsFast() {
        // Real SMC panics carry ~21 KB before "Debugger message:"; Foundation's `contains` took
        // ~2 s per panic on them (168 s for one iPhone). A regression shows up as seconds.
        let filler = String(repeating: "lr: 0xfffffff0270a1b2c fp: 0xffffffe8b3c5f0a0\n", count: 450)
        let text = filler + Fixtures.smcBatteryReason
        let kb = Fixtures.knowledgeBase
        let elapsed = ContinuousClock().measure {
            for _ in 0..<10 { _ = kb.bestMatch(in: text) }
        }
        // WHY 4 s and not 1 s: the regression this guards is ~2 s PER match (20 s for ten); a
        // debug build on a busy Mac took 1.3 s for ten healthy matches and failed a sound test.
        #expect(elapsed < .seconds(4), "10 matches took \(elapsed)")
        #expect(kb.bestMatch(in: text)?.id == "smc_bsc_failure_tb0t_battery")
    }

    // MARK: - Verdict

    @Test("verdict levels", arguments: [
        (0, 0, VerdictLevel.clear), (5, 0, .software), (50, 1, .isolatedHardware),
        (50, 3, .hardware), (3, 1, .hardware), (10, 2, .isolatedHardware),
    ])
    func verdictLevels(faults: Int, hardware: Int, expected: VerdictLevel) {
        #expect(DiagnosisEngine.verdictLevel(faults: faults, hardwareEvents: hardware) == expected)
    }

    @Test("81 hardware panics drowned in 151 analytics files → hardware verdict on the panics")
    func panicsBeatTelemetry() throws {
        var files = Array(repeating: Fixtures.kernelPanic(reason: Fixtures.smcBatteryReason), count: 81)
        files += Array(repeating: Fixtures.telemetry(bugType: 313), count: 151)
        files += Array(repeating: Fixtures.telemetry(bugType: 226), count: 105)
        let report = engine.analyzeAll(crashes: try Fixtures.parse(files))

        #expect(report.overallVerdict.level == .hardware)
        #expect(report.totalCrashes == 81)
        #expect(report.telemetryCount == 256)
        #expect(report.hardwareEvents == 81)
        #expect(report.dominantDiagnosis?.patternID == "ref:battery")
        #expect(report.categoryBreakdown[CrashCategory.telemetry.rawValue] == nil)
        #expect(report.deviceModels.keys.allSatisfy { $0 != "Unknown" })
    }

    @Test("rare critical crashes never outrank a recurring hardware fault")
    func recurringHardwareIsDominant() throws {
        var files = Array(repeating: Fixtures.kernelPanic(reason: Fixtures.smcBatteryReason), count: 81)
        files += Array(repeating: Fixtures.appCrash(process: "SpringBoard"), count: 2)
        let report = engine.analyzeAll(crashes: try Fixtures.parse(files))
        #expect(report.dominantDiagnosis?.patternID == "ref:battery")
        #expect(report.topPatterns.first?.patternID == "ref:battery")
        #expect(report.overallVerdict.summary.hasPrefix("81/83"))
    }

    @Test("simulated reports (ExcUserFault, is_simulated) are listed but never judged")
    func simulatedReportsAreNotFaults() throws {
        let logs = try Fixtures.parse([Fixtures.appCrash(process: "SpringBoard", simulated: true),
                                       Fixtures.appCrash(process: "SpringBoard")])
        #expect(logs.map(\.isSimulated) == [true, false])
        let report = engine.analyzeAll(crashes: logs)
        #expect(report.totalCrashes == 1)
        #expect(report.otherLogsCount == 1)
    }

    @Test("the paired watch's logs are listed but never judged as the iPhone's faults")
    func pairedWatchLogsAreNotFaults() throws {
        // Sam's iPhone 16 extraction (2026-11-23) carried 6 WhatsAppWatchApp crashes of his watch.
        let logs = try Fixtures.parse([Fixtures.appCrash(process: "WhatsAppWatchApp", os: "Watch OS 26.6 (23U67)"),
                                       Fixtures.appCrash(process: "WhatsAppWatchApp", os: "Watch OS 26.6 (23U67)"),
                                       Fixtures.appCrash(process: "SpringBoard")])
        #expect(logs.map(\.isFromPairedWatch) == [true, true, false])
        let report = engine.analyzeAll(crashes: logs)
        #expect(report.totalCrashes == 1)
        #expect(report.otherLogsCount == 2)
    }

    @Test("a critical pattern counts as hardware only when its origin is hardware, and an undetermined one names no part")
    func criticalIsAGravityNotAnOrigin() throws {
        // Task #3: zone map exhaustion (software) and a CPU watchdog (undetermined) are both
        // "critical" in the knowledge base; neither may send the technician to change a part.
        let logs = try Fixtures.parse([
            Fixtures.kernelPanic(reason: "panic(cpu 0 caller 0xfffffff0): zone map exhausted while allocating"),
            Fixtures.kernelPanic(reason: "panic(cpu 1 caller 0xfffffff0): CPU watchdog timeout: stuck CPU 1"),
            Fixtures.kernelPanic(reason: "panic(cpu 1 caller 0xfffffff0): CPU watchdog timeout: stuck CPU 1"),
        ])
        let diagnoses = logs.map { engine.diagnose(crash: $0) }
        #expect(diagnoses.map { $0?.patternID } == ["jetsam_zone_map_exhaustion", "kernel_cpu_watchdog_timeout", "kernel_cpu_watchdog_timeout"])
        #expect(diagnoses.map { $0?.severity } == [.critical, .critical, .critical])
        #expect(diagnoses.map { $0?.origin } == [.software, .undetermined, .undetermined])
        let report = engine.analyzeAll(crashes: logs)
        #expect(report.hardwareEvents == 0)
        #expect(report.overallVerdict.level == .software)
        #expect(report.overallVerdict.summary == "2/3 crashes: \(try #require(diagnoses[1]?.title))")
    }

    @Test("a pattern without a declared origin keeps the old reading: critical and hardware point at a part")
    func undeclaredOriginKeepsTheOldReading() {
        #expect(FaultOrigin.resolve(declared: nil, severity: .critical) == .hardware)
        #expect(FaultOrigin.resolve(declared: nil, severity: .hardware) == .hardware)
        #expect(FaultOrigin.resolve(declared: nil, severity: .software) == .software)
        #expect(FaultOrigin.resolve(declared: "bogus", severity: .informational) == .software)
        #expect(FaultOrigin.resolve(declared: "undetermined", severity: .critical) == .undetermined)
    }

    @Test("only analytics files → clear, never a hardware claim")
    func onlyTelemetryIsClear() throws {
        let report = engine.analyzeAll(crashes: try Fixtures.parse(Array(repeating: Fixtures.telemetry(bugType: 313), count: 20)))
        #expect(report.overallVerdict.level == .clear)
        #expect(report.totalCrashes == 0)
        #expect(report.dominantDiagnosis == nil)
    }
}
