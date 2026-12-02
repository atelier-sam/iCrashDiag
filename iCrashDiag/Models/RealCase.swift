import Foundation

/// One repair that really happened: a phone, its decoded code, what was done, and whether the
/// restarts stopped.
///
/// WHY this exists (Sam, 2026-12-02): the reference table says which part a code points at, from
/// pages that copy each other; it never says what fixed real phones. « Créer une bibliothèque
/// d'expérience d'après des vrais problèmes rencontrés ». A case is a fact with a source, never a
/// rule: the app shows the cases themselves, and a count only from three cases up
/// (`RealCaseTally.isCount`), never a percentage.
///
/// Three origins share this one shape (one thing, one face, wherever it is shown):
/// - `forum`: read in a public thread, `source` is the thread (bundled KB, `real-cases.json`);
/// - `atelier`: sent by a shop through the app, structured fields only, no free text, no log;
/// - `mine`: recorded on this Mac (kept locally, `CaseStore`), the shop's own memory.
struct RealCase: Codable, Sendable, Hashable, Identifiable {
    let id: String
    /// Product identifier (`iPhone15,4`), never a marketing name.
    let model: String
    let signal: PartReference.SignalKey
    /// The part the gesture touched (`PartReference.Part.id`); nil = no part (restore, swap…).
    let part: String?
    let action: Action
    let partKind: PartKind
    let outcome: Outcome
    let origin: Origin
    /// The thread the case was read in (`forum` only).
    let source: String?
    /// `YYYY-MM`.
    let date: String
    /// What the thread says, in a sentence (`forum` only; shops send no free text).
    let summaryEN: String?
    let summaryFR: String?

    enum Action: String, Codable, Sendable, CaseIterable {
        /// Plugged back / reseated the flex or the part.
        case reseat
        case replace
        /// Took the part out to test without it.
        case remove
        case clean
        /// Restore or iOS update, no part.
        case restore
        /// Board-level repair (connector, component).
        case board
        /// The whole phone was exchanged.
        case deviceSwap = "device_swap"
        case other
    }

    enum PartKind: String, Codable, Sendable, CaseIterable {
        case genuine, compatible, donor, none, unknown
    }

    enum Outcome: String, Codable, Sendable {
        case fixed
        case notFixed = "not_fixed"
    }

    enum Origin: String, Codable, Sendable {
        case forum, atelier, mine
    }

    enum CodingKeys: String, CodingKey {
        case id, model, signal, part, action, outcome, origin, source, date
        case partKind = "part_kind", summaryEN = "summary_en", summaryFR = "summary_fr"
    }

    /// Does this case describe the same reading as `diagnosis`: same decoded code, on a model the
    /// matched table line covers?
    ///
    /// WHY the table line's models and not the exact model: one SMC word means one part across the
    /// models of a line (iPhone 15 and 15 Plus), and a different part on another generation
    /// (0x200000 = coil on an iPhone 15, front sensor flex on an iPhone 14). WHY the exact word and
    /// not its bits: 0x300000 is listed as ONE code (charge port, iPhone 15 Pro); reading it as
    /// 0x100000 + 0x200000 would attach it to two lines it does not belong to.
    func matches(_ diagnosis: Diagnosis) -> Bool {
        guard let key = diagnosis.signal else { return false }
        return signal.kind == key.kind
            && signal.value.lowercased() == key.value.lowercased()
            && diagnosis.affectedModels.contains(model)
    }
}

/// The bundled file: forum cases, updated with the knowledge base (OTA from `main`).
struct RealCasesFile: Codable, Sendable {
    let version: String
    let cases: [RealCase]
}

/// Cases grouped by what was done (part, gesture, kind of part).
struct RealCaseTally: Sendable, Hashable, Identifiable {
    let part: String?
    let action: RealCase.Action
    let partKind: RealCase.PartKind
    let cases: [RealCase]

    var id: String { "\(part ?? "-")|\(action.rawValue)|\(partKind.rawValue)" }
    var fixed: Int { cases.filter { $0.outcome == .fixed }.count }
    var total: Int { cases.count }

    /// A count is shown only from three cases up: below, one or two anecdotes read as a rate.
    static let countThreshold = 3
    var isCount: Bool { total >= Self.countThreshold }

    /// Groups `cases`: groups that fixed phones first, then the larger ones; inside a group, the
    /// newest case first.
    static func group(_ cases: [RealCase]) -> [RealCaseTally] {
        let byKey = Dictionary(grouping: cases) { "\($0.part ?? "-")|\($0.action.rawValue)|\($0.partKind.rawValue)" }
        return byKey.values.compactMap { group -> RealCaseTally? in
            guard let first = group.first else { return nil }
            return RealCaseTally(part: first.part, action: first.action, partKind: first.partKind,
                                 cases: group.sorted { ($0.date, $0.id) > ($1.date, $1.id) })
        }
        .sorted { a, b in
            if a.fixed != b.fixed { return a.fixed > b.fixed }
            if a.total != b.total { return a.total > b.total }
            return a.id < b.id
        }
    }
}

enum RealCases {
    /// Every case that describes `diagnosis`, without duplicates: a shop's own case comes back
    /// from the server with the same id once shared, and the local copy wins.
    static func matching(_ diagnosis: Diagnosis, in sources: [[RealCase]]) -> [RealCase] {
        var seen = Set<String>()
        var out: [RealCase] = []
        for list in sources {
            for c in list where c.matches(diagnosis) && seen.insert(c.id).inserted {
                out.append(c)
            }
        }
        return out
    }
}
