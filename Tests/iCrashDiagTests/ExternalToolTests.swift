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
