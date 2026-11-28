import Foundation
import Testing
@testable import iCrashDiag

// The probe is tested against a scripted `ToolRunner`: what each tool prints is the fabricated
// fixtures of `Fixtures/device/`. These tests prove the SEQUENCE (order, bounds, fallbacks,
// cancellation), not that a real iPhone answers like this.

/// What a call is about, read off its arguments.
private enum Route: Hashable, Sendable {
    case hostID, validate, pair, simple, root, disk, batteryDomain, findMy
    case ioreg(String), gasGauge, gestalt, other
}

private func route(_ tool: String, _ args: [String]) -> Route {
    switch tool {
    case "idevicepair":
        if args.contains("hostid") { return .hostID }
        return args.contains("validate") ? .validate : (args.contains("pair") ? .pair : .other)
    case "ideviceinfo":
        if args.contains("-s") { return .simple }
        if args.contains("com.apple.disk_usage") { return .disk }
        if args.contains("com.apple.mobile.battery") { return .batteryDomain }
        if args.contains("com.apple.fmip") { return .findMy }
        return args.contains("-q") ? .other : .root
    case "idevicediagnostics":
        if args.contains("ioregentry"), let name = args.last { return .ioreg(name) }
        if args.contains("GasGauge") { return .gasGauge }
        if args.contains("mobilegestalt") { return .gestalt }
        return .other
    default:
        return .other
    }
}

private func ok(_ text: String) -> ExternalTool.Result { ExternalTool.Result(exitCode: 0, output: text, error: "") }
private func fail(_ text: String, code: Int32 = 1) -> ExternalTool.Result { ExternalTool.Result(exitCode: code, output: text, error: "") }
private let timedOut = ExternalTool.Result(exitCode: ExternalTool.Result.timeoutCode, output: "", error: "")

private let udid = "00008130-0000000000000001"
private let validated = "SUCCESS: Validated pairing with device \(udid)\n"
private let notPaired = "ERROR: Device \(udid) is not paired with this host\n"
/// `idevicepair hostid` with a pair record on this Mac, and without one (`printf("%s", NULL)`).
private let hostID = "1A2B3C4D-0000-4000-8000-00000000F00D\n"
private let noRecord = "(null)\n"
private let ioregFailure = "ERROR: Unable to retrieve IORegistry from device.\n"

/// A response may depend on how many times that exact route was asked before (0-based).
private typealias Response = @Sendable (Int) -> ExternalTool.Result

private struct Script: Sendable {
    var responses: [Route: Response]

    /// A paired iOS 18 iPhone that answers everything, battery figures under BatteryData.
    static func paired(rootText: String = DeviceFixtures.text(DeviceFixtures.root)) -> Script {
        let disk = DeviceFixtures.text(DeviceFixtures.disk)
        let battery = DeviceFixtures.text(DeviceFixtures.batteryDomain)
        let fmip = DeviceFixtures.text(DeviceFixtures.fmip)
        let ioreg = DeviceFixtures.text(DeviceFixtures.ioregBatteryData)
        let simple = DeviceFixtures.text(DeviceFixtures.simple)
        let gasGauge = DeviceFixtures.text(DeviceFixtures.gasGauge)
        let gestalt = DeviceFixtures.text(DeviceFixtures.gestalt16)
        return Script(responses: [
            .hostID: { _ in ok(hostID) },
            .validate: { _ in ok(validated) },
            .simple: { _ in ok(simple) },
            .root: { _ in ok(rootText) },
            .disk: { _ in ok(disk) },
            .batteryDomain: { _ in ok(battery) },
            .findMy: { _ in ok(fmip) },
            .ioreg("AppleSmartBattery"): { _ in ok(ioreg) },
            .ioreg("AppleARMPMUCharger"): { _ in fail(ioregFailure) },
            .ioreg("AppleSmartBatteryPack"): { _ in fail(ioregFailure) },
            .gasGauge: { _ in ok(gasGauge) },
            .gestalt: { _ in ok(gestalt) },
        ])
    }

