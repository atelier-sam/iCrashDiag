import Foundation
import Testing
@testable import iCrashDiag

/// Plist fixtures of `Fixtures/device/`. ALL are FABRICATED from documented key names (each
/// file says from what, in an XML comment): none comes from a real iPhone. They prove the parser
/// does what we think the keys mean, not that iOS sends those keys.
enum DeviceFixtures {
    static func data(_ name: String) -> Data {
        let url = Fixtures.repoRoot.appendingPathComponent("Tests/iCrashDiagTests/Fixtures/device/\(name)")
        return (try? Data(contentsOf: url)) ?? Data()
    }

    static func text(_ name: String) -> String { String(decoding: data(name), as: UTF8.self) }

    static let root = "FABRIQUE-lockdown-root-ios18.plist"
    static let simple = "FABRIQUE-lockdown-simple-prepairing.plist"
    static let disk = "FABRIQUE-disk-usage.plist"
    static let batteryDomain = "FABRIQUE-battery-domain.plist"
    static let fmip = "FABRIQUE-fmip.plist"
    static let ioregRoot = "FABRIQUE-ioregentry-battery-ios17-racine.plist"
    static let ioregBatteryData = "FABRIQUE-ioregentry-battery-ios18-batterydata.plist"
    static let gasGauge = "FABRIQUE-gasgauge.plist"
    static let gestalt16 = "FABRIQUE-mobilegestalt-ios16.plist"
    static let gestaltDeprecated = "FABRIQUE-mobilegestalt-deprecated.plist"
    static let truncated = "FABRIQUE-truncated.plist"

    /// The root fixture with some keys replaced / removed (nil removes).
    static func rootEdited(_ edits: [String: Any?]) -> Data {
        var dict = (try? PropertyListSerialization.propertyList(from: data(root), options: [], format: nil)) as? [String: Any] ?? [:]
        for (key, value) in edits { dict[key] = value }
        return (try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)) ?? Data()
    }

    static func plist(_ dict: [String: Any], format: PropertyListSerialization.PropertyListFormat = .xml) -> Data {
        (try? PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0)) ?? Data()
    }
}

@Suite("DeviceReportParsing (témoins FABRIQUÉS, aucun iPhone réel)")
struct DeviceReportParsingTests {

    private let kb = Fixtures.knowledgeBase

    // MARK: Lockdown root

    @Test("the lockdown root fills the identity, each value read, the marketing name from the knowledge base")
    func rootIdentity() {
        let root = DeviceReportParser.parseRoot(DeviceFixtures.data(DeviceFixtures.root), knowledgeBase: kb)
        #expect(root.isReadable)
        let id = root.identity
        #expect(id.name == .read("iPhone de test"))
        #expect(id.productType == .read("iPhone16,1"))
        #expect(id.marketingName == .read("iPhone 15 Pro"))
        #expect(id.modelNumber == .read("MTUV3"))
        #expect(id.regionInfo == .read("ZD/A"))
        #expect(id.modelNumberWithRegion == "MTUV3ZD/A")
        #expect(id.regulatoryModelNumber == .read("A3101"))
        #expect(id.hardwareModel == .read("D83AP"))
        #expect(id.color == .read("1"))
        #expect(id.serialNumber == .read("FAKE00000001"))
        #expect(id.imei == .read("000000000000001"))
        #expect(id.imei2 == .read("000000000000002"))
        #expect(id.osVersion == .read("18.1"))
        #expect(id.buildVersion == .read("22B83"))
        #expect(id.baseband == .read("1.30.04"))
        #expect(root.network.wifiMAC == .read("00:00:00:00:00:01"))
        #expect(root.network.bluetoothMAC == .read("00:00:00:00:00:02"))
        #expect(root.activationState == .read("Activated"))
        #expect(root.passcodeProtected == .read(false))
    }

