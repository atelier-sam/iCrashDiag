import Foundation
import Testing
@testable import iCrashDiag

/// The reference table and the decoders: a real phone must come out with the right PART.
///
/// WHY these tests exist: on 2026-12-01 a customer iPhone 15 (250 panics, wireless charge coil)
/// came out as "proximity sensor" in 1.3.1 and as "software, 77 %" in the 1.4.0 candidate. No
/// test held a real panic of a real phone against the part it names. These do, and a delivery
/// does not leave while one is red.
@Suite("Part reference — decoders, table, witnesses")
struct PartReferenceTests {

    let kb = Fixtures.knowledgeBase
    var engine: DiagnosisEngine { DiagnosisEngine(knowledgeBase: kb) }

    // MARK: - Table integrity

    @Test("every line is sourced, names a known part and known models")
    func tableIsSourcedAndConsistent() throws {
        let ref = kb.partReference
        #expect(ref.entries.count >= 40, "part-reference.json did not load (\(ref.entries.count) lines)")
        let partIDs = Set(ref.parts.map(\.id))
        for e in ref.entries {
            #expect(!e.sources.isEmpty, "\(e.signal) has no source")
            #expect(e.sources.allSatisfy { $0.hasPrefix("https://") }, "\(e.signal): a source is not a URL")
            #expect(partIDs.contains(e.part), "\(e.signal) names unknown part \(e.part)")
            #expect(e.alternatives.allSatisfy(partIDs.contains), "\(e.signal) has an unknown alternative")
            for m in e.models where m != "*" {
                #expect(kb.modelName(for: m) != nil, "\(m) is missing from iphone-models.json")
            }
            if e.signal.kind == .smcWord {
                #expect(PanicSignalReader.parseWord(e.signal.value) != nil, "unreadable SMC word \(e.signal.value)")
                #expect(!e.models.contains("*"), "an SMC code is model-specific: \(e.signal.value)")
            }
        }
        // Every part speaks French: the technician reads the verdict in the app's language.
        for p in ref.parts {
            #expect(!p.nameFR.isEmpty && !p.benchTestFR.isEmpty, "\(p.id) lacks its French text")
        }
    }

