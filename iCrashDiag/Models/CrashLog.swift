import Foundation
import SwiftUI

enum CrashCategory: String, Codable, CaseIterable, Identifiable {
    case kernelPanic = "Kernel Panic"
    case thermal = "Thermal Event"
    case jetsam = "Jetsam (Memory)"
    case appCrash = "App Crash"
    case gpuEvent = "GPU Event"
    case otaUpdate = "OTA Update"
    case watchdog = "Watchdog Timeout"
    case diskResource = "Resource Excess"
    case resetRecord = "Reset Record"
    case telemetry = "Usage Telemetry"
    case unknown = "Unknown"

    var id: String { rawValue }

    /// Tolerant decoding: an unknown or renamed raw value becomes `.unknown` instead of failing.
    /// WHY: categories are persisted in the session history and caches; one failing value made
    /// the whole file undecodable. "Disk Resource" is the pre-v1.4 name of `.diskResource`.
    init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CrashCategory(rawValue: raw) ?? (raw == "Disk Resource" ? .diskResource : .unknown)
    }

    var systemImage: String {
        switch self {
        case .kernelPanic: "exclamationmark.triangle.fill"
        case .thermal: "thermometer.sun.fill"
        case .jetsam: "memorychip.fill"
        case .appCrash: "app.badge.fill"
        case .gpuEvent: "rectangle.3.group.fill"
        case .otaUpdate: "arrow.down.circle.fill"
        case .watchdog: "clock.badge.exclamationmark.fill"
        case .diskResource: "gauge.with.dots.needle.67percent"
        case .resetRecord: "arrow.counterclockwise.circle.fill"
        case .telemetry: "chart.bar.xaxis"
        case .unknown: "questionmark.circle.fill"
        }
    }

    /// Name shown in the interface, translated. `rawValue` stays the persisted, English value
    /// (caches, history, exports) and is the localisation key.
    var label: String { NSLocalizedString(rawValue, bundle: .main, comment: "Kind of crash log") }

    /// A fault the technician has to weigh: these, and only these, feed the verdict.
    /// WHY a closed list: iOS writes many more .ips files for Apple's own analytics than for faults
    /// (479-file customer extraction, Nov 2026: 360 analytics files for 81 kernel panics). Counting
    /// them diluted 81 hardware panics into a "No Hardware Issue" verdict.
    var countsInVerdict: Bool {
        switch self {
        case .kernelPanic, .watchdog, .appCrash, .jetsam, .gpuEvent, .otaUpdate: true
        case .thermal, .diskResource, .resetRecord, .telemetry, .unknown: false
        }
    }

    /// Analytics collected for Apple, not because something failed. Hidden from the list by default.
    var isTelemetry: Bool { self == .telemetry }

    /// Maps the `bug_type` of an .ips header to a category.
    ///
    /// Sources: Apple's crash-report types as seen in real extractions (filename prefix → bug_type):
    /// panic-full 210, JetsamEvent 298, ExcUserFault/app 308-309, gpuEvent 284, OTAUpdate 183,
    /// <daemon> watchdog stackshot 409 (namespace WATCHDOG), *.diskwrites_resource 145,
    /// *.cpu_resource 202, ResetCounter 115, stacks 288, SiriSearchFeedback 313, xp_amp 225/237,
    /// SFA-* 226, WiFiConnectionQuality 233, proactive_event_tracker 303, Analytics 211.
    /// 313 was mapped to "Thermal Event" until Nov 2026: it is Siri search feedback.
    static func from(bugType: Int) -> CrashCategory {
        switch bugType {
        case 210: .kernelPanic
        case 298: .jetsam
        case 308, 309: .appCrash
        case 284: .gpuEvent
        case 183: .otaUpdate
        case 409: .watchdog
        case 145, 202: .diskResource
        case 115: .resetRecord
        case 211, 225, 226, 233, 237, 288, 303, 313: .telemetry
        default: .unknown
        }
    }
}

enum Severity: String, Codable, CaseIterable, Identifiable {
    case critical
    case hardware
    case software
    case informational

    var id: String { rawValue }

    var label: String {
        switch self {
        case .critical: "Critical"
        case .hardware: "Hardware"
        case .software: "Software"
        case .informational: "Info"
        }
    }