    func with(_ route: Route, _ response: @escaping Response) -> Script {
        var copy = self
        copy.responses[route] = response
        return copy
    }

    func with(_ route: Route, _ result: ExternalTool.Result) -> Script { with(route) { _ in result } }
}

private actor ScriptedRunner: ToolRunner {
    private let script: Script
    private let delay: Duration
    private(set) var calls: [[String]] = []
    private(set) var timeouts: [TimeInterval] = []
    private(set) var maxInFlight = 0
    private var inFlight = 0
    private var asked: [Route: Int] = [:]

    init(_ script: Script, delay: Duration = .zero) {
        self.script = script
        self.delay = delay
    }

    func run(_ tool: String, _ args: [String], timeout: TimeInterval) async -> ExternalTool.Result {
        let kind = route(tool, args)
        let nth = asked[kind, default: 0]
        asked[kind] = nth + 1
        calls.append([tool] + args)
        timeouts.append(timeout)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        if delay > .zero { try? await Task.sleep(for: delay) }
        inFlight -= 1
        guard let response = script.responses[kind] else {
            return fail("ERROR: unscripted call \(tool) \(args.joined(separator: " "))")
        }
        return response(nth)
    }

    func count(_ kind: Route) -> Int { calls.filter { route($0[0], Array($0.dropFirst())) == kind }.count }
    func called(_ kind: Route) -> Bool { calls.contains { route($0[0], Array($0.dropFirst())) == kind } }
    func firstCall() -> [String]? { calls.first }
}

/// Short intervals: nothing in these tests may wait for real-world delays.
private func fast(_ config: DeviceProbe.Configuration = .init()) -> DeviceProbe.Configuration {
    var c = config
    c.trustPolling = DeviceProbe.TrustPolling(interval: 0.01, ceiling: 5)
    return c
}

private func collect(_ probe: DeviceProbe) async -> [DeviceReport] {
    var reports: [DeviceReport] = []
    for await report in probe.probe(udid: udid, knowledgeBase: Fixtures.knowledgeBase) { reports.append(report) }
    return reports
}

@Suite("DeviceProbe (séquence sur outils scriptés, témoins FABRIQUÉS)")
struct DeviceProbeTests {

    // MARK: Paired

    @Test("paired: pair record, then validate, root next, then every group fills in; the last report is complete")
    func pairedFullSequence() async throws {
        let runner = ScriptedRunner(.paired())
        let reports = await collect(DeviceProbe(runner: runner, configuration: fast()))
        let last = try #require(reports.last)

        let calls = await runner.calls
        #expect(calls[0] == ["idevicepair", "-u", udid, "hostid"])
        #expect(calls[1] == ["idevicepair", "-u", udid, "validate"])
        #expect(calls[2] == ["ideviceinfo", "-u", udid, "-x"])
        #expect(calls.allSatisfy { $0.contains(udid) })
        #expect(await runner.called(.simple) == false)          // paired at once: no pre-pairing read

        #expect(last.pairing == .paired && last.isComplete)
        #expect(last.name == "iPhone de test" && last.modelName == "iPhone 15 Pro")
        #expect(last.osVersion == "18.1" && last.serialNumber == "FAKE00000001")
        #expect(last.storage.total == .read(256_000_000_000))
        #expect(last.storage.used == .estimated(106_000_000_000))
        #expect(last.battery.level == .read(83))
        #expect(last.battery.cycleCount == .read(87))
        #expect(last.battery.healthPercent == .estimated(97))
        #expect(last.battery.healthBasis == .fullChargeCapacity)
        #expect(last.battery.temperatureCelsius == .read(28.5))
        #expect(last.security.findMy == .read(true))
        #expect(last.security.passcodeProtected == .read(false))
        #expect(last.network.wifiMAC == .read("00:00:00:00:00:01"))
    }

    @Test("reports only get more complete: `loaded` never loses a group, the first one has none")
    func monotonicReports() async {
        let reports = await collect(DeviceProbe(runner: ScriptedRunner(.paired()), configuration: fast()))
        #expect(reports.count >= 3)
        #expect(reports[0].loaded.isEmpty && reports[0].pairing == .paired)
        for (earlier, later) in zip(reports, reports.dropFirst()) {
            #expect(earlier.loaded.isSubset(of: later.loaded))
        }
        #expect(reports.dropLast().allSatisfy { !$0.isComplete || $0 == reports.last })
    }

