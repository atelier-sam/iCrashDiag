import Foundation

// Everything the "Appareil" page shows about the iPhone plugged in, one value at a time, each
// value carrying WHERE it comes from. In memory only: this type is deliberately NOT `Codable`
// and its `description` is redacted, so nothing (IMEI, serial, MAC, UDID) can reach a file or a
// log by accident. `PhoneNumber` and `UniqueChipID` are never read, hence have no field here.

/// Where a value comes from, so the page can say "lu", "estimé" or "non lisible sur iOS X"
/// instead of showing a number it cannot vouch for.
enum Provenance: Sendable, Equatable {
    /// Read from the device, as is.
    case read
    /// Computed by us from values that were read (battery health %, used storage).
    case estimated
    /// Not obtainable; the reason tells the technician what to do (or that nothing can be done).
    case unavailable(Reason)

    enum Reason: Sendable, Equatable {
        /// The device has not trusted this computer yet.
        case notPaired
        /// The device is locked and refused the request.
        case lockedDevice
        /// Apple stopped publishing it (`sinceIOS`: "17.4" for component serials) or the device
        /// simply does not carry it (no cellular → no IMEI); nil = no version to name.
        case notExposed(sinceIOS: String?)
        /// The read was attempted and failed (timeout, tool error, unreadable output).
        case failed(String)
    }
}

/// One reading: a value and its provenance.
///
/// Invariant (kept by the three factories, the only way to build one): `value` is non-nil
/// exactly when the provenance is `.read` or `.estimated`.
struct DeviceValue<Value: Sendable & Equatable>: Sendable, Equatable {
    let value: Value?
    let provenance: Provenance

    private init(value: Value?, provenance: Provenance) {
        self.value = value
        self.provenance = provenance
    }

    static func read(_ value: Value) -> DeviceValue { DeviceValue(value: value, provenance: .read) }
    static func estimated(_ value: Value) -> DeviceValue { DeviceValue(value: value, provenance: .estimated) }
    static func unavailable(_ reason: Provenance.Reason) -> DeviceValue {
        DeviceValue(value: nil, provenance: .unavailable(reason))
    }

    var isAvailable: Bool { value != nil }
}

/// Result of `idevicepair validate`: can we talk to this device at all?
enum PairingState: Sendable, Equatable {
    /// Not validated yet (placeholder report).
    case checking
    case paired
    /// Not paired, or the "Trust this computer?" dialog is pending / was refused.
    case needsTrust
    /// A passcode is set and the device is locked: unlock it, then trust.
    case locked
    case failed(String)
}

struct DeviceReport: Sendable, Equatable {

    /// The groups of values the page shows; a probe fills them progressively.
    enum Group: CaseIterable, Sendable, Hashable {
        case identity, battery, storage, security, network, parts
    }

    /// Message carried by the `.failed` placeholder of a group that is not in `loaded` yet.
    /// A UI must show a skeleton for those groups, never this text.
    static let notReadYetMessage = "not read yet"

    let udid: String
    var pairing: PairingState
    /// Groups whose reading is finished, successfully or not. An unavailable value of a group
    /// that is NOT in this set is a placeholder, not a verdict.
    var loaded: Set<Group>
    var identity: Identity
    var battery: Battery
    var storage: Storage
    var security: Security
    var network: Network
    var parts: Parts

    /// Nothing read, nothing known: what the page shows from the moment the iPhone is seen.
    static func pending(udid: String) -> DeviceReport {
        let placeholder = Provenance.Reason.failed(notReadYetMessage)
        return DeviceReport(
            udid: udid, pairing: .checking, loaded: [],
            identity: .unavailable(placeholder), battery: .unavailable(placeholder),
            storage: .unavailable(placeholder), security: .unavailable(placeholder),
            network: .unavailable(placeholder), parts: .unavailable(placeholder)
        )
    }

    var isComplete: Bool { loaded.count == Group.allCases.count }

    // MARK: Shortcuts (rail, notification, session name: nil until the identity is read)

    var name: String? { identity.name.value }
    var modelName: String? { identity.marketingName.value }
    var productType: String? { identity.productType.value }
    var osVersion: String? { identity.osVersion.value }
    var buildVersion: String? { identity.buildVersion.value }
    var serialNumber: String? { identity.serialNumber.value }

    /// Marketing capacity as the page shows it ("128 GB"): same reading as `storage.total`.
    var capacity: DeviceValue<Int64> { storage.total }

    // MARK: Groups

    struct Identity: Sendable, Equatable {
        var name: DeviceValue<String>
        /// Lockdown `ProductType`, e.g. "iPhone15,2".
        var productType: DeviceValue<String>
        /// Commercial name, from the knowledge base (`modelName(for:)`).
        var marketingName: DeviceValue<String>
        /// `ModelNumber`, e.g. "MPXV3".
        var modelNumber: DeviceValue<String>
        /// `RegionInfo`, e.g. "LL/A" (Settings shows both glued: "MPXV3LL/A").
        var regionInfo: DeviceValue<String>
        /// `RegulatoryModelNumber`, the "A" number printed on the case ("A2650").
        var regulatoryModelNumber: DeviceValue<String>
        /// Board name, `HardwareModel` ("D73AP").
        var hardwareModel: DeviceValue<String>
        var color: DeviceValue<String>
        var serialNumber: DeviceValue<String>
        var imei: DeviceValue<String>
        var imei2: DeviceValue<String>
        var osVersion: DeviceValue<String>
        var buildVersion: DeviceValue<String>
        var baseband: DeviceValue<String>