    @Test("PhoneNumber and UniqueChipID are in the fixture and nowhere in what the parser keeps")
    func privateKeysAreNeverKept() {
        let raw = DeviceFixtures.text(DeviceFixtures.root)
        #expect(raw.contains("+33600000000") && raw.contains("1234567890123"))   // the trap is set
        let root = DeviceReportParser.parseRoot(DeviceFixtures.data(DeviceFixtures.root), knowledgeBase: kb)
        var dumped = ""
        dump(root, to: &dumped)
        #expect(!dumped.contains("+33600000000"))
        #expect(!dumped.contains("1234567890123"))
    }

    @Test("a key the device does not return is `notExposed`, not a failure (no second IMEI, no baseband)")
    func absentKey() {
        let data = DeviceFixtures.rootEdited([
            "InternationalMobileEquipmentIdentity2": nil, "BasebandVersion": nil,
        ])
        let id = DeviceReportParser.parseRoot(data, knowledgeBase: kb).identity
        #expect(id.imei2 == .unavailable(.notExposed(sinceIOS: nil)))
        #expect(id.baseband == .unavailable(.notExposed(sinceIOS: nil)))
        #expect(id.imei == .read("000000000000001"))
    }

    @Test("a ProductType the knowledge base does not know is an explicit failure, the identifier stays readable")
    func unknownModel() {
        let data = DeviceFixtures.rootEdited(["ProductType": "iPhone99,9"])
        let id = DeviceReportParser.parseRoot(data, knowledgeBase: kb).identity
        #expect(id.productType == .read("iPhone99,9"))
        #expect(id.marketingName == .unavailable(.failed("unknown model identifier iPhone99,9")))
    }

    @Test("pre-pairing read: what lockdown serves is read, everything else says `not paired`")
    func simpleConnection() {
        let r = DeviceReportParser.parseRoot(DeviceFixtures.data(DeviceFixtures.simple), knowledgeBase: kb, absent: .notPaired)
        #expect(r.isReadable)
        #expect(r.identity.name == .read("iPhone de test"))
        #expect(r.identity.marketingName == .read("iPhone 15 Pro"))
        #expect(r.identity.osVersion == .read("18.1"))
        #expect(r.identity.serialNumber == .unavailable(.notPaired))
        #expect(r.identity.imei == .unavailable(.notPaired))
        #expect(r.network.wifiMAC == .unavailable(.notPaired))
        #expect(r.passcodeProtected == .unavailable(.notPaired))
    }

    // MARK: Domains

    @Test("disk usage: capacity read, free read, used ESTIMATED (nominal total minus free)")
    func diskUsage() {
        let s = DeviceReportParser.parseDiskUsage(DeviceFixtures.data(DeviceFixtures.disk))
        #expect(s.total == .read(256_000_000_000))
        #expect(s.free == .read(150_000_000_000))      // AmountDataAvailable wins over TotalDataAvailable
        #expect(s.used == .estimated(106_000_000_000))
    }

    @Test("disk usage without the free-space keys: total read, used and free unavailable")
    func diskUsageMissingKeys() {
        let s = DeviceReportParser.parseDiskUsage(DeviceFixtures.plist(["TotalDiskCapacity": 64_000_000_000]))
        #expect(s.total == .read(64_000_000_000))
        #expect(s.free == .unavailable(.notExposed(sinceIOS: nil)))
        #expect(s.used == .unavailable(.notExposed(sinceIOS: nil)))
    }

    @Test("battery domain: level and charging state")
    func batteryDomain() {
        let b = DeviceReportParser.parseBatteryDomain(DeviceFixtures.data(DeviceFixtures.batteryDomain))
        #expect(b.level == .read(83))
        #expect(b.isCharging == .read(true))
    }

    @Test("a battery level outside 0...100 is refused, not shown")
    func batteryLevelOutOfRange() {
        let b = DeviceReportParser.parseBatteryDomain(DeviceFixtures.plist(["BatteryCurrentCapacity": 4012]))
        #expect(b.level == .unavailable(.notExposed(sinceIOS: nil)))
    }

