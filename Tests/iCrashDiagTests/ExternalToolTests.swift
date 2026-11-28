import Foundation
import Testing
@testable import iCrashDiag

/// Guards the USB regression: libimobiledevice "not installed" when the app is launched
/// from Finder (minimal PATH), and the pipe deadlock on large tool output.
@Suite("ExternalTool")
struct ExternalToolTests {

    @Test("bundled helpers come first, then Homebrew/MacPorts, then PATH, without duplicates")
    func searchOrder() {
        let bundled = URL(fileURLWithPath: "/Applications/iCrashDiag.app/Contents/Helpers")
        let dirs = ExternalTool.searchDirectories(
            bundled: bundled,
            environment: ["PATH": "/usr/bin:/opt/homebrew/bin::/custom/bin"]
        )
        #expect(dirs == [
            bundled.path,
            "/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin",
            "/usr/bin", "/custom/bin",
        ])
    }

    @Test("a Finder-like PATH still finds Homebrew directories")
    func finderPathStillSearchesHomebrew() {
        let dirs = ExternalTool.searchDirectories(
            bundled: nil,
            environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        )
        #expect(dirs.contains("/opt/homebrew/bin"))
        #expect(dirs.contains("/usr/local/bin"))
    }

    @Test("resolve returns the first executable match and skips non-executable files")
    func resolveSkipsNonExecutable() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ext-tool-\(UUID().uuidString)")
        let first = root.appendingPathComponent("a")
        let second = root.appendingPathComponent("b")
        try fm.createDirectory(at: first, withIntermediateDirectories: true)
        try fm.createDirectory(at: second, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // Not executable in the first directory, executable in the second.
        try Data("#!/bin/sh\n".utf8).write(to: first.appendingPathComponent("idevice_id"))
        let good = second.appendingPathComponent("idevice_id")
        try Data("#!/bin/sh\n".utf8).write(to: good)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: good.path)

        let found = ExternalTool.resolve("idevice_id", in: [first.path, second.path])
        #expect(found?.path == good.path)
        #expect(ExternalTool.resolve("nope", in: [first.path, second.path]) == nil)
    }

    @Test("missing tool reports a launch failure instead of throwing")
    func missingTool() {
        let r = ExternalTool.run("icrashdiag-tool-that-does-not-exist-\(UUID().uuidString)", arguments: [])
        #expect(r.exitCode == ExternalTool.Result.launchFailureCode)
        #expect(!r.succeeded)
    }

    @Test("output larger than a pipe buffer does not deadlock", .timeLimit(.minutes(1)))
    func largeOutputDoesNotDeadlock() {
        // 300 000 bytes on stdout (> 64 KiB pipe buffer) plus a line on stderr.
        let r = ExternalTool.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "head -c 300000 /dev/zero | tr '\\0' 'a'; echo err >&2"],
            timeout: 30
        )
        #expect(r.exitCode == 0)
        #expect(r.output.utf8.count == 300_000)
        #expect(r.error == "err\n")
    }

    @Test("a tool that ignores SIGTERM is killed, and an orphan holding its pipe cannot freeze the caller",
          .timeLimit(.minutes(1)))
    func sigtermIgnoredIsKilled() {
        let start = Date()
        // `sh` ignores TERM and starts a child that inherits the pipes: before the SIGKILL and the
        // bounded pipe wait, this call never returned.
        let r = ExternalTool.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "trap '' TERM; sleep 8; echo late"],
            timeout: 0.3, killGrace: 0.3
        )
        #expect(r.exitCode == ExternalTool.Result.timeoutCode)
        #expect(Date().timeIntervalSince(start) < 6)
        #expect(!r.output.contains("late"))
    }

    @Test("a tool silent for longer than its idle limit is stopped; its output so far is kept",
          .timeLimit(.minutes(1)))
    func idleTimeoutStopsSilentTool() {
        let start = Date()
        let r = ExternalTool.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "echo before; exec sleep 8"],
            timeout: nil, idleTimeout: 0.5, killGrace: 0.3
        )
        #expect(r.exitCode == ExternalTool.Result.timeoutCode)
        #expect(r.output.contains("before"))
        #expect(Date().timeIntervalSince(start) < 6)
    }

    @Test("a tool that keeps writing is never cut by the idle limit", .timeLimit(.minutes(1)))
    func steadyOutputKeepsIdleAlive() {
        let r = ExternalTool.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "for i in 1 2 3 4 5; do echo line$i; sleep 0.3; done"],
            timeout: nil, idleTimeout: 1.0
        )
        #expect(r.exitCode == 0)
        #expect(r.output.contains("line5"))
    }

    @Test("a tool silent on its pipes but copying into a folder is not cut: the folder's growth is life",
          .timeLimit(.minutes(1)))
    func growingFolderKeepsIdleAlive() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("icd-progress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // Writes a file every 0.25 s for ~3 s and prints NOTHING (a C tool's stdout, block-buffered
        // through a pipe, looks exactly like this) — twice the 1.5 s idle limit. The margins are
        // wide on purpose: these ran on a Mac under a load of 50, where a thin one flaked.
        let script = "for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo x > '\(folder.path)'/log$i.ips; sleep 0.25; done"
        let r = ExternalTool.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script],
            timeout: nil, idleTimeout: 1.5,
            progress: { USBDeviceService.footprint(of: folder) }
        )
        #expect(r.exitCode == 0)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("log12.ips").path))
    }

    @Test("the same silent copy without a progress probe IS cut by the idle limit (control)",
          .timeLimit(.minutes(1)))
    func silentCopyWithoutProbeIsCut() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("icd-progress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let script = "for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo x > '\(folder.path)'/log$i.ips; sleep 0.25; done"
        let r = ExternalTool.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script],
            timeout: nil, idleTimeout: 1.5, killGrace: 0.3
        )
        #expect(r.exitCode == ExternalTool.Result.timeoutCode)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("log12.ips").path))
    }

    @Test("a silent tool whose folder does not grow is still stopped, probe or not", .timeLimit(.minutes(1)))
    func silentFrozenFolderIsCut() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("icd-progress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let start = Date()
        let r = ExternalTool.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "exec sleep 8"],
            timeout: nil, idleTimeout: 0.8,
            progress: { USBDeviceService.footprint(of: folder) }, killGrace: 0.3
        )
        #expect(r.exitCode == ExternalTool.Result.timeoutCode)
        #expect(Date().timeIntervalSince(start) < 6)
    }

    @Test("a hung tool is terminated after its timeout", .timeLimit(.minutes(1)))
    func timeoutTerminates() {
        let start = Date()
        let r = ExternalTool.run(
            executable: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["20"],
            timeout: 0.5
        )
        #expect(r.exitCode == ExternalTool.Result.timeoutCode)
        #expect(Date().timeIntervalSince(start) < 10)
    }
}
