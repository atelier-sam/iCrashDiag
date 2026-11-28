import Foundation

struct PatternFrequency: Codable, Identifiable, Sendable {
    var id: String { patternID }
    let patternID: String
    let title: String
    let count: Int
    let severity: Severity
    let component: String
    /// Absent from caches written before 1.4.0: `pointsAtHardware` then reads the severity.
    var origin: FaultOrigin? = nil

    var pointsAtHardware: Bool { (origin ?? .legacy(severity)) == .hardware }
}

/// What the overview may claim. Four levels so the screen can never say "no issue" while
/// hardware faults are listed below it (customer iPhone 16, Nov 2026: "No Hardware Issue"
/// next to "Hardware Events: 81").
enum VerdictLevel: String, Codable, Sendable {
    /// Hardware/critical faults recur (≥ 3) or make ≥ 30 % of the crashes.
    case hardware
    /// Hardware/critical faults exist but are isolated: to watch, not to conclude on.
    case isolatedHardware
    /// Crashes exist, none points at hardware.
    case software
    /// No crash at all (only analytics or context logs).
    case clear
}

struct Verdict: Codable, Sendable {
    let level: VerdictLevel
    let confidence: Int
    let summary: String

    var isHardware: Bool { level == .hardware }
}

struct DateRange: Codable, Sendable {
    let start: Date
    let end: Date
}

struct AnalysisReport: Codable, Sendable {
    /// Crashes that feed the verdict (`CrashCategory.countsInVerdict`).
    let totalCrashes: Int
    /// Listed but never judged: resource excess, reset records, unknown log types.
    let otherLogsCount: Int
    /// Apple analytics files found in the folder and set aside.
    let telemetryCount: Int
    /// Crashes whose diagnosis is hardware or critical.
    let hardwareEvents: Int
    let dateRange: DateRange?
    let deviceModels: [String: Int]
    let osVersions: [String: Int]
    let categoryBreakdown: [String: Int]
    let topPatterns: [PatternFrequency]
    let sensorFrequency: [String: Int]
    let serviceFrequency: [String: Int]
    let crashesPerDay: [String: Int]
    let dominantDiagnosis: Diagnosis?
    let overallVerdict: Verdict
}