    @Test("iOS 18: the parts are `not exposed since 17.4` (not a spinner), the battery serial still fills the battery part, no gestalt call")
    func partsOnRecentIOS() async throws {
        let runner = ScriptedRunner(.paired())
        let last = try #require(await collect(DeviceProbe(runner: runner, configuration: fast())).last)
        #expect(await runner.called(.gestalt) == false)
        #expect(last.parts.display == .unavailable(.notExposed(sinceIOS: "17.4")))
        #expect(last.parts.camera == .unavailable(.notExposed(sinceIOS: "17.4")))
        #expect(last.parts.battery == .read("FAKEBATSERIAL0001"))
        #expect(last.parts.faceID == .unavailable(.notExposed(sinceIOS: "17.4")))
    }

    @Test("iOS 16: MobileGestalt is asked once with the part keys; serials read, the registry's battery serial wins")
    func partsOnOldIOS() async throws {
        let old = String(decoding: DeviceFixtures.rootEdited(["ProductVersion": "16.4"]), as: UTF8.self)
        let runner = ScriptedRunner(.paired(rootText: old))
        let last = try #require(await collect(DeviceProbe(runner: runner, configuration: fast())).last)
        #expect(await runner.count(.gestalt) == 1)
        let args = try #require(await runner.calls.first { $0.first == "idevicediagnostics" && $0.contains("mobilegestalt") })
        #expect(args.prefix(4) == ["idevicediagnostics", "-u", udid, "mobilegestalt"])
        #expect(args.contains("PanelSerialNumber") && args.contains("MLBSerialNumber"))
        #expect(last.parts.display == .read("FAKEPANEL000001"))
        #expect(last.parts.logicBoard == .read("FAKEMLB0000000001"))
        #expect(last.parts.battery == .read("FAKEBATSERIAL0001"))   // not overwritten by the gestalt's
        #expect(last.isComplete)
    }

    @Test("an iOS version that cannot be parsed makes the parts `not exposed`, with no version claimed")
    func partsOnUnknownVersion() async throws {
        let odd = String(decoding: DeviceFixtures.rootEdited(["ProductVersion": "beta"]), as: UTF8.self)
        let runner = ScriptedRunner(.paired(rootText: odd))
        let last = try #require(await collect(DeviceProbe(runner: runner, configuration: fast())).last)
        #expect(await runner.called(.gestalt) == false)
        #expect(last.parts.display == .unavailable(.notExposed(sinceIOS: nil)))
    }

    // MARK: Bounds

    @Test("at most three tool calls run at once after the root read, and three do run together")
    func boundedConcurrency() async {
        let runner = ScriptedRunner(.paired(), delay: .milliseconds(40))
        _ = await collect(DeviceProbe(runner: runner, configuration: fast()))
        #expect(await runner.maxInFlight == 3)

        var serial = fast()
        serial.maxConcurrency = 1
        let one = ScriptedRunner(.paired(), delay: .milliseconds(5))
        _ = await collect(DeviceProbe(runner: one, configuration: serial))
        #expect(await one.maxInFlight == 1)
    }

    @Test("every call is given at most the per-call timeout, and never more than the budget left")
    func timeoutsAreBounded() async {
        var config = fast()
        config.callTimeout = 8
        config.budget = 2
        let runner = ScriptedRunner(.paired())
        _ = await collect(DeviceProbe(runner: runner, configuration: config))
        let timeouts = await runner.timeouts
        #expect(timeouts[0] == 8 && timeouts[1] == 8)                 // hostid, validate: per-call only
        #expect(timeouts.dropFirst(2).allSatisfy { $0 <= 2.0 && $0 > 0 })
    }

