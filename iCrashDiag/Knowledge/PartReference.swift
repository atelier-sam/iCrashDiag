import Foundation

/// The reference table: (exact model, decoded signal) → part, every line sourced.
///
/// WHY a table keyed by model: the same SMC word names different parts on different iPhones —
/// 0x200000 is the front sensor assembly on an iPhone 14 and the wireless charge coil on an
/// iPhone 15 (iFixit, "iPhone SMC Panic Assertion Failed"). A model-blind rule is wrong on one of
/// them by construction. WHY sources and certainty on every line: the previous base (272 patterns,
/// April 2026) had no source at all and hand-written percentages; a technician orders a part on
/// this verdict, so each line says where it comes from and how sure it is.
///
/// Shipped in the bundle and updated over the air like the rest of `knowledge/` (`main`).
struct PartReference: Codable, Sendable {
    let version: String
    let parts: [Part]
    let entries: [Entry]

    struct Part: Codable, Sendable, Identifiable {
        let id: String
        let nameEN: String
        let nameFR: String
        /// Serialized to the logic board: a used or aftermarket part reproduces the fault.
        let pairing: Bool
        /// What pairing means for this part (what is lost, what clears it).
        let pairingNoteEN: String?
        let pairingNoteFR: String?
        let benchTestEN: [String]
        let benchTestFR: [String]
        /// What can give this part's code, cheapest to check first: an unplugged flex, a
        /// non-genuine part, a torn flex, the part itself, the board. WHY: the code says the
        /// phone no longer reads the part, not that the part is broken; the customer iPhone 15
        /// of 2026-12-01 had its coil flex unplugged, and « Remplacer la bobine » was wrong.
        /// Optional: a table downloaded before this field still decodes.
        let causes: [Cause]?

        struct Cause: Codable, Sendable {
            let causeEN: String
            let causeFR: String
            let checkEN: String
            let checkFR: String
            let source: String?

            enum CodingKeys: String, CodingKey {
                case source
                case causeEN = "cause_en", causeFR = "cause_fr", checkEN = "check_en", checkFR = "check_fr"
            }
        }

        enum CodingKeys: String, CodingKey {
            case id, pairing, causes
            case nameEN = "name_en", nameFR = "name_fr"
            case pairingNoteEN = "pairing_note_en", pairingNoteFR = "pairing_note_fr"
            case benchTestEN = "bench_test_en", benchTestFR = "bench_test_fr"
        }
    }

    struct Entry: Codable, Sendable {
        /// Product identifiers (`iPhone15,4`), never marketing names.
        let models: [String]
        let signal: SignalKey
        let part: String
        /// Other parts the sources name for the same code (disputed or shared lines): ruled out
        /// at the bench after the first one.
        let alternatives: [String]
        let certainty: Certainty
        let sources: [String]
        let noteEN: String?
        let noteFR: String?

        enum CodingKeys: String, CodingKey {
            case models, signal, part, alternatives, certainty, sources
            case noteEN = "note_en", noteFR = "note_fr"
        }
    }

    /// How a signal is written in the table.
    struct SignalKey: Codable, Sendable, Hashable {
        enum Kind: String, Codable, Sendable { case smcWord = "smc_word", smcKey = "smc_key", missingSensor = "missing_sensor" }
        let kind: Kind
        /// `0x200000` for a word (hex, as repair tables print it), `TB0T`, `mic1`.
        let value: String
        /// Position in the S.sensor array when the source states it; nil = any position.
        let slot: Int?
    }

    enum Certainty: String, Codable, Sendable, Comparable {
        /// Two independent sources, or a published repair outcome.
        case documented
        case singleSource = "single_source"
        /// Sources disagree: the verdict says so and names the alternative.
        case disputed

        private var rank: Int { switch self { case .documented: 2; case .singleSource: 1; case .disputed: 0 } }
        static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
    }

    /// A line of the table that explains one signal of one model.
    struct Match: Sendable {
        let entry: Entry
        let part: Part
        let signal: PanicSignal
    }

    /// Every line explaining `signals` on `model`, best certainty first.
    func matches(model: String, signals: [PanicSignal]) -> [Match] {
        let partsByID = Dictionary(parts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Match] = []
        for signal in signals {
            // "*" = the sensor name means the same part on every model the sources cover
            // (prox, als, TB0V); SMC codes are always listed per model.
            for entry in entries where (entry.models.contains(model) || entry.models == ["*"])
                && Self.key(entry.signal, matches: signal) {
                guard let part = partsByID[entry.part] else { continue }
                out.append(Match(entry: entry, part: part, signal: signal))
            }
        }
        return out.sorted { $0.entry.certainty > $1.entry.certainty }
    }

    static func key(_ key: SignalKey, matches signal: PanicSignal) -> Bool {
        switch (key.kind, signal) {
        case let (.smcWord, .smcSensorWord(slot, value)):
            guard let wanted = PanicSignalReader.parseWord(key.value), wanted == value else { return false }
            return key.slot.map { $0 == slot } ?? true
        case let (.smcKey, .smcKey(k)):
            return key.value.caseInsensitiveCompare(k) == .orderedSame
        case let (.missingSensor, .missingSensor(name)):
            return key.value.caseInsensitiveCompare(name) == .orderedSame
        default:
            return false
        }
    }

    static let empty = PartReference(version: "0", parts: [], entries: [])
}