    @Test("Find My: IsAssociated read; domain without the key is `notExposed`")
    func findMy() {
        #expect(DeviceReportParser.parseFindMy(DeviceFixtures.data(DeviceFixtures.fmip)) == .read(true))
        #expect(DeviceReportParser.parseFindMy(DeviceFixtures.plist(["Other": 1])) == .unavailable(.notExposed(sinceIOS: nil)))
    }

    // MARK: IORegistry battery (the two layouts)

    @Test("battery figures at the ROOT of the registry entry (assumed iOS 17 layout)")
    func registryRootLayout() {
        let r = DeviceReportParser.parseBatteryRegistry(DeviceFixtures.data(DeviceFixtures.ioregRoot))
        #expect(r.isUsable)
        #expect(r.cycleCount == .read(312))
        #expect(r.designCapacity == .read(3274))
        #expect(r.nominalChargeCapacity == .read(2960))
        #expect(r.fullChargeCapacity == .unavailable(.notExposed(sinceIOS: nil)))
        #expect(r.temperatureCelsius == .read(30.1))   // 3012 hundredths of a degree
        #expect(r.voltageMillivolts == .read(4012))
        #expect(r.serialNumber == .unavailable(.notExposed(sinceIOS: nil)))
    }

    @Test("battery figures inside BatteryData, under the full {Diagnostics:{IORegistry:…}} envelope (assumed iOS 18 layout)")
    func registryBatteryDataLayout() {
        let r = DeviceReportParser.parseBatteryRegistry(DeviceFixtures.data(DeviceFixtures.ioregBatteryData))
        #expect(r.isUsable)
        #expect(r.cycleCount == .read(87))
        #expect(r.designCapacity == .read(3274))
        #expect(r.fullChargeCapacity == .read(3190))
        #expect(r.nominalChargeCapacity == .unavailable(.notExposed(sinceIOS: nil)))
        #expect(r.temperatureCelsius == .read(28.5))   // found in BatteryData
        #expect(r.voltageMillivolts == .read(4101))    // found at the root
        #expect(r.serialNumber == .read("FAKEBATSERIAL0001"))
    }

    @Test("a bare dictionary without any envelope parses the same")
    func registryBareDictionary() {
        let r = DeviceReportParser.parseBatteryRegistry(DeviceFixtures.plist(["CycleCount": 5, "DesignCapacity": 3000]))
        #expect(r.cycleCount == .read(5))
        #expect(r.designCapacity == .read(3000))
    }

    @Test("an entry that answers without any battery key is not usable (the probe tries the next name)")
    func registryForeignEntry() {
        let r = DeviceReportParser.parseBatteryRegistry(DeviceFixtures.plist(["IORegistry": ["IOClass": "AppleFoo"]]))
        #expect(!r.isUsable)
    }

    @Test("implausible raw values are refused with an explicit reason")
    func implausibleValues() {
        let r = DeviceReportParser.parseBatteryRegistry(DeviceFixtures.plist([
            "CycleCount": 4_000_000, "DesignCapacity": 0, "Temperature": 9_999_999, "Voltage": 3,
        ]))
        #expect(r.cycleCount == .unavailable(.failed("implausible CycleCount: 4000000")))
        #expect(r.designCapacity == .unavailable(.failed("implausible DesignCapacity: 0")))
        #expect(r.temperatureCelsius == .unavailable(.failed("implausible Temperature: 9999999")))
        #expect(r.voltageMillivolts == .unavailable(.failed("implausible Voltage: 3")))
        #expect(!r.isUsable)
    }

