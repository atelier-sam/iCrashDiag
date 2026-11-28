import Foundation

/// Locates and runs the libimobiledevice command-line tools (`idevice_id`, `ideviceinfo`,
/// `idevicecrashreport`, `idevicepair`, `idevicediagnostics`).
///
/// WHY this exists instead of `/usr/bin/env <tool>`:
/// an app launched from Finder / Dock / Launchpad inherits launchd's minimal PATH
/// (`/usr/bin:/bin:/usr/sbin:/sbin`). Homebrew installs into `/opt/homebrew/bin` (Apple Silicon)
/// or `/usr/local/bin` (Intel), so `env` never found the tools and the app claimed
/// "libimobiledevice not installed" even when it was. It only worked when launched from a terminal.
///
/// Resolution order (first executable match wins):
///   1. Tools embedded in the app bundle (`Contents/Helpers`) — shipped by `make-app.sh`,
///      so the app works on a Mac without Homebrew.
///   2. Well-known package-manager prefixes (Homebrew arm64, Homebrew Intel, MacPorts).
///   3. Every directory of the inherited `PATH` (covers custom installs when run from a shell).
enum ExternalTool {

    struct Result: Sendable {
        let exitCode: Int32
        let output: String
        let error: String

        /// Exit code used when the tool could not be found or launched at all.
        static let launchFailureCode: Int32 = -1
        /// Exit code used when the tool was killed after exceeding its timeout.
        static let timeoutCode: Int32 = -2

        var succeeded: Bool { exitCode == 0 }
    }

    /// Tools the USB feature cannot work without. `idevicepair` is one of them: every read of a
    /// plugged iPhone starts with `idevicepair validate` (DeviceProbe), so without it each iPhone
    /// would only say "does not answer". `idevicediagnostics` is not: without it the battery
    /// details read "unreadable" and the rest of the page fills.
    static let requiredTools = ["idevice_id", "ideviceinfo", "idevicecrashreport", "idevicepair"]

    static let wellKnownDirectories = [
        "/opt/homebrew/bin",   // Homebrew, Apple Silicon
        "/usr/local/bin",      // Homebrew, Intel
        "/opt/local/bin",      // MacPorts
    ]