    @Test("a budget already spent: no tool is started for the root, the report says `timed out`")
    func budgetSpent() async throws {
        var config = fast()
        config.budget = 0
        let runner = ScriptedRunner(.paired())
        let last = try #require(await collect(DeviceProbe(runner: runner, configuration: config)).last)
        #expect(await runner.called(.root) == false)
        #expect(last.identity.name == .unavailable(.failed("timed out")))
        #expect(last.isComplete)
    }

    @Test("a budget that runs out mid-way: later calls are not started, their values say `timed out`")
    func budgetRunsOut() async throws {
        var config = fast()
        config.budget = 0.35
        let runner = ScriptedRunner(.paired(), delay: .milliseconds(200))
        let reports = await collect(DeviceProbe(runner: runner, configuration: config))
        let last = try #require(reports.last)
        #expect(await runner.called(.findMy) == false)
        #expect(last.security.findMy == .unavailable(.failed("timed out")))
    }

    // MARK: Failures stay local

    @Test("one failing domain does not take the others down")
    func failingDomain() async throws {
        let script = Script.paired().with(.disk, fail("ERROR: Could not start service com.apple.disk_usage"))
        let last = try #require(await collect(DeviceProbe(runner: ScriptedRunner(script), configuration: fast())).last)
        #expect(last.storage.total == .unavailable(.failed("ERROR: Could not start service com.apple.disk_usage")))
        #expect(last.battery.level == .read(83))
        #expect(last.isComplete)
    }

    @Test("a tool that times out is `timed out`, not a hang")
    func timeoutResult() async throws {
        let script = Script.paired().with(.batteryDomain, timedOut)
        let last = try #require(await collect(DeviceProbe(runner: ScriptedRunner(script), configuration: fast())).last)
        #expect(last.battery.level == .unavailable(.failed("timed out")))
        #expect(last.storage.total == .read(256_000_000_000))
    }

    @Test("a locked iPhone: a failing session call is attributed to the lock, not to a mystery")
    func lockedDevice() async throws {
        let locked = String(decoding: DeviceFixtures.rootEdited(["PasswordProtected": true]), as: UTF8.self)
        let script = Script.paired(rootText: locked).with(.disk, fail("ERROR: Could not start service"))
        let last = try #require(await collect(DeviceProbe(runner: ScriptedRunner(script), configuration: fast())).last)
        #expect(last.security.passcodeProtected == .read(true))
        #expect(last.storage.total == .unavailable(.lockedDevice))
    }

    @Test("a corrupted root output: everything says so, no further call, no crash")
    func corruptRoot() async throws {
        let runner = ScriptedRunner(.paired().with(.root, ok("<?xml version=\"1.0\"?><plist><dict><key>Device")))
        let last = try #require(await collect(DeviceProbe(runner: runner, configuration: fast())).last)
        #expect(last.identity.name == .unavailable(.failed("unreadable plist output")))
        #expect(last.isComplete && last.pairing == .paired)
        #expect(await runner.called(.disk) == false)
    }

    @Test("a root read refused for the passcode: the pairing state says locked")
    func rootRefusedLocked() async throws {
        let runner = ScriptedRunner(.paired().with(.root, fail("ERROR: Could not connect to lockdownd: Password protected (-17)")))
        let last = try #require(await collect(DeviceProbe(runner: runner, configuration: fast())).last)
        #expect(last.pairing == .locked)
        #expect(last.identity.name == .unavailable(.lockedDevice))
    }

    // MARK: Battery chain

    @Test("the registry entries are tried in order and the chain stops at the first usable one, no GasGauge needed")
    func registryChainStopsAtFirstSuccess() async throws {
        let script = Script.paired()
            .with(.ioreg("AppleSmartBattery"), fail(ioregFailure))
            .with(.ioreg("AppleARMPMUCharger"), ok(DeviceFixtures.text(DeviceFixtures.ioregRoot)))
        let runner = ScriptedRunner(script)
        let last = try #require(await collect(DeviceProbe(runner: runner, configuration: fast())).last)
        #expect(await runner.called(.ioreg("AppleSmartBattery")))
        #expect(await runner.called(.ioreg("AppleARMPMUCharger")))
        #expect(await runner.called(.ioreg("AppleSmartBatteryPack")) == false)
        #expect(await runner.called(.gasGauge) == false)
        #expect(last.battery.cycleCount == .read(312))
        #expect(last.battery.healthPercent == .estimated(90))
        #expect(last.battery.healthBasis == .nominalChargeCapacity)
    }