        static func unavailable(_ reason: Provenance.Reason) -> Identity {
            Identity(
                name: .unavailable(reason), productType: .unavailable(reason),
                marketingName: .unavailable(reason), modelNumber: .unavailable(reason),
                regionInfo: .unavailable(reason), regulatoryModelNumber: .unavailable(reason),
                hardwareModel: .unavailable(reason), color: .unavailable(reason),
                serialNumber: .unavailable(reason), imei: .unavailable(reason),
                imei2: .unavailable(reason), osVersion: .unavailable(reason),
                buildVersion: .unavailable(reason), baseband: .unavailable(reason)
            )
        }

        /// "MPXV3LL/A" when both halves are known, else whichever one is.
        var modelNumberWithRegion: String? {
            switch (modelNumber.value, regionInfo.value) {
            case let (number?, region?): return number + region
            case let (number?, nil): return number
            default: return nil
            }
        }
    }

    struct Battery: Sendable, Equatable {
        /// Which capacity ratio produced `healthPercent`.
        enum HealthBasis: Sendable, Equatable {
            case nominalChargeCapacity
            case fullChargeCapacity
        }

        /// 0...100, lockdown domain `com.apple.mobile.battery`.
        var level: DeviceValue<Int>
        var isCharging: DeviceValue<Bool>
        var cycleCount: DeviceValue<Int>
        /// mAh.
        var designCapacity: DeviceValue<Int>
        /// mAh, `NominalChargeCapacity` (the figure closest to what Settings uses on iOS 17+).
        var nominalChargeCapacity: DeviceValue<Int>
        /// mAh, `FullChargeCapacity` (IORegistry or GasGauge).
        var fullChargeCapacity: DeviceValue<Int>
        /// ALWAYS `.estimated` when present: nominal (or full) / design capacity. It is not
        /// Apple's figure (1-3 points of difference seen) and must never be presented as such.
        var healthPercent: DeviceValue<Int>
        var healthBasis: HealthBasis?
        var temperatureCelsius: DeviceValue<Double>
        var voltageMillivolts: DeviceValue<Int>
        var serialNumber: DeviceValue<String>

        static func unavailable(_ reason: Provenance.Reason) -> Battery {
            Battery(
                level: .unavailable(reason), isCharging: .unavailable(reason),
                cycleCount: .unavailable(reason), designCapacity: .unavailable(reason),
                nominalChargeCapacity: .unavailable(reason), fullChargeCapacity: .unavailable(reason),
                healthPercent: .unavailable(reason), healthBasis: nil,
                temperatureCelsius: .unavailable(reason), voltageMillivolts: .unavailable(reason),
                serialNumber: .unavailable(reason)
            )
        }
    }

    struct Storage: Sendable, Equatable {
        /// Bytes, `TotalDiskCapacity` (nominal: 128 GB marketing, not the formatted size).
        var total: DeviceValue<Int64>
        /// Bytes, `total - free`: `.estimated` (nominal total minus the data volume's free space).
        var used: DeviceValue<Int64>
        /// Bytes, free space of the data volume.
        var free: DeviceValue<Int64>

        static func unavailable(_ reason: Provenance.Reason) -> Storage {
            Storage(total: .unavailable(reason), used: .unavailable(reason), free: .unavailable(reason))
        }
    }

    struct Security: Sendable, Equatable {
        /// "Activated", "Unactivated"…, lockdown `ActivationState`.
        var activationState: DeviceValue<String>
        /// Find My, from domain `com.apple.fmip`. UNVERIFIED on a real iPhone.
        var findMy: DeviceValue<Bool>
        /// Lockdown `PasswordProtected`: true = the device asks for its passcode (reliably true
        /// when locked; false does NOT prove that no passcode is set).
        var passcodeProtected: DeviceValue<Bool>
        /// Supervision (MDM): only reachable through the MCInstall service, which no bundled CLI
        /// tool speaks. Stays `.unavailable` until a reader exists.
        var supervised: DeviceValue<Bool>

        static func unavailable(_ reason: Provenance.Reason) -> Security {
            Security(
                activationState: .unavailable(reason), findMy: .unavailable(reason),
                passcodeProtected: .unavailable(reason), supervised: .unavailable(reason)
            )
        }
    }

    struct Network: Sendable, Equatable {
        var wifiMAC: DeviceValue<String>
        var bluetoothMAC: DeviceValue<String>

        static func unavailable(_ reason: Provenance.Reason) -> Network {
            Network(wifiMAC: .unavailable(reason), bluetoothMAC: .unavailable(reason))
        }
    }

    /// Serial numbers of the parts (originality check). Apple's MobileGestalt answers
    /// `MobileGestaltDeprecated` since iOS 17.4 and "Parts and Service History" has no USB path:
    /// by default every part is `.notExposed(sinceIOS: "17.4")`.
    struct Parts: Sendable, Equatable {
        var display: DeviceValue<String>
        var camera: DeviceValue<String>
        var faceID: DeviceValue<String>
        var battery: DeviceValue<String>
        var logicBoard: DeviceValue<String>

        static func unavailable(_ reason: Provenance.Reason) -> Parts {
            Parts(
                display: .unavailable(reason), camera: .unavailable(reason),
                faceID: .unavailable(reason), battery: .unavailable(reason),
                logicBoard: .unavailable(reason)
            )
        }

        /// What iOS >= 17.4 gives (and the default when the version is unknown).
        static let notExposedSince174 = Parts.unavailable(.notExposed(sinceIOS: "17.4"))
    }
}

extension DeviceReport: CustomStringConvertible, CustomDebugStringConvertible {
    /// Redacted on purpose: a report holds IMEI, serial and MAC addresses.
    var description: String {
        "DeviceReport(udid: …\(udid.suffix(4)), pairing: \(pairing), loaded: \(loaded.count)/\(Group.allCases.count))"
    }
    var debugDescription: String { description }
}