    @Test("one model never maps one code to two different parts on two lines")
    func noConflictingLines() {
        var seen: [String: String] = [:]
        for e in kb.partReference.entries {
            for m in e.models {
                let key = "\(m)|\(e.signal.kind.rawValue)|\(e.signal.value.lowercased())|\(e.signal.slot.map(String.init) ?? "*")"
                if let other = seen[key] { #expect(other == e.part, "\(key): \(other) vs \(e.part)") }
                seen[key] = e.part
            }
        }
    }

    // MARK: - Decoders

    @Test("reads the SMC word and its slot, hex or decimal; the duplicated block counts once")
    func readsSensorWords() {
        #expect(PanicSignalReader.signals(in: Fixtures.smcCoilIPhone15Reason)
                == [.smcSensorWord(slot: 1, value: 0x200000)])
        #expect(PanicSignalReader.smcSensorWords(in: "S.sensor array 0 - 7 is 169, 0, 0")
                    .map(\.value) == [169])
        #expect(PanicSignalReader.smcSensorWords(in: "S.sensor array 0 - 4 is 0, 3145728, 0\nnext")
                    .map(\.slot) == [1])
    }

    @Test("SMC keys after 'SMC BSC failure,' — and none in the iPhone 15 'spreadsheet' form")
    func readsSMCKeys() {
        #expect(PanicSignalReader.smcKeys(in: Fixtures.smcBatteryReason) == ["TB0T"])
        #expect(PanicSignalReader.smcKeys(in: Fixtures.smcCoilIPhone15Reason).isEmpty)
    }

    // MARK: - Witnesses (real phones)

    @Test("iPhone 15, SMC 0x200000 → wireless charge coil, paired part, evidence quoted")
    func witnessIPhone15Coil() throws {
        let crash = try #require(try Fixtures.parse([Fixtures.kernelPanic(reason: Fixtures.smcCoilIPhone15Reason, product: "iPhone15,4")]).first)
        let d = try #require(engine.diagnose(crash: crash))
        #expect(d.patternID == "ref:wireless_coil")
        #expect(d.method == .reference)
        #expect(d.pointsAtHardware)
        #expect(d.pairing == true)
        #expect(d.evidence == ["SMC S.sensor array [1] = 0x200000"])
        #expect(!(d.sources ?? []).isEmpty)
        // The line's note is for whoever maintains the table ("KB said 'Proximity sensor'…"),
        // never a repair step shown to the technician.
        #expect(!d.repairSteps.contains { $0.contains("KB said") || $0.contains("2026-12-01") })
        // The customer's phone had its coil flex unplugged: the cheapest check comes first, the
        // part itself later, never « Replace » as the first step.
        let causes = try #require(d.hypotheses)
        #expect(causes.first?.cause.localizedCaseInsensitiveContains("unplugged") == true)
        #expect(causes.contains { $0.cause.localizedCaseInsensitiveContains("not genuine") })
        #expect(!(d.repairSteps.first ?? "").hasPrefix("Replace"))
    }

    @Test("every part of the table lists its causes, an unplugged or badly seated connection first")
    func everyPartListsItsCauses() throws {
        for part in Fixtures.knowledgeBase.partReference.parts {
            let causes = try #require(part.causes, "\(part.id) has no causes")
            #expect(causes.count >= 2, "\(part.id)")
            #expect(causes.allSatisfy { !$0.causeFR.isEmpty && !$0.checkFR.isEmpty && !$0.causeEN.isEmpty && !$0.checkEN.isEmpty }, "\(part.id)")
            let first = causes[0].causeEN.lowercased()
            #expect(first.contains("unplugged") || first.contains("seated"), "\(part.id): \(first)")
        }
    }

    @Test("a source is named by its site, through the Wayback Machine too")
    func sourceNames() {
        #expect(SourceName.parse("https://www.ifixit.com/Wiki/iPhone_SMC_Panic_Assertion_Failed")?.name == "iFixit")
        #expect(SourceName.parse("https://web.archive.org/web/20251205093842/https://repair.wiki/w/How_To_Fix (unplug test)")?.name == "repair.wiki")
        #expect(SourceName.parse("https://discussions.apple.com/thread/256049636 (iPhone15,4, no outcome)")?.name == "Apple Community")
        #expect(SourceName.parse("https://www.ipadrehab.com/article.cfm?ArticleNumber=49")?.name == "iPad Rehab")
        #expect(SourceName.parse("iPad Rehab, article 49") == nil)
        #expect(SourceName.parse("https://www.reddit.com/r/mobilerepair/comments/1goz7fa/")?.name == "Reddit r/mobilerepair")
        #expect(SourceName.parse("https://communities.apple.com/de/thread/255829902")?.name == "Apple Community")
    }

    @Test("same code on an iPhone 14 → front sensor flex: the model decides, not the code alone")
    func sameCodeOtherModel() throws {
        let crash = try #require(try Fixtures.parse([Fixtures.kernelPanic(reason: Fixtures.smcCoilIPhone15Reason, product: "iPhone14,7")]).first)
        #expect(engine.diagnose(crash: crash)?.patternID == "ref:front_sensor_flex")
    }

    @Test("iPhone 16, SMC 169 + TB0T → battery")
    func witnessIPhone16Battery() throws {
        let crash = try #require(try Fixtures.parse([Fixtures.kernelPanic(reason: Fixtures.smcBatteryReason, product: "iPhone17,3")]).first)
        let d = try #require(engine.diagnose(crash: crash))
        #expect(d.patternID == "ref:battery")
        #expect(d.pointsAtHardware)
    }

    @Test("iPhone SE 2, 'Missing sensor(s): mic1' → charge port flex")
    func witnessSE2Mic1() throws {
        let reason = """
        panic(cpu 2 caller 0xfffffff000000000): userspace watchdog timeout: no successful checkins from thermalmonitord (2 induced crashes) service returned not alive with context : is_alive_func returned unhealthy : current 6fffffffffff, mask 1fffffffffff, expected 1fffffffffff. SD: 1 BC: 1 RC: 1 BS: 1, Missing sensor(s): mic1

        """
        let crash = try #require(try Fixtures.parse([Fixtures.kernelPanic(reason: reason, product: "iPhone12,8")]).first)
        #expect(engine.diagnose(crash: crash)?.patternID == "ref:charge_port_flex")
    }

    @Test("an SMC code the table does not list → said as such, with the code, never a guess")
    func unlistedCodeIsSaid() throws {
        let reason = Fixtures.smcCoilIPhone15Reason.replacingOccurrences(of: "0x200000", with: "0x40")
        let crash = try #require(try Fixtures.parse([Fixtures.kernelPanic(reason: reason, product: "iPhone15,4")]).first)
        let d = try #require(engine.diagnose(crash: crash))
        #expect(d.patternID == "smc:undecoded")
        #expect(d.method == .undecodedSignal)
        #expect(d.evidence == ["SMC S.sensor array [1] = 0x40"])
    }

    @Test("a generic panic no longer passes for an explained one: 'panic(' and 'prox' are gone")
    func genericKeywordsPurged() {
        let all = kb.patterns.flatMap(\.keywords).map { $0.lowercased() }
        #expect(!all.contains("panic("))
        #expect(!all.contains("prox"))
        #expect(!all.contains("aop panic"))
    }
}