    @Test("no registry entry answers: GasGauge fills what it can, and it is asked once")
    func gasGaugeFallback() async throws {
        let script = Script.paired().with(.ioreg("AppleSmartBattery"), fail(ioregFailure))
        let runner = ScriptedRunner(script)
        let last = try #require(await collect(DeviceProbe(runner: runner, configuration: fast())).last)
        #expect(await runner.count(.gasGauge) == 1)
        #expect(last.battery.cycleCount == .read(150))
        #expect(last.battery.designCapacity == .read(1960))
        #expect(last.battery.healthPercent == .estimated(92))     // 1801 / 1960
        #expect(last.battery.healthBasis == .fullChargeCapacity)
    }

    @Test("an entry answering with a foreign registry node (no battery key) counts as not answering")
    func foreignEntryIsSkipped() async throws {
        let foreign = ok(String(decoding: DeviceFixtures.plist(["IORegistry": ["IOClass": "AppleFoo"]]), as: UTF8.self))
        let script = Script.paired()
            .with(.ioreg("AppleSmartBattery"), foreign)
            .with(.ioreg("AppleARMPMUCharger"), ok(DeviceFixtures.text(DeviceFixtures.ioregRoot)))
        let runner = ScriptedRunner(script)
        let last = try #require(await collect(DeviceProbe(runner: runner, configuration: fast())).last)
        #expect(await runner.called(.ioreg("AppleARMPMUCharger")))
        #expect(last.battery.cycleCount == .read(312))
    }

    @Test("every battery source fails: the battery fields are unavailable with a reason, the rest is intact")
    func noBatterySource() async throws {
        let script = Script.paired().with(.ioreg("AppleSmartBattery"), fail(ioregFailure)).with(.gasGauge, fail("ERROR: no gauge"))
        let last = try #require(await collect(DeviceProbe(runner: ScriptedRunner(script), configuration: fast())).last)
        #expect(!last.battery.cycleCount.isAvailable && !last.battery.healthPercent.isAvailable)
        #expect(last.battery.level == .read(83))                 // the lockdown domain still answers
        #expect(last.isComplete)
    }

    // MARK: Not paired

    @Test("not paired, single pass: one report, the pre-pairing keys read with -s, nothing asks for a session")
    func unpairedSinglePass() async throws {
        var config = fast()
        config.trustPolling = nil
        let runner = ScriptedRunner(.paired().with(.validate, fail(notPaired)))
        let reports = await collect(DeviceProbe(runner: runner, configuration: config))
        #expect(reports.count == 1)
        let report = try #require(reports.first)
        #expect(report.pairing == .needsTrust)
        #expect(report.name == "iPhone de test" && report.modelName == "iPhone 15 Pro")
        #expect(report.identity.serialNumber == .unavailable(.notPaired))
        #expect(report.storage.total == .unavailable(.notPaired))
        #expect(report.isComplete)

        let calls = await runner.calls
        #expect(calls.count == 3)
        #expect(calls[2] == ["ideviceinfo", "-u", udid, "-s", "-x"])
        // Never an `ideviceinfo` without -s while unpaired: it would pop the trust dialog.
        #expect(calls.filter { $0.first == "ideviceinfo" }.allSatisfy { $0.contains("-s") })
    }

    @Test("no pair record on this Mac: `validate` is never run, so the phone is never asked to trust")
    func noPairRecordNeverValidates() async throws {
        let runner = ScriptedRunner(.paired().with(.hostID, ok(noRecord)))
        let reports = await collect(DeviceProbe(runner: runner, configuration: fast()))
        #expect(reports.last?.pairing == .needsTrust)
        // `validate` would open a handshake, and the handshake PAIRS when there is no record.
        #expect(await runner.called(.validate) == false)
        #expect(await runner.called(.pair) == false)
        #expect(await runner.count(.hostID) >= 2)                    // the poll looks the record up again
        #expect(await runner.called(.root) == false)
    }

