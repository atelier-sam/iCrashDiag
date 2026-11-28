import Foundation

struct Diagnosis: Codable, Sendable {
    let patternID: String
    let title: String
    let severity: Severity
    let component: String
    let confidencePercent: Int
    let probabilities: [Probability]
    let repairSteps: [String]
    let testProcedure: [String]
    let affectedModels: [String]
    let relatedPatterns: [String]
    /// Absent from caches written before 1.4.0: `pointsAtHardware` then reads the severity.
    var origin: FaultOrigin? = nil

    /// What the hardware verdict counts and what may name a part (`FaultOrigin`).
    var pointsAtHardware: Bool { (origin ?? .legacy(severity)) == .hardware }
}

struct Probability: Codable, Sendable {
    let cause: String
    let percent: Int
    let description: String
}