    @Test("GasGauge fallback fills only the gaps and never overwrites a value already read")
    func gasGaugeFillsGaps() {
        var r = DeviceReportParser.parseBatteryRegistry(DeviceFixtures.plist(["CycleCount": 99]))
        r.fillGaps(from: DeviceReportParser.parseGasGauge(DeviceFixtures.data(DeviceFixtures.gasGauge)))
        #expect(r.cycleCount == .read(99))          // kept
        #expect(r.designCapacity == .read(1960))    // filled
        #expect(r.fullChargeCapacity == .read(1801))
    }

    // MARK: Health estimate

    @Test("health = NominalChargeCapacity / DesignCapacity, ESTIMATED, basis named")
    func healthFromNominal() {
        let r = DeviceReportParser.parseBatteryRegistry(DeviceFixtures.data(DeviceFixtures.ioregRoot))
        let h = DeviceReportParser.estimateHealth(design: r.designCapacity, nominal: r.nominalChargeCapacity, full: r.fullChargeCapacity)
        #expect(h.percent == .estimated(90))        // 2960 / 3274 = 90.4 %
        #expect(h.basis == .nominalChargeCapacity)
    }

    @Test("without NominalChargeCapacity the estimate falls back to FullChargeCapacity")
    func healthFromFull() {
        let r = DeviceReportParser.parseBatteryRegistry(DeviceFixtures.data(DeviceFixtures.ioregBatteryData))
        let h = DeviceReportParser.estimateHealth(design: r.designCapacity, nominal: r.nominalChargeCapacity, full: r.fullChargeCapacity)
        #expect(h.percent == .estimated(97))        // 3190 / 3274 = 97.4 %
        #expect(h.basis == .fullChargeCapacity)
    }

    @Test("a capacity above the design capacity is capped at 100")
    func healthCapped() {
        let h = DeviceReportParser.estimateHealth(design: .read(3000), nominal: .read(3100), full: .unavailable(.notExposed(sinceIOS: nil)))
        #expect(h.percent == .estimated(100))
    }

    @Test("capacities that cannot be in the same unit (a percent next to mAh) give no estimate")
    func healthImplausibleRatio() {
        let h = DeviceReportParser.estimateHealth(design: .read(3274), nominal: .unavailable(.notExposed(sinceIOS: nil)), full: .read(98))
        #expect(h.percent == .unavailable(.failed("implausible capacity ratio")))
        #expect(h.basis == nil)
    }

    @Test("no design capacity: the estimate carries the reason of the missing design capacity")
    func healthWithoutDesign() {
        let reason = Provenance.Reason.failed("boom")
        let h = DeviceReportParser.estimateHealth(design: .unavailable(reason), nominal: .read(2900), full: .read(2900))
        #expect(h.percent == .unavailable(reason))
    }

    // MARK: Parts

    @Test("MobileGestalt on an old iOS: serials read, Face ID not mapped so `notExposed`")
    func gestaltOldIOS() {
        let p = DeviceReportParser.parseMobileGestalt(DeviceFixtures.data(DeviceFixtures.gestalt16))
        #expect(p.display == .read("FAKEPANEL000001"))
        #expect(p.camera == .read("FAKECAM00000001"))
        #expect(p.logicBoard == .read("FAKEMLB0000000001"))
        #expect(p.battery == .read("FAKEGESTALTBAT01"))
        #expect(p.faceID == .unavailable(.notExposed(sinceIOS: nil)))
    }

    @Test("MobileGestaltDeprecated (iOS 17.4+): every part is `notExposed since 17.4`")
    func gestaltDeprecated() {
        let p = DeviceReportParser.parseMobileGestalt(DeviceFixtures.data(DeviceFixtures.gestaltDeprecated))
        #expect(p == .notExposedSince174)
        #expect(p.display == .unavailable(.notExposed(sinceIOS: "17.4")))
    }

    // MARK: Corrupt output never crashes