    @Test("a record appears (the technician tapped Trust): validate runs then, and the read follows")
    func recordAppearsThenValidates() async throws {
        let script = Script.paired().with(.hostID) { nth in nth < 2 ? ok(noRecord) : ok(hostID) }
        let runner = ScriptedRunner(script)
        let reports = await collect(DeviceProbe(runner: runner, configuration: fast()))
        #expect(reports.first?.pairing == .needsTrust)
        #expect(reports.last?.pairing == .paired && reports.last?.isComplete == true)
        #expect(await runner.count(.validate) == 1)
    }

    @Test("the pair record reading itself fails: its state is reported, `validate` is not tried")
    func pairRecordUnreadable() async throws {
        var config = fast()
        config.trustPolling = nil
        let runner = ScriptedRunner(.paired().with(.hostID, fail("No device found with udid \(udid).\n")))
        let report = try #require(await collect(DeviceProbe(runner: runner, configuration: config)).last)
        #expect(report.pairing == .failed("No device found with udid \(udid)."))
        #expect(await runner.called(.validate) == false)
    }

    @Test("hostid output: a HostID UUID is a record, \"(null)\" or nothing is none")
    func classifyPairRecord() {
        #expect(DeviceProbe.classifyPairRecord(ok(hostID)) == .present)
        #expect(DeviceProbe.classifyPairRecord(ok(noRecord)) == .absent)
        #expect(DeviceProbe.classifyPairRecord(ok("")) == .absent)
        // A UUID inside a message is not a record: only a line that IS the HostID counts, since a
        // wrong `.present` leads to `validate`, the call that can pair.
        #expect(DeviceProbe.classifyPairRecord(ok("ERROR: no record for \(udid) (host 1A2B3C4D-0000-4000-8000-00000000F00D)\n")) == .absent)
        #expect(DeviceProbe.classifyPairRecord(ok("note\n\(hostID)")) == .present)                  // its own line, after another
        #expect(DeviceProbe.classifyPairRecord(ok("  1A2B3C4D-0000-4000-8000-00000000F00D \r\n")) == .present)
    }

    @Test("a passcode-locked, unpaired iPhone is reported as locked")
    func lockedAtPairing() async throws {
        var config = fast()
        config.trustPolling = nil
        let message = "ERROR: Could not validate with device \(udid) because a passcode is set. Please enter the passcode on the device and retry.\n"
        let report = try #require(await collect(DeviceProbe(runner: ScriptedRunner(.paired().with(.validate, fail(message))), configuration: config)).last)
        #expect(report.pairing == .locked)
        #expect(report.storage.total == .unavailable(.lockedDevice))
    }

    @Test("the technician taps Trust: polling picks it up, the identity read before pairing is kept, the rest follows")
    func trustPolling() async throws {
        let script = Script.paired().with(.validate) { nth in nth < 2 ? fail(notPaired) : ok(validated) }
        let runner = ScriptedRunner(script)
        let reports = await collect(DeviceProbe(runner: runner, configuration: fast()))

        #expect(reports.first?.pairing == .needsTrust)
        let paired = try #require(reports.first { $0.pairing == .paired })
        #expect(paired.name == "iPhone de test")                    // carried over from the -s read, before the root answers
        let last = try #require(reports.last)
        #expect(last.isComplete && last.serialNumber == "FAKE00000001")
        #expect(await runner.count(.validate) == 3)
        #expect(await runner.count(.simple) == 1)                    // read once, not at every poll
        #expect(reports.filter { $0.pairing == .needsTrust }.count == 1)   // an unchanged state is not re-emitted
    }