    /// `label`, translated, for the interface (exports keep `label`).
    var displayName: String {
        switch self {
        case .critical: NSLocalizedString("Critical", bundle: .main, comment: "Severity")
        case .hardware: NSLocalizedString("Hardware", bundle: .main, comment: "Severity")
        case .software: NSLocalizedString("Software", bundle: .main, comment: "Severity")
        case .informational: NSLocalizedString("Info", bundle: .main, comment: "Severity")
        }
    }

    /// 0 = most severe. Single ordering used by every sort (list, patterns, verdict).
    var rank: Int {
        switch self {
        case .critical: 0
        case .hardware: 1
        case .software: 2
        case .informational: 3
        }
    }

}

/// Where a fault comes from — a separate axis from how grave it is (`Severity`).
///
/// WHY (task #3, 2026-11-28): `critical` meant gravity in the knowledge base, but the verdict
/// read it as "hardware": a memory exhaustion (jetsam) or a kernel use-after-free counted as a
/// failing PART and the technician was sent to change one. Product rule: « critical » is a
/// gravity; only a declared hardware origin designates a part, and an undetermined one never
/// names it.
enum FaultOrigin: String, Codable, Sendable {
    case hardware
    case software
    case undetermined

    /// The pattern's declared `origin`, else the old reading of its severity: a knowledge base
    /// published before the field (or a cache written by 1.3.1) behaves exactly as it did.
    static func resolve(declared: String?, severity: Severity) -> FaultOrigin {
        if let declared, let origin = FaultOrigin(rawValue: declared) { return origin }
        return legacy(severity)
    }

    static func legacy(_ severity: Severity) -> FaultOrigin {
        severity == .critical || severity == .hardware ? .hardware : .software
    }
}

struct StackFrame: Codable, Sendable {
    let index: Int
    let image: String?
    let address: String?
    let symbol: String?
}

struct CrashLog: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let fileName: String
    let bugType: Int
    let category: CrashCategory
    let timestamp: Date
    let osVersion: String
    let buildVersion: String?
    let deviceModel: String
    let deviceName: String?

    // Panic-specific
    let panicString: String?
    let missingSensors: [String]
    let faultingService: String?
    let cpuCaller: String?

    // App crash-specific
    let processName: String?
    let bundleID: String?
    let exceptionType: String?
    let terminationReason: String?
    let faultingThread: Int?

    // GPU-specific
    let gpuRestartReason: String?
    let gpuSignature: Int?

    // Jetsam-specific
    let largestProcess: String?
    let freePages: Int?
    let activePages: Int?

    // OTA-specific
    let restoreError: Int?

    // Raw
    let rawMetadata: String
    let rawBody: String

    // Diagnosis (set after analysis)
    var diagnosis: Diagnosis?

    /// True if this event forces a full device reboot (kernel panic, watchdog, severe thermal shutdown).
    var isRebootEvent: Bool {
        category == .kernelPanic || category == .watchdog
        || (category == .thermal && (panicString?.lowercased().contains("thermal shutdown") == true
                                      || faultingService?.lowercased() == "critical"))
    }

    /// `"is_simulated": 1` in the header: iOS wrote a crash-shaped snapshot (ExcUserFault…) of a
    /// process it did NOT kill. Derived from the stored header so old caches need no migration.
    var isSimulated: Bool {
        guard rawMetadata.contains("is_simulated"),
              let header = try? JSONSerialization.jsonObject(with: Data(rawMetadata.utf8)) as? [String: Any]
        else { return false }
        return (header["is_simulated"] as? NSNumber)?.boolValue ?? false
    }

    /// Written by the Apple Watch paired with the iPhone: an extraction carries its logs under
    /// `ProxiedDevice-<id>/`, headed "Watch OS …". Read from the stored header, so old caches
    /// need no migration.
    var isFromPairedWatch: Bool {
        osVersion.range(of: "watch", options: .caseInsensitive) != nil
    }

    /// Input of the verdict: a fault category that really happened, on the iPhone itself.
    /// WHY simulated excluded: 2 simulated SpringBoard reports outranked 81 hardware panics.
    /// WHY the watch excluded: its app crashes said nothing about the iPhone on the bench, yet
    /// they counted in its verdict (task #9, Sam's iPhone 16: 6 WhatsAppWatchApp crashes).
    var countsAsFault: Bool { category.countsInVerdict && !isSimulated && !isFromPairedWatch }

    static func == (lhs: CrashLog, rhs: CrashLog) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
