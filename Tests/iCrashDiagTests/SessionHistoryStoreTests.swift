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

    @Test("an index that cannot be written keeps the copy: the line is never left without its logs")
    func failedWriteKeepsTheCopy() throws {
        let box = try Sandbox()
        let storeDirectory = box.root.appendingPathComponent("AppSupport/iCrashDiag")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: storeDirectory.path)
            try? FileManager.default.removeItem(at: box.root)
        }
        let session = box.session(of: box.source, storedCopy: true)
        box.store.save(session)
        let copy = try #require(session.storedFolderPath)

        // sessions.json stays readable, but no temporary file can be created next to it: the
        // atomic write fails like a full disk would. The copy lives under sessions/, still writable,
        // so a deletion done BEFORE the write would succeed — that is what this must not do.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: storeDirectory.path)
        box.store.delete(id: session.id)
        #expect(box.store.load().map(\.id) == [session.id])
        #expect(FileManager.default.fileExists(atPath: copy))

        // Positive control: once the index can be written, the same call removes line and copy.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: storeDirectory.path)
        box.store.delete(id: session.id)
        #expect(box.store.load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: copy))
    }

    @Test("deleting a line also cleans the hidden older copies of the same folder")
    func deleteCleansHiddenDuplicates() throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        // A history written by 1.3.1: three entries for one folder, each with its own copy.
        let newest = box.session(of: box.source, storedCopy: true)
        let older = box.session(of: box.source, storedCopy: true)
        let oldest = box.session(of: box.source, storedCopy: true)
        let other = box.session(of: box.root.appendingPathComponent("Desktop/Autre"), storedCopy: true)
        let index = box.root.appendingPathComponent("AppSupport/iCrashDiag/sessions.json")
        try JSONEncoder().encode([newest, other, older, oldest]).write(to: index)

        #expect(box.store.load().map(\.id) == [newest.id, other.id])      // what the sidebar shows
        box.store.delete(id: newest.id)

        #expect(box.store.load().map(\.id) == [other.id])
        for gone in [newest, older, oldest] {
            #expect(!FileManager.default.fileExists(atPath: try #require(gone.storedFolderPath)))
        }
        #expect(FileManager.default.fileExists(atPath: try #require(other.storedFolderPath)))
    }

    @Test("saving the same session again never deletes the copy it still points to")
    func resavingKeepsItsCopy() throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let session = box.session(of: box.source, storedCopy: true)
        box.store.save(session)
        box.store.save(session)
        #expect(box.store.load().map(\.id) == [session.id])
        #expect(FileManager.default.fileExists(atPath: try #require(session.storedFolderPath)))
    }

    @Test("a link under sessions/ is removed as a link: the copy it points to survives")
    func linkIsNeverFollowed() throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let real = box.session(of: box.root.appendingPathComponent("Desktop/Reel"), storedCopy: true)
        let linked = box.session(of: box.source, storedCopy: false)
        box.store.save(real)
        let realCopy = URL(fileURLWithPath: try #require(real.storedFolderPath))
        try Data("{}".utf8).write(to: realCopy.appendingPathComponent("keep.ips"))

        // sessions/<other id> -> sessions/<real id>: both are "directly under sessions/".
        let linkURL = box.store.sessionStorageURL(for: linked.id)
        try FileManager.default.removeItem(at: linkURL)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: realCopy)
        var withLink = linked
        withLink.storedFolderPath = linkURL.path
        box.store.save(withLink)

        box.store.delete(id: withLink.id)
        #expect(FileManager.default.fileExists(atPath: realCopy.appendingPathComponent("keep.ips").path))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: linkURL.path)) == nil)   // the link itself is gone
        #expect(box.store.load().map(\.id) == [real.id])
    }

    @Test("a copy another kept session names with another spelling of its path is never deleted")
    func keptCopyIsComparedByWhatItNames() throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let kept = box.session(of: box.source, storedCopy: true)
        box.store.save(kept)
        let copy = try #require(kept.storedFolderPath)

        // Another entry, same folder on disk, written with a trailing slash and a `.` segment.
        var dropped = box.session(of: box.root.appendingPathComponent("Desktop/Autre"), storedCopy: false)
        dropped.storedFolderPath = (copy as NSString).deletingLastPathComponent + "/./" + (copy as NSString).lastPathComponent + "/"
        let index = box.root.appendingPathComponent("AppSupport/iCrashDiag/sessions.json")
        try JSONEncoder().encode([kept, dropped]).write(to: index)

        box.store.delete(id: dropped.id)
        #expect(FileManager.default.fileExists(atPath: copy))                       // `kept` still points to it
        #expect(box.store.load().map(\.id) == [kept.id])
    }

    @Test("histories written before the dedup show each folder once, newest first")
    func oldDuplicatesCollapse() {
        let a1 = AnalysisSession(sourceLabel: "A", crashes: [], sourceFolderPath: "/x/A")
        let b = AnalysisSession(sourceLabel: "B", crashes: [], sourceFolderPath: "/x/B")
        let a2 = AnalysisSession(sourceLabel: "A", crashes: [], sourceFolderPath: "/x/A/")
        #expect(SessionHistoryStore.newestPerSource([a1, b, a2]).map(\.id) == [a1.id, b.id])
    }
}
