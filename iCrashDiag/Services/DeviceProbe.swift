import Foundation

// Reads an iPhone through the libimobiledevice tools embedded in the app (`Contents/Helpers`,
// resolved by `ExternalTool`), and turns what they print into a `DeviceReport`.
//
// WHY the CLI tools and not the C library or pymobiledevice3:
//   - the app already ships and signs these binaries, `ExternalTool` finds them, and a tool
//     that hangs is killed by its timeout without taking the app down (a C call in-process
//     would freeze it, notably on an unanswered "Trust this computer?" dialog);
//   - linking libimobiledevice would add a second copy of the library to keep in sync;
//   - pymobiledevice3 needs a Python interpreter in the bundle (rejected in the BRIEF).
// The price: one process per question, so the sequence below is ordered and bounded.
//
// NOTHING here is proven on a real iPhone (none was plugged in when this was written): every
// plist key is taken from libimobiledevice sources, pymobiledevice3 and community lists, and the
// test fixtures are fabricated from them. See `DeviceReportParser` for each assumed key.

// MARK: - Runner

/// How a tool is launched. Injected so the sequence can be tested without a phone.
protocol ToolRunner: Sendable {
    func run(_ tool: String, _ args: [String], timeout: TimeInterval) async -> ExternalTool.Result
}

/// The real runner: `ExternalTool.run` is blocking, so it goes to a detached task.
///
/// Known limit: cancelling the calling task does not kill a process already started (it ends by
/// its own `timeout`, at most `DeviceProbe.Configuration.callTimeout` seconds). The probe checks
/// for cancellation between steps. A runner that terminates the process on cancel would be a
/// drop-in replacement for this one.
struct ProcessToolRunner: ToolRunner {
    func run(_ tool: String, _ args: [String], timeout: TimeInterval) async -> ExternalTool.Result {
        await Task.detached(priority: .userInitiated) {
            ExternalTool.run(tool, arguments: args, timeout: timeout)
        }.value
    }
}

// MARK: - Probe

struct DeviceProbe: Sendable {

    struct TrustPolling: Sendable, Equatable {
        /// Seconds between two `idevicepair validate` while the device is not paired.
        var interval: TimeInterval = 2.5
        /// Seconds after which the probe gives up waiting for the technician to tap "Trust".
        var ceiling: TimeInterval = 120
    }

    struct Configuration: Sendable, Equatable {
        /// Per tool call. A wedged lockdown session must not hold the page.
        var callTimeout: TimeInterval = 8
        /// Whole paired sequence (everything after pairing is validated).
        var budget: TimeInterval = 25
        /// Parallel tool calls after the root read.
        var maxConcurrency = 3
        /// nil = a single pass: report the pairing state and stop if the device is not paired.
        var trustPolling: TrustPolling? = TrustPolling()
        /// IORegistry entries tried in order for the battery gauge; the first that answers with
        /// battery keys wins. `ioregentry` only takes a NAME (the CLI sends an empty class), so
        /// these are registry entry names, not classes such as `IOPMPowerSource`.
        var batteryRegistryEntries = ["AppleSmartBattery", "AppleARMPMUCharger", "AppleSmartBatteryPack"]
    }

    let runner: any ToolRunner
    let configuration: Configuration

    init(runner: any ToolRunner = ProcessToolRunner(), configuration: Configuration = Configuration()) {
        self.runner = runner
        self.configuration = configuration
    }

    // MARK: Public API