    /// Directory holding the tools embedded in the .app bundle, if running from a bundle.
    static var bundledHelpersDirectory: URL? {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else { return nil }
        return bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true)
    }

    /// Ordered list of directories searched by `resolve(_:)`. Duplicates removed, order kept.
    static func searchDirectories(
        bundled: URL? = bundledHelpersDirectory,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String] {
        var dirs: [String] = []
        if let bundled { dirs.append(bundled.path) }
        dirs.append(contentsOf: wellKnownDirectories)
        if let path = environment["PATH"] {
            dirs.append(contentsOf: path.split(separator: ":").map(String.init).filter { !$0.isEmpty })
        }
        var seen = Set<String>()
        return dirs.filter { seen.insert($0).inserted }
    }

    /// Absolute URL of `name`, or nil if no executable copy exists in the search directories.
    static func resolve(
        _ name: String,
        in directories: [String] = searchDirectories(),
        fileManager: FileManager = .default
    ) -> URL? {
        for dir in directories {
            let candidate = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent(name)
            if fileManager.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    /// True when every tool in `requiredTools` can be resolved.
    static var isAvailable: Bool {
        let dirs = searchDirectories()
        return requiredTools.allSatisfy { resolve($0, in: dirs) != nil }
    }

    /// Runs `name` with `arguments` and returns its exit code and decoded output.
    ///
    /// Blocking — call from a detached task, never from the main actor.
    /// - Parameter timeout: seconds before the process is terminated (nil = no limit).
    ///   `idevicecrashreport` must not get a short timeout: copying hundreds of logs takes a while.
    static func run(_ name: String, arguments: [String], timeout: TimeInterval? = nil,
                    idleTimeout: TimeInterval? = nil, progress: (@Sendable () -> Int)? = nil) -> Result {
        guard let executable = resolve(name) else {
            return Result(
                exitCode: Result.launchFailureCode,
                output: "",
                error: "\(name) not found (searched: \(searchDirectories().joined(separator: ", ")))"
            )
        }
        return run(executable: executable, arguments: arguments, timeout: timeout,
                   idleTimeout: idleTimeout, progress: progress)
    }

    /// - Parameters:
    ///   - idleTimeout: seconds without a single byte on stdout/stderr before the tool is stopped
    ///     (nil = no limit). WHY next to `timeout`: a long copy must never be cut by a wall clock,
    ///     but a helper that went silent (a "Trust this computer?" left unanswered, a wedged USB
    ///     service) must not hold the window's loading state forever.
    ///   - progress: a number that changes whenever the tool is getting somewhere other than on its
    ///     pipes (the size of the folder it copies into). Sampled by the watchdog thread, never by
    ///     the caller; a change counts as activity. WHY: a C tool writing to a pipe buffers its
    ///     lines by blocks, so a slow copy of a few big logs can print nothing for minutes while
    ///     the folder grows — the silence on the pipes alone would have cut a healthy copy.
    ///   - killGrace: seconds between the SIGTERM and the SIGKILL sent to a helper that ignores it.
    static func run(executable: URL, arguments: [String], timeout: TimeInterval? = nil,
                    idleTimeout: TimeInterval? = nil, progress: (@Sendable () -> Int)? = nil,
                    killGrace: TimeInterval = 2) -> Result {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments

        // Tools embedded in the bundle locate their dylibs via @executable_path rpaths,
        // so no DYLD_* variable is needed (and DYLD_* would be stripped by SIP anyway).
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return Result(exitCode: Result.launchFailureCode, output: "", error: error.localizedDescription)
        }

        // WHY both pipes are drained on their own threads, while this one waits for the process:
        // a pipe buffer holds ~64 KiB. When a child writes more (idevicecrashreport prints one
        // line per copied log — hundreds of them) it blocks on write() until someone reads, and
        // a reader that waits for the process first deadlocks the app. Reading in chunks (not
        // `readDataToEndOfFile`) also stamps the activity clock the idle limit watches, and
        // keeps what was read so far when a helper never closes its pipes.
        let outBuffer = DataBox()
        let errBuffer = DataBox()
        let activity = ActivityClock()
        let drains = DispatchGroup()
        for (handle, box) in [(outPipe.fileHandleForReading, outBuffer), (errPipe.fileHandleForReading, errBuffer)] {
            drains.enter()
            DispatchQueue.global(qos: .utility).async {
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }                    // EOF: the last writer is gone
                    box.append(chunk)
                    activity.touch()
                }
                drains.leave()
            }
        }

        // The watchdog: SIGTERM at the deadline (or after the silence), SIGKILL if the helper
        // ignores it. WHY the SIGKILL: a helper that ignores SIGTERM never closes its pipes, so
        // the wait below never ended and `.timeoutCode` was never returned (Codex review).
        let timeoutFlag = AtomicFlag()
        let finished = AtomicFlag()
        if timeout != nil || idleTimeout != nil {
            let startedAt = ProcessInfo.processInfo.systemUptime
            // Sampled about four times per idle limit, one second at most: a folder listing per
            // 50 ms tick would be wasteful, one per minute would be blind.
            let probeEvery = min(1, (idleTimeout ?? 1) / 4)
            DispatchQueue.global(qos: .utility).async { [weak process] in
                var lastProgress = progress?()
                var nextProbe = startedAt + probeEvery
                while !finished.isSet {
                    guard let process, process.isRunning else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    if let progress, now >= nextProbe {
                        nextProbe = now + probeEvery
                        let value = progress()
                        if value != lastProgress {
                            lastProgress = value
                            activity.touch()
                        }
                    }
                    let overall = timeout.map { now - startedAt >= $0 } ?? false
                    let silent = idleTimeout.map { now - max(activity.last, startedAt) >= $0 } ?? false
                    if overall || silent {
                        timeoutFlag.set()
                        process.terminate()
                        let deadline = ProcessInfo.processInfo.systemUptime + killGrace
                        while process.isRunning, ProcessInfo.processInfo.systemUptime < deadline {
                            usleep(20_000)
                        }
                        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                        return
                    }
                    usleep(50_000)
                }
            }
        }

        process.waitUntilExit()
        finished.set()
        // The process is gone: its pipes close at once, unless a child it started inherited
        // them. Bounded, so an orphan holding a pipe cannot freeze the caller.
        _ = drains.wait(timeout: .now() + pipeDrainGrace)

        let output = String(decoding: outBuffer.load(), as: UTF8.self)
        let error = String(decoding: errBuffer.load(), as: UTF8.self)
        if timeoutFlag.isSet {
            return Result(exitCode: Result.timeoutCode, output: output,
                          error: error + "\n\(executable.lastPathComponent) timed out")
        }
        return Result(exitCode: process.terminationStatus, output: output, error: error)
    }
}

// MARK: - Small thread-safe boxes (Process callbacks run on arbitrary threads)

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ chunk: Data) { lock.withLock { data.append(chunk) } }
    func load() -> Data { lock.withLock { data } }
}

/// When a tool last wrote a byte (`systemUptime`, monotonic: a clock change cannot trip it).
private final class ActivityClock: @unchecked Sendable {
    private let lock = NSLock()
    private var stamp = ProcessInfo.processInfo.systemUptime
    func touch() { lock.withLock { stamp = ProcessInfo.processInfo.systemUptime } }
    var last: TimeInterval { lock.withLock { stamp } }
}

/// How long to wait for the pipes to close once the process has exited.
private let pipeDrainGrace: TimeInterval = 2

private final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