    @Test("truncated plist, plain error text and empty output give `failed`, never a crash")
    func corruptOutput() {
        let unreadable = Provenance.Reason.failed("unreadable plist output")
        let garbage = [
            DeviceFixtures.data(DeviceFixtures.truncated),
            Data("ERROR: Unable to retrieve IORegistry from device.\n".utf8),
            Data(),
            Data([0xFF, 0xFE, 0x00, 0x01, 0x62]),
        ]
        for data in garbage {
            let root = DeviceReportParser.parseRoot(data, knowledgeBase: kb)
            #expect(!root.isReadable)
            #expect(root.identity.name == .unavailable(unreadable))
            #expect(DeviceReportParser.parseDiskUsage(data).total == .unavailable(unreadable))
            #expect(DeviceReportParser.parseBatteryDomain(data).level == .unavailable(unreadable))
            #expect(!DeviceReportParser.parseBatteryRegistry(data).isUsable)
            #expect(!DeviceReportParser.parseGasGauge(data).isUsable)
            #expect(DeviceReportParser.parseMobileGestalt(data).display == .unavailable(unreadable))
            #expect(DeviceReportParser.parseFindMy(data) == .unavailable(.notExposed(sinceIOS: nil)))
        }
    }

    @Test("a banner line before the XML, and a binary plist, are both accepted")
    func tolerantDecoding() {
        let banner = Data(("Connecting to lockdownd...\n" + DeviceFixtures.text(DeviceFixtures.disk)).utf8)
        #expect(DeviceReportParser.parseDiskUsage(banner).total == .read(256_000_000_000))
        let binary = DeviceFixtures.plist(["TotalDiskCapacity": 128_000_000_000], format: .binary)
        #expect(DeviceReportParser.parseDiskUsage(binary).total == .read(128_000_000_000))
    }

    @Test("a boolean is never read as a number, a number never as a boolean string")
    func typeStrictness() {
        let r = DeviceReportParser.parseBatteryRegistry(DeviceFixtures.plist(["CycleCount": true, "DesignCapacity": 3000]))
        #expect(r.cycleCount == .unavailable(.notExposed(sinceIOS: nil)))
        #expect(r.designCapacity == .read(3000))
    }

    // MARK: Pairing classification (messages of idevicepair 1.4.0)

    private func result(_ code: Int32, _ output: String, error: String = "") -> ExternalTool.Result {
        ExternalTool.Result(exitCode: code, output: output, error: error)
    }

    @Test("idevicepair messages map to pairing states")
    func pairingClassification() {
        let u = "UDID1"
        #expect(DeviceProbe.classifyPairing(result(0, "SUCCESS: Validated pairing with device \(u)\n")) == .paired)
        #expect(DeviceProbe.classifyPairing(result(0, "SUCCESS: Paired with device \(u)\n")) == .paired)
        #expect(DeviceProbe.classifyPairing(result(1, "ERROR: Device \(u) is not paired with this host\n")) == .needsTrust)
        #expect(DeviceProbe.classifyPairing(result(1, "ERROR: Please accept the trust dialog on the screen of device \(u), then attempt to pair again.\n")) == .needsTrust)
        #expect(DeviceProbe.classifyPairing(result(1, "ERROR: Device \(u) said that the user denied the trust dialog.\n")) == .needsTrust)
        #expect(DeviceProbe.classifyPairing(result(1, "ERROR: Could not validate with device \(u) because a passcode is set. Please enter the passcode on the device and retry.\n")) == .locked)
        #expect(DeviceProbe.classifyPairing(result(1, "", error: "ERROR: Could not connect to lockdownd, error code -3\n")) == .failed("ERROR: Could not connect to lockdownd, error code -3"))
        #expect(DeviceProbe.classifyPairing(result(1, "No device found with udid \(u).\n")) == .failed("No device found with udid \(u)."))
        #expect(DeviceProbe.classifyPairing(result(ExternalTool.Result.timeoutCode, "")) == .failed("idevicepair timed out"))
        #expect(DeviceProbe.classifyPairing(result(ExternalTool.Result.launchFailureCode, "", error: "idevicepair not found (searched: /x)")) == .failed("idevicepair not found (searched: /x)"))
    }

