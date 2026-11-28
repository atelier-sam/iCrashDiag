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
        Self.newestPerSource(loadRaw())
    }

    /// The index as written, duplicates included. WHY every change starts from it, not from
    /// `load()`: a history written before the dedup holds several entries per folder; writing back
    /// the deduplicated list dropped the hidden ones from the index while their copies stayed on
    /// disk for good (Codex review, 2026-11-23).
    private func loadRaw() -> [AnalysisSession] {
        guard let data = try? Data(contentsOf: fileURL),
              let sessions = try? JSONDecoder().decode([AnalysisSession].self, from: data)
        else { return [] }
        return sessions
    }

    /// Adds `session` on top. An older analysis of the same folder is replaced, its copied files
    /// deleted — WHY: re-opening a folder three times listed it three times (sidebar, 2026-11-23).
    func save(_ session: AnalysisSession) {
        let raw = loadRaw()
        var all = Self.newestPerSource([session] + raw)        // `session` first: it wins its folder
        var dropped = raw.filter { entry in !all.contains { $0.id == entry.id } }
        if all.count > maxSessions {
            dropped += all[maxSessions...]
            all = Array(all.prefix(maxSessions))
        }
        commit(all, removing: dropped)
    }

    /// Removes the line, and with it every older entry of the same source folder: left in the
    /// index they would reappear as soon as the visible one is gone.
    func delete(id: UUID) {
        let raw = loadRaw()
        guard let target = raw.first(where: { $0.id == id }) else { return }
        let dropped = raw.filter { $0.id == id || Self.sameSource($0, target) }
        commit(raw.filter { entry in !dropped.contains { $0.id == entry.id } }, removing: dropped)
    }

    /// Update the storedFolderPath of an existing session (used after a cache is written for an old session)
    func updateStoredPath(id: UUID, path: String) {
        var all = loadRaw()
        guard let idx = all.firstIndex(where: { $0.id == id }) else { return }
        all[idx].storedFolderPath = path
        commit(all, removing: [])
    }

    /// Update the sourceFolderPath of an existing session (e.g. after user locates a missing folder)
    func updateSourcePath(id: UUID, path: String) {
        var all = loadRaw()
        guard let idx = all.firstIndex(where: { $0.id == id }) else { return }
        all[idx].sourceFolderPath = path
        commit(all, removing: [])
    }

    /// Returns the App Support directory for session file storage
    func sessionStorageURL(for id: UUID) -> URL {
        let dir = sessionsDirectory.appendingPathComponent(id.uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Copy of a session's logs

    /// Written in a session's copy once EVERY log of its folder is in it, subfolders included.
    ///
    /// WHY (Sam, 2026-11-24, « les résultats ne semblent pas du tout cohérents ») : copies made up
    /// to 1.4.0 held only the files at the TOP of the analysed folder. iOS moves the logs it has
    /// already shown into `Retired/`, and an extraction keeps that layout: on Sam's iPhone 16 the
    /// 81 SMC panics were all in `Retired/`, the copy held the 52 others. The day the cache had to
    /// be rebuilt (schema v4) the app re-read that copy and said « software, memory pressure ».
    /// A copy without this marker is not trusted as the whole folder.
    static let completeCopyMarker = "copie-complete.v1"

    /// True when `folder` is a copy made with every log of its source (`copyLogs`).
    static func isCompleteCopy(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(completeCopyMarker).path)
    }

    /// Copies every `.ips` and `.log` found under `source`, at any depth, into `storage` at the
    /// same relative path (two logs of the same name in `./` and `Retired/` both survive), then
    /// writes the marker — only if every file made it, so a half copy (disk full) is never taken
    /// for a whole one. A file already in place is kept. Returns the number of logs in the copy.
    @discardableResult
    static func copyLogs(from source: URL, into storage: URL) -> Int {
        let fm = FileManager.default
        let root = source.standardizedFileURL.resolvingSymlinksInPath().path
        guard let files = fm.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey]) else { return 0 }
        var copied = 0
        var failed = false
        while let file = files.nextObject() as? URL {
            let ext = file.pathExtension.lowercased()
            guard ext == "ips" || ext == "log",
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let path = file.standardizedFileURL.resolvingSymlinksInPath().path
            guard path.hasPrefix(root + "/") else { failed = true; continue }
            let relative = String(path.dropFirst(root.count + 1))
            let dest = storage.appendingPathComponent(relative)
            do {
                if !fm.fileExists(atPath: dest.path) {
                    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.copyItem(at: file, to: dest)
                }
                copied += 1
            } catch {
                failed = true
            }
        }
        if !failed {
            try? Data().write(to: storage.appendingPathComponent(completeCopyMarker), options: .atomic)
        }
        return copied
    }

    // MARK: - Private

    /// Persists the index, THEN deletes the copies of `dropped`. WHY this order: with the
    /// deletion first, a failed write (disk full) left a line in the index whose logs were gone,
    /// on a volume that may be unplugged — the history entry could never be opened again. Written
    /// first, the worst case is an orphan copy. A copy another kept session still points to
    /// (same id re-saved) is never deleted.
    private func commit(_ sessions: [AnalysisSession], removing dropped: [AnalysisSession]) {
        guard write(sessions) else { return }
        // Compared by the folder each path really names, not by spelling (trailing slash,
        // /var against /private/var).
        let stillUsed = Set(sessions.compactMap { $0.storedFolderPath.flatMap(storedCopy(at:))?.path })
        for session in dropped {
            guard let copy = session.storedFolderPath.flatMap(storedCopy(at:)),
                  !stillUsed.contains(copy.path) else { continue }
            try? FileManager.default.removeItem(at: copy)
        }
    }

    @discardableResult
    private func write(_ sessions: [AnalysisSession]) -> Bool {
        guard let data = try? JSONEncoder().encode(sessions) else { return false }
        do {
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// The COPY a stored path names in App Support, or nil for anything else.
    ///
    /// WHY not `storedFolderURL`: that property falls back to the user's ORIGINAL folder when
    /// the copy is missing — deleting a history line used to delete the technician's own logs.
    ///
    /// WHY only the PARENT is resolved: resolving the last component too followed a link
    /// `sessions/A -> sessions/B`, which passed the "directly under sessions/" test and deleted
    /// B, another session's real copy. The last component stays literal, so `removeItem` removes
    /// a link as a link (Codex re-review, 2026-11-24).
    private func storedCopy(at path: String) -> URL? {
        let literal = URL(fileURLWithPath: path).standardizedFileURL
        let parent = literal.deletingLastPathComponent().resolvingSymlinksInPath()
        let root = sessionsDirectory.standardizedFileURL.resolvingSymlinksInPath()
        guard parent.path == root.path, !literal.lastPathComponent.isEmpty else { return nil }
        return parent.appendingPathComponent(literal.lastPathComponent)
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
