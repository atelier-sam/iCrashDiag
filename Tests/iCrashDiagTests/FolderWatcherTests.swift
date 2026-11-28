import Foundation
import Testing
@testable import iCrashDiag

/// The watcher reports the .ips files that land in its folder after `start`, and only those, only
/// while it runs. Real folders and the real kernel events: no fake stands in for the file system.
@MainActor
@Suite("FolderWatcher")
struct FolderWatcherTests {

    /// What the callbacks received, in order.
    @MainActor
    final class Inbox {
        private(set) var names: [String] = []
        func add(_ urls: [URL]) { names.append(contentsOf: urls.map(\.lastPathComponent)) }
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("icd-watch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func drop(_ name: String, in folder: URL) throws {
        try Data("{}".utf8).write(to: folder.appendingPathComponent(name))
    }

    private func eventually(within seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
        let steps = Int(seconds / 0.01)
        for _ in 0..<steps {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }

    @Test("a log that lands after start is reported; the ones already there are not")
    func reportsOnlyNewFiles() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try drop("old.ips", in: folder)

        let inbox = Inbox()
        let watcher = FolderWatcher()
        watcher.start(watching: folder) { inbox.add($0) }
        defer { watcher.stop() }

        try drop("fresh.ips", in: folder)
        try drop("notes.txt", in: folder)                      // not a crash log
        #expect(await eventually { inbox.names.contains("fresh.ips") })
        #expect(!inbox.names.contains("old.ips"))
        #expect(!inbox.names.contains("notes.txt"))
    }

    @Test("after stop, nothing more is reported")
    func stopSilencesTheWatch() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = Inbox()
        let watcher = FolderWatcher()
        watcher.start(watching: folder) { inbox.add($0) }

        try drop("before.ips", in: folder)
        #expect(await eventually { inbox.names.contains("before.ips") })     // positive control: it did watch

        watcher.stop()
        try drop("after.ips", in: folder)
        try? await Task.sleep(nanoseconds: 600_000_000)
        #expect(!inbox.names.contains("after.ips"))
    }

    @Test("a restart on another folder keeps the new watch alive: the old watch's cancel closes nothing of it")
    func restartDoesNotCloseTheNewDescriptor() async throws {
        let first = try makeFolder()
        let second = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let inbox = Inbox()
        let watcher = FolderWatcher()
        defer { watcher.stop() }

        watcher.start(watching: first) { inbox.add($0) }
        watcher.start(watching: second) { inbox.add($0) }       // the first watch is cancelled asynchronously
        try? await Task.sleep(nanoseconds: 300_000_000)         // ... and its cancel handler has run by now

        try drop("in-second.ips", in: second)
        #expect(await eventually { inbox.names.contains("in-second.ips") })

        try drop("in-first.ips", in: first)                      // the first folder is no longer watched
        try? await Task.sleep(nanoseconds: 500_000_000)
        #expect(!inbox.names.contains("in-first.ips"))
    }

    @Test("a watcher can be restarted on the same folder many times without losing it")
    func repeatedRestarts() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = Inbox()
        let watcher = FolderWatcher()
        defer { watcher.stop() }
        for _ in 0..<20 { watcher.start(watching: folder) { inbox.add($0) } }
        try? await Task.sleep(nanoseconds: 300_000_000)

        try drop("last.ips", in: folder)
        #expect(await eventually { inbox.names.contains("last.ips") })
        #expect(inbox.names.filter { $0 == "last.ips" }.count == 1)            // one live watch, one report
    }
}
