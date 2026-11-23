import Foundation
import Testing
@testable import iCrashDiag

/// The history lists each folder once, and deletes nothing but its own copies.
@Suite("SessionHistoryStore")
struct SessionHistoryStoreTests {

    /// A temporary App Support folder and a "Desktop" source folder holding one log.
    private struct Sandbox {
        let root: URL
        let source: URL
        let store: SessionHistoryStore

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("icd-history-\(UUID().uuidString)")
            source = root.appendingPathComponent("Desktop/Journaux-essai", isDirectory: true)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: source.appendingPathComponent("panic-full.ips"))
            store = SessionHistoryStore(directory: root.appendingPathComponent("AppSupport/iCrashDiag"))
        }

        func session(of folder: URL, storedCopy: Bool) -> AnalysisSession {
            let id = UUID()
            let stored = storedCopy ? store.sessionStorageURL(for: id).path : nil
            return AnalysisSession(sourceLabel: folder.lastPathComponent, crashes: [],
                                   storedFolderPath: stored, sourceFolderPath: folder.path)
        }
    }

    @Test("re-opening a folder replaces its line and deletes the older copy")
    func reopeningReplaces() throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let first = box.session(of: box.source, storedCopy: true)
        box.store.save(first)
        let second = box.session(of: box.source, storedCopy: true)
        box.store.save(second)

        let history = box.store.load()
        #expect(history.map(\.id) == [second.id])
        #expect(!FileManager.default.fileExists(atPath: try #require(first.storedFolderPath)))
        #expect(FileManager.default.fileExists(atPath: try #require(second.storedFolderPath)))
    }

    @Test("deleting a line whose copy is gone never touches the original folder")
    func deleteNeverTouchesTheSource() throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        // No copy in App Support: `storedFolderURL` falls back to the source folder.
        let session = box.session(of: box.source, storedCopy: false)
        box.store.save(session)
        #expect(session.storedFolderURL?.path == box.source.path)

        box.store.delete(id: session.id)
        #expect(box.store.load().isEmpty)
        #expect(FileManager.default.fileExists(atPath: box.source.appendingPathComponent("panic-full.ips").path))
    }

    @Test("a stored path outside the sessions folder is never deleted")
    func storedPathOutsideIsKept() throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let session = AnalysisSession(sourceLabel: "x", crashes: [],
                                      storedFolderPath: box.source.path, sourceFolderPath: box.source.path)
        box.store.save(session)
        box.store.delete(id: session.id)
        #expect(FileManager.default.fileExists(atPath: box.source.path))
    }

    @Test("histories written before the dedup show each folder once, newest first")
    func oldDuplicatesCollapse() {
        let a1 = AnalysisSession(sourceLabel: "A", crashes: [], sourceFolderPath: "/x/A")
        let b = AnalysisSession(sourceLabel: "B", crashes: [], sourceFolderPath: "/x/B")
        let a2 = AnalysisSession(sourceLabel: "A", crashes: [], sourceFolderPath: "/x/A/")
        #expect(SessionHistoryStore.newestPerSource([a1, b, a2]).map(\.id) == [a1.id, b.id])
    }
}
