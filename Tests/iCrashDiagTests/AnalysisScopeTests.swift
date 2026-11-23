import Foundation
import Testing
@testable import iCrashDiag

/// The sidebar's scopes: each log lands where its count says, the lists group by day,
/// rows summarise what the log says.
@Suite("AnalysisScope")
struct AnalysisScopeTests {

    private func diagnosed(_ contents: [String]) throws -> [CrashLog] {
        let kb = KnowledgeBase(directory: RealFolderReport.repoKnowledgeDir)
        let engine = DiagnosisEngine(knowledgeBase: kb)
        return try Fixtures.parse(contents).map { var c = $0; c.diagnosis = engine.diagnose(crash: c); return c }
    }

    @Test("every log is in exactly one of: a cause, unexplained, other logs, telemetry")
    func scopesPartitionTheFolder() throws {
        let logs = try diagnosed([
            Fixtures.kernelPanic(reason: Fixtures.thermalmonitordTG0BReason),
            Fixtures.kernelPanic(reason: Fixtures.thermalmonitordTG0BReason, date: "2026-11-21 10:00:00.00 +0100"),
            Fixtures.appCrash(process: "Waze", simulated: true),
            Fixtures.telemetry(bugType: 313),
            Fixtures.telemetry(bugType: 211),
        ])
        let causeIDs = Set(logs.compactMap { $0.countsAsFault ? $0.diagnosis?.patternID : nil })
        let scopes: [AnalysisScope] = causeIDs.map { .cause($0) } + [.unexplained, .otherLogs, .telemetry]
        for log in logs {
            #expect(scopes.count { $0.contains(log) } == 1, "\(log.fileName) is in \(scopes.filter { $0.contains(log) })")
        }
        #expect(AnalysisScope.telemetry.logs(in: logs).count == 2)
        #expect(AnalysisScope.otherLogs.logs(in: logs).count == 1)          // the simulated report
        #expect(AnalysisScope.allLogs.logs(in: logs).count == 3)            // everything but telemetry
        #expect(AnalysisScope.synthesis.logs(in: logs).isEmpty)
    }

    @Test("lists are newest first by default, grouped by calendar day in that order")
    func dayGroups() throws {
        let logs = try diagnosed([
            Fixtures.kernelPanic(reason: Fixtures.thermalmonitordTG0BReason, date: "2026-11-20 09:00:00.00 +0100"),
            Fixtures.kernelPanic(reason: Fixtures.thermalmonitordTG0BReason, date: "2026-11-22 08:00:00.00 +0100"),
            Fixtures.kernelPanic(reason: Fixtures.thermalmonitordTG0BReason, date: "2026-11-22 20:00:00.00 +0100"),
        ])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris") ?? .current

        let newest = AnalysisScope.allLogs.logs(in: logs)
        #expect(newest.map(\.timestamp) == newest.map(\.timestamp).sorted(by: >))
        let days = LogDay.group(newest, calendar: calendar)
        #expect(days.map(\.logs.count) == [2, 1])

        let oldest = AnalysisScope.allLogs.logs(in: logs, newestFirst: false)
        #expect(LogDay.group(oldest, calendar: calendar).map(\.logs.count) == [1, 2])
    }

    @Test("search looks at the cause, the process and the sensors, not only the file name")
    func search() throws {
        let logs = try diagnosed([
            Fixtures.kernelPanic(reason: Fixtures.thermalmonitordTG0BReason),
            Fixtures.appCrash(process: "Waze"),
        ])
        #expect(AnalysisScope.allLogs.logs(in: logs, search: "tg0b").count == 1)
        #expect(AnalysisScope.allLogs.logs(in: logs, search: "WAZE").count == 1)
        #expect(AnalysisScope.allLogs.logs(in: logs, search: "  ").count == 2)
    }

    @Test("a row says which service stopped and which sensor is missing")
    func rowSummary() throws {
        let panic = try #require(try diagnosed([Fixtures.kernelPanic(reason: Fixtures.thermalmonitordTG0BReason)]).first)
        let text = LogSummary.detail(for: panic)
        #expect(text.contains("thermalmonitord"))
        #expect(text.contains("TG0B"))

        let ota = try #require(try diagnosed([Fixtures.otaUpdate(restoreError: 39, message: "Failed to load update brain trust cache")]).first)
        #expect(LogSummary.detail(for: ota).contains("39"))
    }

    @Test("component ids without a name in components.json read as words")
    func readableComponents() {
        #expect(KnowledgeBase.readableComponentID("gpu_chip") == "GPU chip")
        #expect(KnowledgeBase.readableComponentID("thermal_monitor_daemon") == "Thermal monitor daemon")
        #expect(KnowledgeBase.readableComponentID("i2c_bus") == "I2C bus")
        #expect(KnowledgeBase.readableComponentID("touch_id") == "Touch ID")
        #expect(KnowledgeBase.readableComponentID("battery") == "Battery")
        #expect(KnowledgeBase.readableComponentID("Lightning / Charging Flex Cable") == "Lightning / Charging Flex Cable")
    }
}
