import Foundation

/// Watches a directory for new .ips files using GCD DispatchSource.
/// Calls the callback on the main actor whenever new files are detected.
///
/// WHY a `Watch` per `start`: the watcher used to keep one set of fields (folder, callback,
/// descriptor, known files) that `start`/`stop` replaced on the caller's thread while the event
/// handler read them from a global queue, and its cancel handler closed `self.fileDescriptor`,
/// i.e. the descriptor of the NEXT watch when a restart came before the old cancel ran. Each
/// `Watch` owns its own descriptor, callback and serial queue and is never reused (Codex
/// re-review, 2026-11-24).
final class FolderWatcher: @unchecked Sendable {

    private let lock = NSLock()
    private var current: Watch?

    func start(watching folder: URL, onNewFiles: @escaping @MainActor ([URL]) -> Void) {
        let watch = Watch(folder: folder, onNewFiles: onNewFiles)
        let previous = lock.withLock { () -> Watch? in
            let old = current
            current = watch
            return old
        }
        previous?.cancel()
        watch.begin()
    }

    func stop() {
        let previous = lock.withLock { () -> Watch? in
            let old = current
            current = nil
            return old
        }
        previous?.cancel()
    }

    deinit {
        stop()
    }
}

/// One folder, one callback, one descriptor, from `begin()` to `cancel()`.
private final class Watch: @unchecked Sendable {

    private let folder: URL
    private let onNewFiles: @MainActor ([URL]) -> Void
    /// Serial and private: `knownFiles` is only touched here once the watch is running.
    private let queue = DispatchQueue(label: "icrashdiag.folder-watch", qos: .utility)
    private let lock = NSLock()
    private var source: DispatchSourceFileSystemObject?     // under `lock`
    private var cancelled = false                           // under `lock`
    private var knownFiles: Set<String>

    init(folder: URL, onNewFiles: @escaping @MainActor ([URL]) -> Void) {
        self.folder = folder
        self.onNewFiles = onNewFiles
        // Snapshot existing files so we only report truly new ones.
        knownFiles = Self.ipsFiles(in: folder)
    }

    func begin() {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return }
        let fd = Darwin.open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: .write, queue: queue)
        src.setEventHandler { [weak self] in self?.checkForNewFiles() }
        // The descriptor of THIS source, captured by value: it closes nothing else.
        src.setCancelHandler { Darwin.close(fd) }
        source = src
        src.resume()
    }

    func cancel() {
        let src = lock.withLock { () -> DispatchSourceFileSystemObject? in
            cancelled = true
            let src = source
            source = nil
            return src
        }
        src?.cancel()
    }

    private var isCancelled: Bool { lock.withLock { cancelled } }

    private func checkForNewFiles() {
        guard !isCancelled else { return }
        let current = Self.ipsFiles(in: folder)
        let newNames = current.subtracting(knownFiles)
        knownFiles = current
        guard !newNames.isEmpty else { return }

        let urls = newNames.sorted().map { folder.appendingPathComponent($0) }
        let callback = onNewFiles
        Task { @MainActor [weak self] in
            // A batch found just before `stop()` or a restart must not arrive after it.
            guard let self, !self.isCancelled else { return }
            callback(urls)
        }
    }

    private static func ipsFiles(in folder: URL) -> Set<String> {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        )) ?? []
        return Set(contents
            .filter { $0.pathExtension.lowercased() == "ips" }
            .map { $0.lastPathComponent }
        )
    }
}
