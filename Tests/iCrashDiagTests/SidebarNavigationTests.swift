import Foundation
import Testing
@testable import iCrashDiag

/// The arrow keys of the rail walk the rows in the order they are drawn, skipping the folded
/// ones. WHY a test: the rail is our own view since 2026-11-23 (no more system list), so the
/// keyboard navigation the list gave for free is now code that can drift from the drawing.
/// Since 2026-12-01 the rail draws the restarts first, then the errors and the logs outside the
/// verdict, both folded (Sam: « la plupart ne sont pas des vraies pannes »).
@Suite("SidebarNavigation")
struct SidebarNavigationTests {

    private func cause(_ id: String, _ severity: Severity, _ count: Int) -> AnalysisOverview.Cause {
        .init(patternID: id, title: id, severity: severity, component: "", count: count,
              first: .distantPast, last: .distantPast, pointsAtHardware: FaultOrigin.legacy(severity) == .hardware)
    }

    private func overview(restarts: [AnalysisOverview.Cause], errors: [AnalysisOverview.Cause] = [],
                          dominant: String?, unexplainedRestarts: Int = 0, unexplainedErrors: Int = 0,
                          otherLogs: Int = 0, telemetry: Int = 0) -> AnalysisOverview {
        let reboots = restarts.reduce(unexplainedRestarts) { $0 + $1.count }
        let errorCount = errors.reduce(unexplainedErrors) { $0 + $1.count }
        return AnalysisOverview(filesRead: 0, faults: reboots + errorCount, otherLogs: otherLogs, telemetry: telemetry,
                                unexplainedFaults: unexplainedRestarts + unexplainedErrors, reboots: reboots,
                                causes: restarts + errors, dominant: (restarts + errors).first { $0.patternID == dominant },
                                period: nil, primaryDevice: nil, iosVersion: nil, evidence: [], timeline: .empty,
                                restartCauses: restarts, errorCauses: errors, unexplainedRestarts: unexplainedRestarts)
    }

    /// Sam's iPhone SE: 276 mic1 restarts, a GPU hang restart, 2 unexplained restarts; 36 OTA
    /// and 8 jetsam errors; 29 other logs, 18 telemetry files.
    private var samsIPhone: AnalysisOverview {
        overview(restarts: [cause("mic1_missing", .hardware, 276), cause("gpu_hang", .hardware, 1)],
                 errors: [cause("ota_failure", .software, 36), cause("jetsam", .informational, 8)],
                 dominant: "mic1_missing", unexplainedRestarts: 2, otherLogs: 29, telemetry: 18)
    }

    @Test("all folded: the restart cause in sight, nothing of the errors nor of the logs outside the verdict")
    func folded() {
        #expect(samsIPhone.railScopes(showsMinorCauses: false) == [.synthesis, .allLogs, .cause("mic1_missing")])
    }

    @Test("all unfolded: the other restart causes and the unexplained, then the errors, then the logs outside")
    func unfolded() {
        #expect(samsIPhone.railScopes(showsMinorCauses: true, showsErrors: true, showsOutside: true) == [
            .synthesis, .allLogs, .cause("mic1_missing"), .cause("gpu_hang"), .unexplained,
            .cause("ota_failure"), .cause("jetsam"), .otherLogs, .telemetry,
        ])
    }

    @Test("the unexplained row is drawn once: with the errors when no restart is unexplained")
    func unexplainedWithErrors() {
        let o = overview(restarts: [cause("mic1_missing", .hardware, 10)], errors: [cause("jetsam", .informational, 2)],
                         dominant: "mic1_missing", unexplainedErrors: 3)
        #expect(o.railScopes(showsMinorCauses: true, showsErrors: true) == [
            .synthesis, .allLogs, .cause("mic1_missing"), .cause("jetsam"), .unexplained,
        ])
    }

    @Test("no restart: the errors are the whole story and are drawn unfolded")
    func noRestart() {
        let o = overview(restarts: [], errors: [cause("objc_exception", .software, 4)], dominant: nil, unexplainedErrors: 5)
        #expect(o.railScopes(showsMinorCauses: false) == [.synthesis, .allLogs, .cause("objc_exception"), .unexplained])
    }

    @Test("no fault: the synthesis and the logs; what is outside the verdict once unfolded")
    func noFault() {
        let o = overview(restarts: [], dominant: nil, otherLogs: 3)
        #expect(o.railScopes(showsMinorCauses: true) == [.synthesis, .allLogs])
        #expect(o.railScopes(showsMinorCauses: true, showsOutside: true) == [.synthesis, .allLogs, .otherLogs])
    }
}
