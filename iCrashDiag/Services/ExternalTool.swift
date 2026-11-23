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
    static func run(_ name: String, arguments: [String], timeout: TimeInterval? = nil) -> Result {
        guard let executable = resolve(name) else {
            return Result(
                exitCode: Result.launchFailureCode,
                output: "",
                error: "\(name) not found (searched: \(searchDirectories().joined(separator: ", ")))"
            )
        }
        return run(executable: executable, arguments: arguments, timeout: timeout)
    }

    static func run(executable: URL, arguments: [String], timeout: TimeInterval? = nil) -> Result {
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

        let timeoutFlag = AtomicFlag()
        var timeoutWork: DispatchWorkItem?
        if let timeout {
            let work = DispatchWorkItem { [weak process] in
                guard let process, process.isRunning else { return }
                timeoutFlag.set()
                process.terminate()
            }
            timeoutWork = work
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: work)
        }

        // WHY drain both pipes BEFORE waitUntilExit: a pipe buffer holds ~64 KiB. When a child
        // writes more (idevicecrashreport prints one line per copied log — hundreds of them),
        // it blocks on write() while we block in waitUntilExit() → deadlock, the app freezes.
        // stderr is drained on a second thread so neither pipe can fill up while we read the other.
        let errBuffer = DataBox()
        let errHandle = errPipe.fileHandleForReading
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            errBuffer.store(errHandle.readDataToEndOfFile())
            group.leave()
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        timeoutWork?.cancel()

        let output = String(decoding: outData, as: UTF8.self)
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
    func store(_ value: Data) { lock.withLock { data = value } }
    func load() -> Data { lock.withLock { data } }
}

private final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
