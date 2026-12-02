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
    /// How the verdict was reached (absent in caches before the reference table: `.keyword`).
    var method: Method? = nil
    /// The log lines that justify the verdict, as a technician would quote them.
    var evidence: [String]? = nil
    /// Certainty of the reference line (`.reference` only).
    var certainty: PartReference.Certainty? = nil
    /// Where the reference line comes from (`.reference` only).
    var sources: [String]? = nil
    /// The part is serialized to the board: only a genuine part paired by Apple's tool clears it.
    var pairing: Bool? = nil
    /// The possible causes of a decoded code, cheapest to check first (`PartReference.Part.causes`).
    /// Nil for keyword readings and for caches written before 2026-12-02.
    var hypotheses: [Hypothesis]? = nil
    /// The decoded code of the matched table line (`.reference` only): what real cases are
    /// matched on (`RealCase.matches`). Nil for keyword readings and caches before 2026-12-02.
    var signal: PartReference.SignalKey? = nil

    struct Hypothesis: Codable, Sendable, Hashable {
        let cause: String
        let check: String
        let source: String?
    }

    enum Method: String, Codable, Sendable {
        /// Decoded signal found in the reference table for this exact model.
        case reference
        /// Decoded signal (SMC code…) that the table does not list for this model: said as such.
        case undecodedSignal
        /// Keyword match in the legacy pattern base: an approximate reading, never a part order.
        case keyword
    }

    var isApproximate: Bool { (method ?? .keyword) == .keyword }

    /// What the hardware verdict counts and what may name a part (`FaultOrigin`).
    var pointsAtHardware: Bool { (origin ?? .legacy(severity)) == .hardware }
}

struct Probability: Codable, Sendable {
    let cause: String
    let percent: Int
    let description: String
}
