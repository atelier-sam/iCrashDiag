import Foundation
import Testing
@testable import iCrashDiag

/// The arrow keys of the rail walk the rows in the order they are drawn, skipping the folded
/// ones. WHY a test: the rail is our own view since 2026-11-23 (no more system list), so the
/// keyboard navigation the list gave for free is now code that can drift from the drawing.
@Suite("SidebarNavigation")
struct SidebarNavigationTests {

    private func cause(_ id: String, _ severity: Severity, _ count: Int) -> AnalysisOverview.Cause {
        .init(patternID: id, title: id, severity: severity, component: "", count: count,
              first: .distantPast, last: .distantPast)
    }

    private func overview(causes: [AnalysisOverview.Cause], dominant: String?, unexplained: Int = 0,
                          otherLogs: Int = 0, telemetry: Int = 0) -> AnalysisOverview {
        AnalysisOverview(filesRead: 0, faults: causes.reduce(unexplained) { $0 + $1.count },
                         otherLogs: otherLogs, telemetry: telemetry, unexplainedFaults: unexplained,
                         reboots: 0, causes: causes, dominant: causes.first { $0.patternID == dominant },
                         period: nil, primaryDevice: nil, iosVersion: nil, evidence: [], timeline: .empty)
    }

    private var samsIPhone: AnalysisOverview {
        overview(causes: [cause("mic1_missing", .hardware, 276), cause("ota_failure", .software, 36),
                          cause("jetsam", .informational, 8)],
                 dominant: "mic1_missing", unexplained: 2, otherLogs: 29, telemetry: 18)
    }

    @Test("folded: the dominant cause, then straight to the logs outside the verdict")
    func folded() {
        #expect(samsIPhone.railScopes(showsMinorCauses: false) == [
            .synthesis, .allLogs, .cause("mic1_missing"), .otherLogs, .telemetry,
        ])
    }

    @Test("unfolded: the minor causes and the unexplained faults, in the drawn order")
    func unfolded() {
        #expect(samsIPhone.railScopes(showsMinorCauses: true) == [
            .synthesis, .allLogs, .cause("mic1_missing"), .cause("ota_failure"), .cause("jetsam"),
            .unexplained, .otherLogs, .telemetry,
        ])
    }

    @Test("no dominant cause: every cause is listed, nothing is folded")
    func noDominant() {
        let o = overview(causes: [cause("objc_exception", .software, 4)], dominant: nil, unexplained: 5)
        #expect(o.railScopes(showsMinorCauses: false) == [
            .synthesis, .allLogs, .cause("objc_exception"), .unexplained,
        ])
    }

    @Test("no fault: the synthesis, the logs and what is outside the verdict")
    func noFault() {
        let o = overview(causes: [], dominant: nil, otherLogs: 3)
        #expect(o.railScopes(showsMinorCauses: true) == [.synthesis, .allLogs, .otherLogs])
    }
}
