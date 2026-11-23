import Foundation

final class USBDeviceService: Sendable {

    /// True when the libimobiledevice tools can be found (bundled, Homebrew, MacPorts or PATH).
    /// Never uses `which`: see `ExternalTool` for why PATH lookup fails in a Finder-launched app.
    var isAvailable: Bool { ExternalTool.isAvailable }

    func listDevices() -> [String] {
        let result = run(command: "idevice_id", arguments: ["-l"])
        guard result.exitCode == 0 else { return [] }
        return result.output.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    /// Copies the device's crash reports into `directory`.
    ///
    /// `-k` is mandatory: without it idevicecrashreport MOVES the reports, i.e. deletes them
    /// from the customer's iPhone. A diagnostic tool must never destroy the evidence it reads
    /// (and if the import failed afterwards, the logs would be lost for good).
    /// `-u` pins the device we identified, in case several iPhones are plugged in.
    func extractCrashLogs(udid: String, to directory: URL) -> (success: Bool, output: String) {
        let result = ExternalTool.run(
            "idevicecrashreport",
            arguments: ["-u", udid, "-k", "-e", directory.path],
            timeout: nil,  // hundreds of logs can take minutes — never cut a copy midway
            // But a helper that went SILENT (a trust prompt left unanswered, a wedged USB
            // service) must not hold the loading state forever. It prints a line per copied log,
            // yet through a pipe stdio writes in blocks of several KB, so the lines come in bursts:
            // the limit is generous. `-k` keeps the phone's logs intact whatever happens.
            idleTimeout: 180
        )
        return (result.succeeded, result.output + result.error)
    }

    private typealias ProcessResult = ExternalTool.Result

    /// Short queries (idevice_id). The timeout keeps a wedged
    /// lockdown session (e.g. a "Trust this computer?" prompt left unanswered) from freezing polling.
    private func run(command: String, arguments: [String]) -> ProcessResult {
        ExternalTool.run(command, arguments: arguments, timeout: 20)
    }
}