    @Test("a failed session call is classified by what the tool said, then by the lock seen at the root")
    func failureReasons() {
        #expect(DeviceProbe.failureReason(for: result(1, "ERROR: Could not connect to lockdownd: Password protected (-17)")) == .lockedDevice)
        #expect(DeviceProbe.failureReason(for: result(1, "ERROR: Device X is not paired with this host")) == .notPaired)
        #expect(DeviceProbe.failureReason(for: result(ExternalTool.Result.timeoutCode, "")) == .failed("timed out"))
        #expect(DeviceProbe.failureReason(for: result(1, "ERROR: Unable to retrieve IORegistry from device.")) == .failed("ERROR: Unable to retrieve IORegistry from device."))
        #expect(DeviceProbe.failureReason(for: result(1, "ERROR: Unable to retrieve IORegistry from device."), deviceLocked: true) == .lockedDevice)
        #expect(DeviceProbe.failureReason(for: result(ExternalTool.Result.timeoutCode, ""), deviceLocked: true) == .failed("timed out"))
    }

    @Test("iOS version comparison for the MobileGestalt cutoff")
    func versionCompare() {
        #expect(DeviceProbe.version("17.3.1", isBefore: 17, 4) == true)
        #expect(DeviceProbe.version("16", isBefore: 17, 4) == true)
        #expect(DeviceProbe.version("17.4", isBefore: 17, 4) == false)
        #expect(DeviceProbe.version("18.1", isBefore: 17, 4) == false)
        #expect(DeviceProbe.version("26.0.1", isBefore: 17, 4) == false)
        #expect(DeviceProbe.version("beta", isBefore: 17, 4) == nil)
    }

    // MARK: The model

    @Test("a DeviceValue holds a value exactly when it is read or estimated")
    func valueInvariant() {
        let read = DeviceValue<Int>.read(1)
        let estimated = DeviceValue<Int>.estimated(2)
        let missing = DeviceValue<Int>.unavailable(.lockedDevice)
        #expect(read.value == 1 && read.provenance == .read)
        #expect(estimated.value == 2 && estimated.provenance == .estimated)
        #expect(missing.value == nil && missing.provenance == .unavailable(.lockedDevice))
        #expect(read.isAvailable && estimated.isAvailable && !missing.isAvailable)
    }

    @Test("a pending report is incomplete, honest about it, and the facade reads through the groups")
    func pendingReportAndFacade() {
        var report = DeviceReport.pending(udid: "U1")
        #expect(report.pairing == .checking && !report.isComplete && report.loaded.isEmpty)
        #expect(report.name == nil && report.osVersion == nil)
        #expect(report.identity.name == .unavailable(.failed(DeviceReport.notReadYetMessage)))

        report.identity = DeviceReportParser.parseRoot(DeviceFixtures.data(DeviceFixtures.root), knowledgeBase: kb).identity
        #expect(report.name == "iPhone de test")
        #expect(report.modelName == "iPhone 15 Pro")
        #expect(report.osVersion == "18.1" && report.buildVersion == "22B83")
        #expect(report.serialNumber == "FAKE00000001" && report.udid == "U1")
    }

    @Test("a report's description and debugDescription never carry the serial, IMEI or MAC")
    func descriptionIsRedacted() {
        var report = DeviceReport.pending(udid: "00008130-0000000000000001")
        report.identity = DeviceReportParser.parseRoot(DeviceFixtures.data(DeviceFixtures.root), knowledgeBase: kb).identity
        let text = "\(report) \(String(reflecting: report))"
        #expect(!text.contains("FAKE00000001"))
        #expect(!text.contains("000000000000001"))
        #expect(!text.contains("00008130"))
        #expect(text.contains("0001"))
    }
}
