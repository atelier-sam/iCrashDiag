import Foundation
import Testing
@testable import iCrashDiag

/// The real-case base: the forum cases shipped with the KB, how a case is tied to a reading, how
/// cases are counted, and the shop's own cases kept on the Mac.
///
/// WHY: Sam, 2026-12-02 — « une base de cas réels qui se met à jour. Si c'est pas le cas, c'est
/// un problème. » Only a yes/no vote existed (0 answers, never read back). A case tied to the
/// wrong model or counted from one anecdote would mislead a technician who orders a part on it.
@Suite("Real cases — bundled base, matching, counting, local store")
struct RealCaseTests {

    let kb = Fixtures.knowledgeBase
    var engine: DiagnosisEngine { DiagnosisEngine(knowledgeBase: kb, french: true) }

    // MARK: - Bundled base

    @Test("every bundled case is complete, sourced and names known parts and models")
    func bundledCasesAreConsistent() throws {
        let cases = kb.realCases
        #expect(cases.count >= 20, "real-cases.json did not load (\(cases.count) cases)")
        #expect(Set(cases.map(\.id)).count == cases.count, "duplicate case id")
        let partIDs = Set(kb.partReference.parts.map(\.id))
        for c in cases {
            #expect(c.origin == .forum, "\(c.id): only forum cases ship in the KB")
            #expect(c.source?.hasPrefix("https://") == true, "\(c.id) has no thread")
            #expect(c.summaryFR?.isEmpty == false && c.summaryEN?.isEmpty == false, "\(c.id) lacks its sentence")
            #expect(kb.modelName(for: c.model) != nil, "\(c.id): \(c.model) is missing from iphone-models.json")
            #expect(c.part.map(partIDs.contains) ?? true, "\(c.id) names unknown part \(c.part ?? "")")
            #expect(c.date.range(of: #"^\d{4}-\d{2}$"#, options: .regularExpression) != nil, "\(c.id): date \(c.date)")
            if c.signal.kind == .smcWord {
                #expect(PanicSignalReader.parseWord(c.signal.value) != nil, "\(c.id): unreadable word \(c.signal.value)")
            }
        }
    }

    @Test("real-cases.json carries the KB version")
    func versionAgrees() throws {
        let data = try Data(contentsOf: Fixtures.bundledKnowledge.appendingPathComponent("real-cases.json"))
        let file = try JSONDecoder().decode(RealCasesFile.self, from: data)
        #expect(file.version == kb.version)
    }

    // MARK: - Matching

    /// Angèle's reading (iPhone 15, 0x200000 = coil) gets the iPhone 15 cases of that code, and
    /// none of the iPhone 14 ones where the same word means the front sensor flex.
    @Test("a case is tied to the same code on a model of the same table line, never across generations")
    func matchingFollowsTheTableLine() throws {
        let iPhone15 = try #require(engine.referenceDiagnosis(model: "iPhone15,4", signals: [.smcSensorWord(slot: 1, value: 0x200000)]))
        #expect(iPhone15.signal?.value == "0x200000")
        let matched = RealCases.matching(iPhone15, in: [kb.realCases])
        #expect(Set(matched.map(\.id)) == ["forum-F1-01", "forum-F1-02", "forum-F1-03", "forum-F1-04"])

        let iPhone14 = try #require(engine.referenceDiagnosis(model: "iPhone14,7", signals: [.smcSensorWord(slot: 1, value: 0x200000)]))
        let matched14 = RealCases.matching(iPhone14, in: [kb.realCases])
        #expect(!matched14.isEmpty)
        #expect(matched14.allSatisfy { $0.model.hasPrefix("iPhone14,") }, "an iPhone 15 case leaked onto an iPhone 14 reading")
        #expect(matched14.allSatisfy { $0.part == nil || $0.part == "front_sensor_flex" })
    }

    @Test("a reading without a decoded code gets no case")
    func keywordReadingHasNoCase() throws {
        var diagnosis = try #require(engine.referenceDiagnosis(model: "iPhone15,4", signals: [.smcSensorWord(slot: 1, value: 0x200000)]))
        diagnosis.signal = nil
        #expect(RealCases.matching(diagnosis, in: [kb.realCases]).isEmpty)
    }