    /// Reports of one device, more and more complete; the stream ends when the sequence is done
    /// (or the pairing wait gave up). Terminating the stream (leaving the loop, cancelling the
    /// consuming task) cancels the probe at its next step.
    ///
    /// Order, and WHY:
    ///   1. `validatePairing`: the pair record first, `validate` only when there is one, so the
    ///      phone's trust dialog is never triggered. `ideviceinfo` without `-s` auto-pairs, i.e.
    ///      it WOULD pop the dialog on a customer's phone at every probe.
    ///   2. Not paired: `ideviceinfo -s` (simple connection, no pairing, no session) for the few
    ///      keys lockdown serves before pairing, then re-validate every `trustPolling.interval`.
    ///   3. Paired: the lockdown root first (identity within a second), then, three at a time:
    ///      disk usage, battery domain, Find My, battery gauge via `idevicediagnostics`.
    func probe(udid: String, knowledgeBase: KnowledgeBase) -> AsyncStream<DeviceReport> {
        AsyncStream { continuation in
            let task = Task(priority: .userInitiated) {
                await self.execute(udid: udid, knowledgeBase: knowledgeBase) { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The pairing state, WITHOUT ever pairing; for a caller that polls by itself.
    ///
    /// WHY two calls: `idevicepair validate` alone is not safe. In libimobiledevice 1.4.0 it opens
    /// a handshake session (`lockdownd_client_new_with_handshake`), and that handshake calls
    /// `lockdownd_pair` when the Mac holds no pair record for the UDID: it would pop "Trust This
    /// Computer?" on a customer's phone, and again at every poll. So the record is looked up first
    /// with `idevicepair hostid` (usbmuxd's ReadPairRecord: the phone is not asked); only an
    /// existing record is validated, and with one the handshake never pairs (iOS 7 and later).
    /// Found by the Codex review of 2026-11-23, checked against the 1.4.0 sources.
    func validatePairing(udid: String) async -> PairingState {
        let record = await runner.run("idevicepair", ["-u", udid, "hostid"], timeout: configuration.callTimeout)
        switch Self.classifyPairRecord(record) {
        case .absent:
            return .needsTrust
        case .unreadable(let state):
            return state
        case .present:
            let result = await runner.run("idevicepair", ["-u", udid, "validate"], timeout: configuration.callTimeout)
            return Self.classifyPairing(result)
        }
    }

    enum PairRecord: Equatable, Sendable {
        case present
        case absent
        /// The lookup itself failed (tool missing, timeout, device gone): its state, never a pairing.
        case unreadable(PairingState)
    }

    /// `idevicepair hostid` prints the record's HostID (a UUID) or "(null)" when this Mac holds no
    /// record for the device.
    ///
    /// WHY a whole line: a UUID in the middle of a message (an error naming the device, a debug
    /// line) is not a record, and a wrong `.present` leads to `validate`, the call that can pair.
    static func classifyPairRecord(_ result: ExternalTool.Result) -> PairRecord {
        guard result.succeeded else { return .unreadable(classifyPairing(result)) }
        let uuid = #"(?m)^[ \t]*[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}[ \t\r]*$"#
        return result.output.range(of: uuid, options: .regularExpression) != nil ? .present : .absent
    }

    /// The "Faire confiance" button: `idevicepair pair`. Never called by the probe itself. The
    /// phone shows its dialog; the answer is `.needsTrust` until the technician taps "Trust".
    func pair(udid: String) async -> PairingState {
        let result = await runner.run("idevicepair", ["-u", udid, "pair"], timeout: max(configuration.callTimeout, 15))
        return Self.classifyPairing(result)
    }

    // MARK: Pure classification

    /// Maps `idevicepair validate|pair` to a state. Messages checked against the strings of
    /// libimobiledevice 1.4.0's `idevicepair` (Homebrew, 2026-11-23); both stdout and stderr are
    /// read because the tool prints errors on either.
    static func classifyPairing(_ result: ExternalTool.Result) -> PairingState {
        if result.exitCode == ExternalTool.Result.launchFailureCode {
            return .failed(summary(of: result))
        }
        if result.exitCode == ExternalTool.Result.timeoutCode {
            return .failed("idevicepair timed out")
        }
        if result.succeeded { return .paired }
        let text = (result.output + "\n" + result.error).lowercased()
        if text.contains("passcode") || text.contains("locked") { return .locked }
        if text.contains("not paired") || text.contains("trust dialog") || text.contains("denied") {
            return .needsTrust
        }
        return .failed(summary(of: result))
    }

    /// Why a tool call that needed a session failed, as a `Provenance.Reason`.
    /// `deviceLocked`: lockdown said `PasswordProtected` earlier — then any non-timeout failure
    /// is most probably the lock.
    static func failureReason(for result: ExternalTool.Result, deviceLocked: Bool = false) -> Provenance.Reason {
        let text = (result.output + "\n" + result.error).lowercased()
        if text.contains("passcode") || text.contains("locked") || text.contains("password protected") {
            return .lockedDevice
        }
        if text.contains("not paired") || text.contains("trust dialog") || text.contains("invalid host")
            || text.contains("pairing dialog") {
            return .notPaired
        }
        if result.exitCode == ExternalTool.Result.timeoutCode { return .failed("timed out") }
        if deviceLocked && result.exitCode != ExternalTool.Result.launchFailureCode { return .lockedDevice }
        return .failed(summary(of: result))
    }

    /// First meaningful line of a tool's output, for a message a technician can read.
    static func summary(of result: ExternalTool.Result) -> String {
        let text = result.error + "\n" + result.output
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return String((line ?? "exit code \(result.exitCode)").prefix(160))
    }

    /// True when `version` ("17.3.1") is strictly older than `major.minor`; nil if unparsable.
    static func version(_ version: String, isBefore major: Int, _ minor: Int) -> Bool? {
        let numbers = version.split(separator: ".").compactMap { Int($0) }
        guard let first = numbers.first else { return nil }
        let second = numbers.count > 1 ? numbers[1] : 0
        return (first, second) < (major, minor)
    }

    // MARK: Sequence

    private enum Step: Sendable, Hashable {
        case batteryRegistry, diskUsage, batteryDomain, findMy, mobileGestalt
    }

    private enum Outcome: Sendable {
        case registry(DeviceReportParser.BatteryRegistryReading)
        case disk(DeviceReport.Storage)
        case batteryDomain(DeviceReportParser.BatteryDomainReading)
        case findMy(DeviceValue<Bool>)
        case gestalt(DeviceReport.Parts)
    }

    private func execute(udid: String, knowledgeBase: KnowledgeBase, emit: (DeviceReport) -> Void) async {
        let clock = ContinuousClock()

        // 1-2. Pairing, polled while the technician answers the phone's dialog.
        var pairing = await validatePairing(udid: udid)
        let waitEnd = clock.now.advanced(by: .seconds(configuration.trustPolling?.ceiling ?? 0))
        var lastEmitted: PairingState?
        var simple: DeviceReportParser.RootReading?
        while pairing != .paired {
            if Task.isCancelled { return }
            if pairing != lastEmitted {
                if simple == nil {
                    simple = await readSimple(udid: udid, pairing: pairing, knowledgeBase: knowledgeBase)
                }
                emit(Self.unpairedReport(udid: udid, pairing: pairing, simple: simple))
                lastEmitted = pairing
            }
            guard let polling = configuration.trustPolling,
                  !Self.isToolMissing(pairing),
                  clock.now < waitEnd else { return }
            do { try await Task.sleep(for: .seconds(polling.interval)) } catch { return }
            pairing = await validatePairing(udid: udid)
        }
        if Task.isCancelled { return }

        // 3. Paired.
        let deadline = clock.now.advanced(by: .seconds(configuration.budget))
        var report = DeviceReport.pending(udid: udid)
        report.pairing = .paired
        if let simple, simple.isReadable { report.identity = simple.identity }
        emit(report)
        if Task.isCancelled { return }

        let rootResult = await call("ideviceinfo", ["-u", udid, "-x"], deadline: deadline)
        if Task.isCancelled { return }
        let root = DeviceReportParser.parseRoot(Data(rootResult.output.utf8), knowledgeBase: knowledgeBase)
        guard rootResult.succeeded, root.isReadable else {
            // The root is the gate: without it every other call would fail the same way.
            let reason = rootResult.succeeded
                ? Provenance.Reason.failed("unreadable plist output")
                : Self.failureReason(for: rootResult)
            report = Self.everythingUnavailable(udid: udid, pairing: reason == .lockedDevice ? .locked : .paired, reason: reason)
            emit(report)
            return
        }
        report.identity = root.identity
        report.network = root.network
        report.security.activationState = root.activationState
        report.security.passcodeProtected = root.passcodeProtected
        report.loaded.formUnion([.identity, .network])

        let deviceLocked = root.passcodeProtected.value == true
        var steps: [Step] = [.batteryRegistry, .diskUsage, .batteryDomain, .findMy]
        // Component serials: only worth a call on an iOS that may still answer MobileGestalt.
        // On a later iOS the parts are KNOWN to be unreadable, which is not "not read yet":
        // say so now instead of leaving the placeholder (the page would show a spinner forever).
        switch root.identity.osVersion.value.flatMap({ Self.version($0, isBefore: 17, 4) }) {
        case true?: steps.append(.mobileGestalt)
        case false?: report.parts = .notExposedSince174
        case nil: report.parts = .unavailable(.notExposed(sinceIOS: nil))
        }
        emit(report)
        var remaining = Set(steps)

        await withTaskGroup(of: (Step, Outcome).self) { group in
            var queue = steps[...]
            func launchNext(_ group: inout TaskGroup<(Step, Outcome)>) {
                guard !Task.isCancelled, let step = queue.popFirst() else { return }
                group.addTask { (step, await self.run(step, udid: udid, deadline: deadline, deviceLocked: deviceLocked)) }
            }
            for _ in 0..<max(1, configuration.maxConcurrency) { launchNext(&group) }
            while let (step, outcome) = await group.next() {
                if Task.isCancelled { group.cancelAll(); return }
                remaining.remove(step)
                Self.apply(outcome, to: &report)
                Self.refreshLoaded(&report, remaining: remaining)
                emit(report)
                launchNext(&group)
            }
        }
    }

    /// Pre-pairing read: what lockdown serves without a session.
    private func readSimple(udid: String, pairing: PairingState, knowledgeBase: KnowledgeBase) async -> DeviceReportParser.RootReading {
        let result = await runner.run("ideviceinfo", ["-u", udid, "-s", "-x"], timeout: configuration.callTimeout)
        let absent = Self.unavailableReason(for: pairing)
        guard result.succeeded else {
            return DeviceReportParser.RootReading.unreadable(Self.failureReason(for: result))
        }
        return DeviceReportParser.parseRoot(Data(result.output.utf8), knowledgeBase: knowledgeBase, absent: absent)
    }

    private func run(_ step: Step, udid: String, deadline: ContinuousClock.Instant, deviceLocked: Bool) async -> Outcome {
        switch step {
        case .diskUsage:
            let r = await call("ideviceinfo", ["-u", udid, "-q", "com.apple.disk_usage", "-x"], deadline: deadline)
            guard r.succeeded else { return .disk(.unavailable(Self.failureReason(for: r, deviceLocked: deviceLocked))) }
            return .disk(DeviceReportParser.parseDiskUsage(Data(r.output.utf8)))

        case .batteryDomain:
            let r = await call("ideviceinfo", ["-u", udid, "-q", "com.apple.mobile.battery", "-x"], deadline: deadline)
            guard r.succeeded else {
                return .batteryDomain(.unavailable(Self.failureReason(for: r, deviceLocked: deviceLocked)))
            }
            return .batteryDomain(DeviceReportParser.parseBatteryDomain(Data(r.output.utf8)))

        case .findMy:
            let r = await call("ideviceinfo", ["-u", udid, "-q", "com.apple.fmip", "-x"], deadline: deadline)
            guard r.succeeded else { return .findMy(.unavailable(Self.failureReason(for: r, deviceLocked: deviceLocked))) }
            return .findMy(DeviceReportParser.parseFindMy(Data(r.output.utf8)))

        case .batteryRegistry:
            return .registry(await readBatteryRegistry(udid: udid, deadline: deadline, deviceLocked: deviceLocked))

        case .mobileGestalt:
            let keys = DeviceReportParser.gestaltKeys.map(\.key)
            let r = await call("idevicediagnostics", ["-u", udid, "mobilegestalt"] + keys, deadline: deadline)
            guard r.succeeded else { return .gestalt(.unavailable(Self.failureReason(for: r, deviceLocked: deviceLocked))) }
            return .gestalt(DeviceReportParser.parseMobileGestalt(Data(r.output.utf8)))
        }
    }

    /// Battery gauge: the registry entries in order (stop at the first that answers with
    /// battery keys), then `diagnostics GasGauge` only for what is still missing.
    private func readBatteryRegistry(udid: String, deadline: ContinuousClock.Instant, deviceLocked: Bool)
        async -> DeviceReportParser.BatteryRegistryReading {
        var reading = DeviceReportParser.BatteryRegistryReading.unavailable(.failed("no battery registry entry answered"))
        var lastFailure: Provenance.Reason?

        for entry in configuration.batteryRegistryEntries {
            if Task.isCancelled { return reading }
            let r = await call("idevicediagnostics", ["-u", udid, "ioregentry", entry], deadline: deadline)
            guard r.succeeded else {
                lastFailure = Self.failureReason(for: r, deviceLocked: deviceLocked)
                continue
            }
            let parsed = DeviceReportParser.parseBatteryRegistry(Data(r.output.utf8))
            if parsed.isUsable { reading = parsed; lastFailure = nil; break }
        }
        if !reading.isUsable, let lastFailure { reading = .unavailable(lastFailure) }

        let needsGauge = !reading.cycleCount.isAvailable || !reading.designCapacity.isAvailable
            || (!reading.nominalChargeCapacity.isAvailable && !reading.fullChargeCapacity.isAvailable)
        if needsGauge, !Task.isCancelled {
            let r = await call("idevicediagnostics", ["-u", udid, "diagnostics", "GasGauge"], deadline: deadline)
            if r.succeeded {
                reading.fillGaps(from: DeviceReportParser.parseGasGauge(Data(r.output.utf8)))
            } else if !reading.isUsable {
                reading = .unavailable(Self.failureReason(for: r, deviceLocked: deviceLocked))
            }
        }
        return reading
    }

    /// One tool call bounded by both the per-call timeout and what is left of the global budget.
    private func call(_ tool: String, _ args: [String], deadline: ContinuousClock.Instant) async -> ExternalTool.Result {
        let left = ContinuousClock.now.duration(to: deadline)
        let seconds = Double(left.components.seconds) + Double(left.components.attoseconds) / 1e18
        guard seconds > 0.05 else {
            return ExternalTool.Result(exitCode: ExternalTool.Result.timeoutCode, output: "", error: "probe budget exhausted")
        }
        return await runner.run(tool, args, timeout: min(configuration.callTimeout, seconds))
    }

    // MARK: Folding results into the report (pure)

    private static func apply(_ outcome: Outcome, to report: inout DeviceReport) {
        switch outcome {
        case .disk(let storage):
            report.storage = storage
        case .batteryDomain(let reading):
            report.battery.level = reading.level
            report.battery.isCharging = reading.isCharging
        case .findMy(let value):
            report.security.findMy = value
        case .registry(let reading):
            report.battery.cycleCount = reading.cycleCount
            report.battery.designCapacity = reading.designCapacity
            report.battery.nominalChargeCapacity = reading.nominalChargeCapacity
            report.battery.fullChargeCapacity = reading.fullChargeCapacity
            report.battery.temperatureCelsius = reading.temperatureCelsius
            report.battery.voltageMillivolts = reading.voltageMillivolts
            report.battery.serialNumber = reading.serialNumber
            let health = DeviceReportParser.estimateHealth(
                design: reading.designCapacity, nominal: reading.nominalChargeCapacity, full: reading.fullChargeCapacity
            )
            report.battery.healthPercent = health.percent
            report.battery.healthBasis = health.basis
            // A readable battery serial is also the battery's part serial.
            if reading.serialNumber.isAvailable { report.parts.battery = reading.serialNumber }
        case .gestalt(let parts):
            // A part already read (the battery serial of the registry) is kept. Every other part
            // takes the gestalt's answer, reason included: this step only runs on an iOS older
            // than 17.4, where "not exposed since 17.4" would be false.
            let all: [WritableKeyPath<DeviceReport.Parts, DeviceValue<String>>] =
                [\.display, \.camera, \.faceID, \.logicBoard, \.battery]
            for part in all where !report.parts[keyPath: part].isAvailable {
                report.parts[keyPath: part] = parts[keyPath: part]
            }
        }
    }

    private static func refreshLoaded(_ report: inout DeviceReport, remaining: Set<Step>) {
        func done(_ steps: Step...) -> Bool { steps.allSatisfy { !remaining.contains($0) } }
        if done(.diskUsage) { report.loaded.insert(.storage) }
        if done(.batteryRegistry, .batteryDomain) { report.loaded.insert(.battery) }
        if done(.findMy) { report.loaded.insert(.security) }
        if done(.batteryRegistry, .mobileGestalt) { report.loaded.insert(.parts) }
    }

    private static func isToolMissing(_ pairing: PairingState) -> Bool {
        if case .failed(let message) = pairing { return message.contains("not found (searched") }
        return false
    }

    static func unavailableReason(for pairing: PairingState) -> Provenance.Reason {
        switch pairing {
        case .needsTrust: return .notPaired
        case .locked: return .lockedDevice
        case .failed(let message): return .failed(message)
        case .checking, .paired: return .failed(DeviceReport.notReadYetMessage)
        }
    }

    private static func unpairedReport(udid: String, pairing: PairingState, simple: DeviceReportParser.RootReading?) -> DeviceReport {
        var report = everythingUnavailable(udid: udid, pairing: pairing, reason: unavailableReason(for: pairing))
        if let simple, simple.isReadable {
            report.identity = simple.identity
            report.network = simple.network
            report.security.activationState = simple.activationState
            report.security.passcodeProtected = simple.passcodeProtected
        }
        return report
    }

    private static func everythingUnavailable(udid: String, pairing: PairingState, reason: Provenance.Reason) -> DeviceReport {
        var report = DeviceReport.pending(udid: udid)
        report.pairing = pairing
        report.identity = .unavailable(reason)
        report.battery = .unavailable(reason)
        report.storage = .unavailable(reason)
        report.security = .unavailable(reason)
        report.network = .unavailable(reason)
        report.parts = .unavailable(reason)
        report.loaded = Set(DeviceReport.Group.allCases)
        return report
    }
}

// MARK: - Parsing (pure: Data in, values out)

/// Turns the plists printed by `ideviceinfo -x` and `idevicediagnostics` into typed, provenance-
/// carrying values. Pure and static so it is tested on fixture files, never on a phone.
///
/// Every key below is an ASSUMPTION until a real iPhone confirms it; the source of each one is
/// in the comment next to it. `PhoneNumber`, `UniqueChipID`, ICCID and IMSI are never read.
enum DeviceReportParser {

    // MARK: Reading types

    struct RootReading: Sendable, Equatable {
        var identity: DeviceReport.Identity
        var network: DeviceReport.Network
        var activationState: DeviceValue<String>
        var passcodeProtected: DeviceValue<Bool>
        /// False when the output was not a plist or had no key at all.
        var isReadable: Bool

        static func unreadable(_ reason: Provenance.Reason) -> RootReading {
            RootReading(
                identity: .unavailable(reason), network: .unavailable(reason),
                activationState: .unavailable(reason), passcodeProtected: .unavailable(reason),
                isReadable: false
            )
        }
    }

    struct BatteryDomainReading: Sendable, Equatable {
        var level: DeviceValue<Int>
        var isCharging: DeviceValue<Bool>

        static func unavailable(_ reason: Provenance.Reason) -> BatteryDomainReading {
            BatteryDomainReading(level: .unavailable(reason), isCharging: .unavailable(reason))
        }
    }

    struct BatteryRegistryReading: Sendable, Equatable {
        var cycleCount: DeviceValue<Int>
        var designCapacity: DeviceValue<Int>
        var nominalChargeCapacity: DeviceValue<Int>
        var fullChargeCapacity: DeviceValue<Int>
        var temperatureCelsius: DeviceValue<Double>
        var voltageMillivolts: DeviceValue<Int>
        var serialNumber: DeviceValue<String>

        static func unavailable(_ reason: Provenance.Reason) -> BatteryRegistryReading {
            BatteryRegistryReading(
                cycleCount: .unavailable(reason), designCapacity: .unavailable(reason),
                nominalChargeCapacity: .unavailable(reason), fullChargeCapacity: .unavailable(reason),
                temperatureCelsius: .unavailable(reason), voltageMillivolts: .unavailable(reason),
                serialNumber: .unavailable(reason)
            )
        }

        /// The answer carries at least one battery figure (an empty or foreign entry does not).
        var isUsable: Bool {
            cycleCount.isAvailable || designCapacity.isAvailable
                || nominalChargeCapacity.isAvailable || fullChargeCapacity.isAvailable
        }

        /// Fills what is missing from `other` (the GasGauge fallback), never overwrites.
        mutating func fillGaps(from other: BatteryRegistryReading) {
            if !cycleCount.isAvailable { cycleCount = other.cycleCount }
            if !designCapacity.isAvailable { designCapacity = other.designCapacity }
            if !nominalChargeCapacity.isAvailable { nominalChargeCapacity = other.nominalChargeCapacity }
            if !fullChargeCapacity.isAvailable { fullChargeCapacity = other.fullChargeCapacity }
        }
    }

    // MARK: Plist decoding

    /// The dictionary of an `-x` output. Tolerant: a text line before the XML (an "ERROR:" or a
    /// banner) or after it is skipped; a binary plist is accepted too. nil = not a plist.
    static func dictionary(from data: Data) -> [String: Any]? {
        if let dict = decode(data) { return dict }
        guard let text = String(data: data, encoding: .utf8),
              let start = text.range(of: "<?xml") ?? text.range(of: "<plist"),
              let end = text.range(of: "</plist>", options: .backwards),
              start.lowerBound < end.upperBound else { return nil }
        return decode(Data(text[start.lowerBound..<end.upperBound].utf8))
    }

    private static func decode(_ data: Data) -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    /// `idevicediagnostics` prints the `Diagnostics` value of the reply: for an IORegistry entry
    /// `{IORegistry: {...}}`, for GasGauge `{GasGauge: {...}}`, for MobileGestalt
    /// `{MobileGestalt: {...}}` (libimobiledevice `diagnostics_relay.c`). Some tools of the
    /// family print the whole reply (`{Diagnostics: {...}, Status: ...}`): strip every layer.
    private static func unwrapDiagnostics(_ dict: [String: Any]) -> [String: Any] {
        var current = dict
        for _ in 0..<4 {
            guard let inner = ["Diagnostics", "IORegistry", "GasGauge", "MobileGestalt"]
                .lazy.compactMap({ current[$0] as? [String: Any] }).first else { break }
            current = inner
        }
        return current
    }

    // MARK: Value extraction

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String:
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let n as NSNumber where !isBoolean(n):
            return n.stringValue
        default:
            return nil
        }
    }

    private static func isBoolean(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

    private static func double(_ value: Any?) -> Double? {
        switch value {
        case let n as NSNumber where !isBoolean(n): return n.doubleValue
        case let s as String: return Double(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    private static func int(_ value: Any?) -> Int? {
        guard let d = double(value), d.isFinite, abs(d) < 9e15 else { return nil }
        return Int(d)
    }

    private static func int64(_ value: Any?) -> Int64? {
        switch value {
        case let n as NSNumber where !isBoolean(n): return n.int64Value
        case let s as String: return Int64(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    private static func bool(_ value: Any?) -> Bool? {
        switch value {
        case let b as Bool: return b
        case let s as String:
            switch s.lowercased() {
            case "true", "yes", "1": return true
            case "false", "no", "0": return false
            default: return nil
            }
        default: return nil
        }
    }

    private static func first<T>(_ keys: [String], in dicts: [[String: Any]], _ extract: (Any?) -> T?) -> T? {
        for key in keys {
            for dict in dicts {
                if let value = extract(dict[key]) { return value }
            }
        }
        return nil
    }

    private static func reading<T: Sendable & Equatable>(
        _ value: T?, absent: Provenance.Reason
    ) -> DeviceValue<T> {
        value.map { .read($0) } ?? .unavailable(absent)
    }

    private static let unreadable = Provenance.Reason.failed("unreadable plist output")

    // MARK: Lockdown root

    /// `ideviceinfo -x` (or `-s -x`). `absent` is the reason given to a key the device did not
    /// return: `.notExposed(nil)` after a full read (no IMEI on a Wi-Fi iPad…), `.notPaired` or
    /// `.lockedDevice` after a pre-pairing read.
    ///
    /// Keys (all lockdown root, from libimobiledevice `ideviceinfo` output and the community key
    /// list https://gist.github.com/yarshure/dcc25d7f01df7006b3335ecd39d75609):
    /// DeviceName, ProductType, ModelNumber, RegionInfo, RegulatoryModelNumber, HardwareModel
    /// (else HWModelStr), DeviceColor (else DeviceEnclosureColor), SerialNumber,
    /// InternationalMobileEquipmentIdentity(2), ProductVersion, BuildVersion, BasebandVersion
    /// (else BasebandFirmwareVersion), ActivationState, PasswordProtected, WiFiAddress,
    /// BluetoothAddress; MarketingName only as a fallback to the knowledge base.
    static func parseRoot(
        _ data: Data, knowledgeBase: KnowledgeBase,
        absent: Provenance.Reason = .notExposed(sinceIOS: nil)
    ) -> RootReading {
        guard let dict = dictionary(from: data), !dict.isEmpty else { return .unreadable(unreadable) }
        let d = [dict]
        func text(_ keys: String...) -> DeviceValue<String> { reading(first(keys, in: d, string), absent: absent) }

        let productType = first(["ProductType"], in: d, string)
        var identity = DeviceReport.Identity.unavailable(absent)
        identity.name = text("DeviceName")
        identity.productType = reading(productType, absent: absent)
        identity.marketingName = marketingName(productType: productType, lockdown: first(["MarketingName"], in: d, string),
                                               knowledgeBase: knowledgeBase, absent: absent)
        identity.modelNumber = text("ModelNumber")
        identity.regionInfo = text("RegionInfo")
        identity.regulatoryModelNumber = text("RegulatoryModelNumber")
        identity.hardwareModel = text("HardwareModel", "HWModelStr")
        identity.color = text("DeviceColor", "DeviceEnclosureColor")
        identity.serialNumber = text("SerialNumber")
        identity.imei = text("InternationalMobileEquipmentIdentity")
        identity.imei2 = text("InternationalMobileEquipmentIdentity2")
        identity.osVersion = text("ProductVersion")
        identity.buildVersion = text("BuildVersion")
        identity.baseband = text("BasebandVersion", "BasebandFirmwareVersion")

        let network = DeviceReport.Network(wifiMAC: text("WiFiAddress"), bluetoothMAC: text("BluetoothAddress"))
        return RootReading(
            identity: identity, network: network,
            activationState: text("ActivationState"),
            passcodeProtected: reading(first(["PasswordProtected"], in: d, bool), absent: absent),
            isReadable: true
        )
    }

    private static func marketingName(
        productType: String?, lockdown: String?, knowledgeBase: KnowledgeBase, absent: Provenance.Reason
    ) -> DeviceValue<String> {
        guard let productType else { return .unavailable(absent) }
        if let name = knowledgeBase.modelName(for: productType) { return .read(name) }
        if let lockdown { return .read(lockdown) }
        return .unavailable(.failed("unknown model identifier \(productType)"))
    }

    // MARK: Domains

    /// `-q com.apple.disk_usage`: TotalDiskCapacity, AmountDataAvailable (else TotalDataAvailable).
    /// `used` is `.estimated`: nominal capacity minus the data volume's free space.
    static func parseDiskUsage(_ data: Data) -> DeviceReport.Storage {
        guard let dict = dictionary(from: data), !dict.isEmpty else { return .unavailable(unreadable) }
        let d = [dict]
        let absent = Provenance.Reason.notExposed(sinceIOS: nil)
        let total = first(["TotalDiskCapacity"], in: d, int64)
        let free = first(["AmountDataAvailable", "TotalDataAvailable"], in: d, int64)
        var storage = DeviceReport.Storage.unavailable(absent)
        storage.total = reading(total, absent: absent)
        storage.free = reading(free, absent: absent)
        if let total, let free {
            storage.used = .estimated(max(0, total - free))
        }
        return storage
    }

    /// `-q com.apple.mobile.battery`: BatteryCurrentCapacity (percent), BatteryIsCharging.
    static func parseBatteryDomain(_ data: Data) -> BatteryDomainReading {
        guard let dict = dictionary(from: data), !dict.isEmpty else { return .unavailable(unreadable) }
        let d = [dict]
        let absent = Provenance.Reason.notExposed(sinceIOS: nil)
        let level = first(["BatteryCurrentCapacity"], in: d, int).flatMap { (0...100).contains($0) ? $0 : nil }
        return BatteryDomainReading(
            level: reading(level, absent: absent),
            isCharging: reading(first(["BatteryIsCharging"], in: d, bool), absent: absent)
        )
    }

    /// `-q com.apple.fmip`: `IsAssociated` (UNVERIFIED: the domain is listed by ideviceinfo, the
    /// key name comes from memory of community tools, no source confirms it).
    static func parseFindMy(_ data: Data) -> DeviceValue<Bool> {
        guard let dict = dictionary(from: data), !dict.isEmpty else { return .unavailable(.notExposed(sinceIOS: nil)) }
        return reading(first(["IsAssociated"], in: [dict], bool), absent: .notExposed(sinceIOS: nil))
    }

    // MARK: IORegistry battery

    /// `idevicediagnostics ioregentry <name>`. Looked up at the root of the entry first, then in
    /// its `BatteryData` dictionary (the figures moved there on newer iOS; pymobiledevice3's
    /// `diagnostics.py` does the same).
    ///
    /// Keys: CycleCount, DesignCapacity, NominalChargeCapacity, FullChargeCapacity (mAh),
    /// Temperature (hundredths of °C, as AppleSmartBattery on macOS), Voltage (mV),
    /// Serial / BatterySerialNumber. Values outside a plausible range are refused as
    /// `.failed("implausible …")` rather than shown.
    static func parseBatteryRegistry(_ data: Data) -> BatteryRegistryReading {
        guard let dict = dictionary(from: data), !dict.isEmpty else { return .unavailable(unreadable) }
        let root = unwrapDiagnostics(dict)
        var candidates = [root]
        if let nested = root["BatteryData"] as? [String: Any] { candidates.append(nested) }
        return batteryReading(candidates)
    }

    /// `idevicediagnostics diagnostics GasGauge`: CycleCount, DesignCapacity, FullChargeCapacity.
    /// Old tool output, not verified on iOS 17+; used only to fill gaps.
    static func parseGasGauge(_ data: Data) -> BatteryRegistryReading {
        guard let dict = dictionary(from: data), !dict.isEmpty else { return .unavailable(unreadable) }
        return batteryReading([unwrapDiagnostics(dict)])
    }

    private static func batteryReading(_ candidates: [[String: Any]]) -> BatteryRegistryReading {
        let absent = Provenance.Reason.notExposed(sinceIOS: nil)

        func number(_ keys: [String], range: ClosedRange<Int>) -> DeviceValue<Int> {
            guard let raw = first(keys, in: candidates, int) else { return .unavailable(absent) }
            return range.contains(raw) ? .read(raw) : .unavailable(.failed("implausible \(keys[0]): \(raw)"))
        }

        var reading = BatteryRegistryReading.unavailable(absent)
        reading.cycleCount = number(["CycleCount"], range: 0...20_000)
        reading.designCapacity = number(["DesignCapacity"], range: 1...30_000)
        reading.nominalChargeCapacity = number(["NominalChargeCapacity"], range: 1...30_000)
        reading.fullChargeCapacity = number(["FullChargeCapacity"], range: 1...30_000)
        reading.voltageMillivolts = number(["Voltage"], range: 2_000...6_000)
        if let raw = first(["Temperature"], in: candidates, double) {
            let celsius = raw / 100
            reading.temperatureCelsius = (-20...100).contains(celsius)
                ? .read((celsius * 10).rounded() / 10)
                : .unavailable(.failed("implausible Temperature: \(Int(raw))"))
        }
        reading.serialNumber = self.reading(first(["Serial", "BatterySerialNumber"], in: candidates, string), absent: absent)
        return reading
    }

    /// Battery health, ESTIMATED: `NominalChargeCapacity / DesignCapacity`, else
    /// `FullChargeCapacity / DesignCapacity`, capped at 100. A ratio outside 0.2...1.5 means the
    /// two figures are not in the same unit (a percent next to mAh…): refused, not shown.
    static func estimateHealth(
        design: DeviceValue<Int>, nominal: DeviceValue<Int>, full: DeviceValue<Int>
    ) -> (percent: DeviceValue<Int>, basis: DeviceReport.Battery.HealthBasis?) {
        guard let designValue = design.value else {
            if case .unavailable(let reason) = design.provenance { return (.unavailable(reason), nil) }
            return (.unavailable(.notExposed(sinceIOS: nil)), nil)
        }
        for (capacity, basis) in [(nominal, DeviceReport.Battery.HealthBasis.nominalChargeCapacity),
                                  (full, .fullChargeCapacity)] {
            guard let value = capacity.value else { continue }
            let ratio = Double(value) / Double(designValue)
            if (0.2...1.5).contains(ratio) {
                return (.estimated(min(100, Int((ratio * 100).rounded()))), basis)
            }
        }
        if nominal.isAvailable || full.isAvailable {
            return (.unavailable(.failed("implausible capacity ratio")), nil)
        }
        return (.unavailable(.notExposed(sinceIOS: nil)), nil)
    }

    // MARK: MobileGestalt (parts)

    /// MobileGestalt keys asked on iOS < 17.4 only, and the part each one gives. Names from
    /// libimobiledevice issue #1545 / pymobiledevice3 #1210; the Face ID module key is not known
    /// with enough certainty to be mapped, so Face ID stays "not exposed".
    static var gestaltKeys: [(key: String, part: WritableKeyPath<DeviceReport.Parts, DeviceValue<String>>)] { [
        ("PanelSerialNumber", \.display),
        ("RearFacingCameraModuleSerialNumber", \.camera),
        ("MLBSerialNumber", \.logicBoard),
        ("BatterySerialNumber", \.battery),
    ] }

    /// `idevicediagnostics mobilegestalt …`. `Status: MobileGestaltDeprecated` (iOS >= 17.4)
    /// gives every part `.notExposed(sinceIOS: "17.4")`.
    static func parseMobileGestalt(_ data: Data) -> DeviceReport.Parts {
        guard let dict = dictionary(from: data), !dict.isEmpty else { return .unavailable(unreadable) }
        let gestalt = unwrapDiagnostics(dict)
        if let status = gestalt["Status"] as? String, status == "MobileGestaltDeprecated" {
            return .notExposedSince174
        }
        var parts = DeviceReport.Parts.unavailable(.notExposed(sinceIOS: nil))
        for (key, part) in gestaltKeys {
            if let value = string(gestalt[key]) { parts[keyPath: part] = .read(value) }
        }
        return parts
    }
}
