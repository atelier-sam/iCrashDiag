import Foundation
import Testing
@testable import iCrashDiag

/// Opt-in bench: reopens a REAL history session through `loadSession`, the path a click in the
/// history takes, and prints what the window would show. Enabled only when both variables are
/// set, because a history holds customer data and never lives in the repository.
///
///     ICD_REPLAY_HISTORY=/copy/of/Application Support/iCrashDiag \
///     ICD_REPLAY_SESSION=<session id> swift test --filter RealSessionReplay
///
/// Point ICD_REPLAY_HISTORY at a COPY: the session's line is first re-pointed into that copy, so
/// every write (cache, rebuilt copy, index) lands there. The technician's real history and the
/// original folder are only read. Written for task #15 (Sam's iPhone 16, 2026-11-24).
@MainActor
@Suite("RealSessionReplay")
struct RealSessionReplay {

    nonisolated private static let env = ProcessInfo.processInfo.environment

    @Test("reopen ICD_REPLAY_SESSION from ICD_REPLAY_HISTORY and print the window's verdict",
          .enabled(if: env["ICD_REPLAY_HISTORY"] != nil && env["ICD_REPLAY_SESSION"] != nil))
    func replay() async throws {
        let directory = URL(fileURLWithPath: Self.env["ICD_REPLAY_HISTORY"] ?? "/", isDirectory: true)
        let id = try #require(UUID(uuidString: Self.env["ICD_REPLAY_SESSION"] ?? ""))
        let store = SessionHistoryStore(directory: directory)
        var session = try #require(store.load().first { $0.id == id }, "session \(id) absent of \(directory.path)")

        // Re-point the line into the copy: a stored path naming the real App Support would be
        // read, and its folder reused, by the rebuild.
        if let stored = session.storedFolderPath {
            let inCopy = directory.appendingPathComponent("sessions")
                .appendingPathComponent(URL(fileURLWithPath: stored).lastPathComponent)
            if FileManager.default.fileExists(atPath: inCopy.path) {
                store.updateStoredPath(id: id, path: inCopy.path)
                session = try #require(store.load().first { $0.id == id })
            }
        }
        print("session \(id) « \(session.sourceLabel) » — index: \(session.crashCount) logs, \(session.hardwareCount) hardware")
        print("stored copy: \(session.storedFolderPath ?? "none") — complete: \(session.storedFolderURL.map(SessionHistoryStore.isCompleteCopy) ?? false)")
        print("source: \(session.sourceFolderPath ?? "none")")

        let vm = AppViewModel(captureBackend: FakeCaptureBackend(), historyStore: store)
        await vm.loadSession(session)

        let report = try #require(vm.analysisReport, "no report: \(vm.errorMessage ?? "-")")
        let faults = vm.crashLogs.filter { $0.countsAsFault }
        print("window: \(vm.crashLogs.count) logs, \(faults.count) faults, \(report.hardwareEvents) hardware events")
        for p in report.topPatterns.prefix(5) {
            print("  pattern \(p.count)× [\(p.severity)] \(p.patternID) — \(p.title)")
        }
        print("VERDICT level=\(report.overallVerdict.level) confidence=\(report.overallVerdict.confidence) — \(report.overallVerdict.summary)")
        if let rebuilt = store.load().first(where: { $0.id == id })?.storedFolderURL {
            print("copy after reopening: \(rebuilt.path) — complete: \(SessionHistoryStore.isCompleteCopy(rebuilt))")
        }
    }
}