    @Test("the shop's own copy wins over the same case sent back by the service")
    func ownCaseIsNotCountedTwice() throws {
        let diagnosis = try #require(engine.referenceDiagnosis(model: "iPhone15,4", signals: [.smcSensorWord(slot: 1, value: 0x200000)]))
        let mine = Self.make(id: "x1", origin: .mine)
        let echoed = Self.make(id: "x1", origin: .atelier)
        let matched = RealCases.matching(diagnosis, in: [[mine], [echoed], kb.realCases])
        #expect(matched.filter { $0.id == "x1" }.map(\.origin) == [.mine])
    }

    // MARK: - Counting

    @Test("a count is shown from three cases, never below; groups that fixed phones come first")
    func tallies() {
        let two = [Self.make(id: "a", outcome: .fixed), Self.make(id: "b", outcome: .notFixed)]
        let tallyOfTwo = RealCaseTally.group(two)
        #expect(tallyOfTwo.count == 1)
        #expect(tallyOfTwo.first?.isCount == false)

        let three = two + [Self.make(id: "c", outcome: .fixed)]
        let tally = RealCaseTally.group(three)
        #expect(tally.first?.isCount == true)
        #expect(tally.first?.fixed == 2 && tally.first?.total == 3)

        let mixed = three + [Self.make(id: "d", action: .replace, partKind: .compatible, outcome: .notFixed)]
        #expect(RealCaseTally.group(mixed).map(\.fixed) == [2, 0], "the group that fixed phones must come first")
    }

    // MARK: - Local store

    @Test("own cases survive a reload, newest first; a delete and the sent list persist")
    func storeRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cases-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CaseStore(directory: dir)
        try store.save(Self.make(id: "old"))
        try store.save(Self.make(id: "new"))
        #expect(CaseStore(directory: dir).mine().map(\.id) == ["new", "old"])
        try store.delete(id: "old")
        #expect(CaseStore(directory: dir).mine().map(\.id) == ["new"])
        try store.markSent("new")
        #expect(CaseStore(directory: dir).sentIDs() == ["new"])
        try store.replaceCommunity([Self.make(id: "s", origin: .atelier)])
        #expect(CaseStore(directory: dir).community().map(\.id) == ["s"])
    }

    @Test("a case written by the app reads back with the same fields (the service speaks this JSON)")
    func jsonShape() throws {
        let c = Self.make(id: "j", partKind: .donor)
        let data = try JSONEncoder().encode(c)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["part_kind"] as? String == "donor")
        #expect(object["outcome"] as? String == "fixed")
        #expect(try JSONDecoder().decode(RealCase.self, from: data) == c)
    }

    /// The exact body `GET /cases` returned from the worker run locally (wrangler dev + local D1,
    /// 2026-12-02): the app must read it as a shop's case.
    @Test("the service's published list decodes as shops' cases")
    func serviceResponseDecodes() throws {
        let body = #"{"cases":[{"id":"61866471-cfe6-4ea4-ad81-5e06e427bb26","model":"iPhone15,4","signal":{"kind":"smc_word","value":"0x200000","slot":null},"part":"wireless_coil","action":"reseat","part_kind":"none","outcome":"fixed","origin":"atelier","source":null,"date":"2026-12"}]}"#
        struct List: Decodable { let cases: [RealCase] }
        let list = try JSONDecoder().decode(List.self, from: Data(body.utf8))
        let c = try #require(list.cases.first)
        #expect(c.origin == .atelier && c.action == .reseat && c.partKind == RealCase.PartKind.none && c.outcome == .fixed)
        let diagnosis = try #require(engine.referenceDiagnosis(model: "iPhone15,4", signals: [.smcSensorWord(slot: 1, value: 0x200000)]))
        #expect(c.matches(diagnosis))
    }

    static func make(id: String, origin: RealCase.Origin = .mine, action: RealCase.Action = .reseat,
                     partKind: RealCase.PartKind = .none, outcome: RealCase.Outcome = .fixed) -> RealCase {
        RealCase(id: id, model: "iPhone15,4",
                 signal: .init(kind: .smcWord, value: "0x200000", slot: nil),
                 part: "wireless_coil", action: action, partKind: partKind, outcome: outcome,
                 origin: origin, source: nil, date: "2026-12", summaryEN: nil, summaryFR: nil)
    }
}