    @Test("nobody taps Trust: the probe gives up at the ceiling and the last report says `needs trust`")
    func trustPollingCeiling() async throws {
        var config = fast()
        config.trustPolling = DeviceProbe.TrustPolling(interval: 0.01, ceiling: 0.08)
        let runner = ScriptedRunner(.paired().with(.validate, fail(notPaired)))
        let reports = await collect(DeviceProbe(runner: runner, configuration: config))
        #expect(reports.last?.pairing == .needsTrust)
        #expect(await runner.called(.root) == false)
        #expect(await runner.count(.validate) >= 2)
    }

    @Test("an idevicepair that is missing from the bundle is reported once, without polling")
    func toolMissing() async throws {
        let missing = ExternalTool.Result(exitCode: ExternalTool.Result.launchFailureCode, output: "",
                                          error: "idevicepair not found (searched: /x/Helpers)")
        let runner = ScriptedRunner(.paired().with(.validate, missing))
        let reports = await collect(DeviceProbe(runner: runner, configuration: fast()))
        #expect(await runner.count(.validate) == 1)
        let report = try #require(reports.last)
        #expect(report.pairing == .failed("idevicepair not found (searched: /x/Helpers)"))
    }

    // MARK: Cancellation

    @Test("leaving the stream cancels the probe: no domain call is started afterwards")
    func cancellationStopsCalls() async throws {
        let runner = ScriptedRunner(.paired(), delay: .milliseconds(100))
        let probe = DeviceProbe(runner: runner, configuration: fast())
        for await _ in probe.probe(udid: udid, knowledgeBase: Fixtures.knowledgeBase) { break }
        // Counted AT the break, not against a fixed count: when the consumer reaches its break is
        // the scheduler's business — under a machine load of 30-50 the probe was already in its
        // domain calls, and the old `calls.count <= 3` went red with nothing wrong (2026-11-24 and
        // 2026-11-28). What must hold whatever the load: once the stream is left, at most the one
        // call whose start raced the cancellation, and then nothing more.
        let atBreak = await runner.calls.count
        try await Task.sleep(for: .milliseconds(500))
        let settled = await runner.calls.count
        try await Task.sleep(for: .milliseconds(300))
        let later = await runner.calls.count
        #expect(settled - atBreak <= 1)
        #expect(later == settled)                                    // stopped, not merely slow
    }

    @Test("cancelling the consuming task stops the pairing poll")
    func cancellationStopsPolling() async throws {
        var config = fast()
        config.trustPolling = DeviceProbe.TrustPolling(interval: 10, ceiling: 100)
        let runner = ScriptedRunner(.paired().with(.validate, fail(notPaired)))
        let probe = DeviceProbe(runner: runner, configuration: config)
        let consumer = Task {
            for await _ in probe.probe(udid: udid, knowledgeBase: Fixtures.knowledgeBase) {}
        }
        try await Task.sleep(for: .milliseconds(150))
        consumer.cancel()
        await consumer.value
        try await Task.sleep(for: .milliseconds(100))
        #expect(await runner.count(.validate) == 1)
    }

    // MARK: Public helpers

    @Test("validatePairing and pair talk to idevicepair with the UDID; pair gives the dialog time")
    func pairingHelpers() async {
        let runner = ScriptedRunner(.paired().with(.pair, fail("ERROR: Please accept the trust dialog on the screen of device \(udid), then attempt to pair again.\n")))
        let probe = DeviceProbe(runner: runner, configuration: fast())
        #expect(await probe.validatePairing(udid: udid) == .paired)
        #expect(await probe.pair(udid: udid) == .needsTrust)
        #expect(await runner.calls == [["idevicepair", "-u", udid, "hostid"], ["idevicepair", "-u", udid, "validate"],
                                       ["idevicepair", "-u", udid, "pair"]])
        #expect(await runner.timeouts[2] >= 15)
    }

    @Test("the probe never asks for a PhoneNumber or any key by name: only domains, the root and the registry")
    func noPrivateKeyRequested() async {
        let runner = ScriptedRunner(.paired())
        _ = await collect(DeviceProbe(runner: runner, configuration: fast()))
        let joined = await runner.calls.flatMap { $0 }.joined(separator: " ")
        #expect(!joined.contains("PhoneNumber") && !joined.contains("UniqueChipID") && !joined.contains("-k"))
    }
}
