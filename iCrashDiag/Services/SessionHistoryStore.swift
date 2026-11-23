import Foundation

/// Persists the last 50 analysis sessions to App Support/iCrashDiag/sessions.json, with a copy
/// of each session's files under App Support/iCrashDiag/sessions/{uuid}/.
final class SessionHistoryStore: Sendable {

    static let shared = SessionHistoryStore()

    private let fileURL: URL
    /// The only folder this store ever deletes in: App Support/iCrashDiag/sessions.
    private let sessionsDirectory: URL

    private let maxSessions = 50

    /// `directory` is the iCrashDiag folder of Application Support; tests pass a temporary one.
    init(directory: URL? = nil) {
        let dir = directory ?? {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return base.appendingPathComponent("iCrashDiag")
        }()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("sessions.json")
        sessionsDirectory = dir.appendingPathComponent("sessions", isDirectory: true)
    }

    /// Newest first, one entry per source folder.
    func load() -> [AnalysisSession] {
        guard let data = try? Data(contentsOf: fileURL),
              let sessions = try? JSONDecoder().decode([AnalysisSession].self, from: data)
        else { return [] }
        return Self.newestPerSource(sessions)
    }

    /// Adds `session` on top. An older analysis of the same folder is replaced, its copied files
    /// deleted — WHY: re-opening a folder three times listed it three times (sidebar, 2026-11-23).
    func save(_ session: AnalysisSession) {
        let previous = load()
        var all = [session] + previous.filter { !Self.sameSource($0, session) }
        for replaced in previous where Self.sameSource(replaced, session) {
            removeStoredFiles(of: replaced)
        }
        if all.count > maxSessions {
            all[maxSessions...].forEach(removeStoredFiles)
            all = Array(all.prefix(maxSessions))
        }
        write(all)
    }

    func delete(id: UUID) {
        var all = load()
        if let session = all.first(where: { $0.id == id }) { removeStoredFiles(of: session) }
        all.removeAll { $0.id == id }
        write(all)
    }

    /// Update the storedFolderPath of an existing session (used after a cache is written for an old session)
    func updateStoredPath(id: UUID, path: String) {
        var all = load()
        guard let idx = all.firstIndex(where: { $0.id == id }) else { return }
        all[idx].storedFolderPath = path
        write(all)
    }

    /// Update the sourceFolderPath of an existing session (e.g. after user locates a missing folder)
    func updateSourcePath(id: UUID, path: String) {
        var all = load()
        guard let idx = all.firstIndex(where: { $0.id == id }) else { return }
        all[idx].sourceFolderPath = path
        write(all)
    }

    /// Returns the App Support directory for session file storage
    func sessionStorageURL(for id: UUID) -> URL {
        let dir = sessionsDirectory.appendingPathComponent(id.uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Private

    private func write(_ sessions: [AnalysisSession]) {
        if let data = try? JSONEncoder().encode(sessions) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// Deletes the session's COPY in App Support, never anything else.
    ///
    /// WHY not `storedFolderURL`: that property falls back to the user's ORIGINAL folder when
    /// the copy is missing — deleting a history line used to delete the technician's own logs.
    private func removeStoredFiles(of session: AnalysisSession) {
        guard let path = session.storedFolderPath else { return }
        let stored = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let root = sessionsDirectory.standardizedFileURL.resolvingSymlinksInPath()
        guard stored.deletingLastPathComponent().path == root.path else { return }
        try? FileManager.default.removeItem(at: stored)
    }

    private static func sameSource(_ a: AnalysisSession, _ b: AnalysisSession) -> Bool {
        guard let pa = a.sourceFolderPath, let pb = b.sourceFolderPath else { return a.id == b.id }
        return URL(fileURLWithPath: pa).standardizedFileURL.path == URL(fileURLWithPath: pb).standardizedFileURL.path
    }

    /// Keeps the first (newest) session of each source folder; histories written before the
    /// dedup still hold duplicates.
    static func newestPerSource(_ sessions: [AnalysisSession]) -> [AnalysisSession] {
        var kept: [AnalysisSession] = []
        for session in sessions where !kept.contains(where: { sameSource($0, session) }) {
            kept.append(session)
        }
        return kept
    }
}
