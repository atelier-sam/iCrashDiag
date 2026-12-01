import Foundation
import Testing
@testable import iCrashDiag

/// Integrity of the knowledge base shipped in the app and of its OTA mirror.
@Suite("KnowledgeBase")
struct KnowledgeBaseTests {

    let kb = Fixtures.knowledgeBase

    @Test("bundled knowledge base loads every file")
    func loads() {
        #expect(kb.patterns.count >= 271)
        #expect(!kb.models.isEmpty)
        #expect(!kb.components.isEmpty)
        #expect(kb.version != "unknown")
    }

    @Test("pattern ids are unique")
    func uniqueIDs() {
        let ids = kb.patterns.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test("every pattern is well-formed")
    func wellFormed() {
        for p in kb.patterns {
            #expect(!p.keywords.isEmpty, "\(p.id): no keyword")
            #expect((0...100).contains(p.confidence), "\(p.id): confidence \(p.confidence)")
            #expect(Severity(rawValue: p.severity) != nil, "\(p.id): severity \(p.severity)")
            #expect(p.probabilities.map(\.percent).reduce(0, +) == 100, "\(p.id): probabilities ≠ 100")
        }
    }

    @Test("version.json and panic-patterns.json carry the same version")
    func versionsAgree() throws {
        let patternsData = try Data(contentsOf: Fixtures.bundledKnowledge.appendingPathComponent("panic-patterns.json"))
        let patterns = try JSONDecoder().decode(PatternsFile.self, from: patternsData)
        #expect(patterns.version == kb.version)
    }

    /// Installed apps ≤ 1.3.x download from the root `knowledge/` folder: it must be an exact
    /// copy of the bundled source. Fix with `bash scripts/sync-knowledge.sh`.
    @Test("root knowledge/ mirror is identical to the bundled knowledge base",
          arguments: ["version.json", "panic-patterns.json", "iphone-models.json", "components.json", "part-reference.json"])
    func mirrorIsIdentical(file: String) throws {
        let source = try Data(contentsOf: Fixtures.bundledKnowledge.appendingPathComponent(file))
        let mirror = try Data(contentsOf: Fixtures.repoRoot.appendingPathComponent("knowledge").appendingPathComponent(file))
        #expect(source == mirror, "\(file) differs: run scripts/sync-knowledge.sh")
    }

    // MARK: - Downloaded vs bundled selection

    private func writeKB(version: String, patterns: Int) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("icd-kb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"version":"\#(version)","minAppVersion":"1.0"}"#.utf8).write(to: dir.appendingPathComponent("version.json"))
        let one = #"{"id":"p%d","keywords":["kw%d"],"category":"kernelPanic","component":"battery","severity":"hardware","confidence":50,"title":"t","diagnosis":"d","probabilities":[{"cause":"c","percent":100,"description":"d"}],"repair_steps":[],"test_procedure":[],"models_affected":[],"related_patterns":[]}"#
        let list = (0..<patterns).map { String(format: one, $0, $0) }.joined(separator: ",")
        try Data(#"{"version":"\#(version)","patterns":[\#(list)]}"#.utf8).write(to: dir.appendingPathComponent("panic-patterns.json"))
        return dir
    }

    @Test("an older download never overrides a newer bundled knowledge base")
    func olderDownloadIgnored() throws {
        let downloaded = try writeKB(version: "2026.04.10", patterns: 32)
        let bundled = try writeKB(version: "2026.11.23", patterns: 3)
        #expect(KnowledgeBase.selectDirectory(downloaded: downloaded, bundled: bundled) == bundled)
    }

    @Test("a newer valid download is used")
    func newerDownloadUsed() throws {
        let downloaded = try writeKB(version: "2026.12.01", patterns: 3)
        let bundled = try writeKB(version: "2026.11.23", patterns: 3)
        #expect(KnowledgeBase.selectDirectory(downloaded: downloaded, bundled: bundled) == downloaded)
    }

    @Test("an empty download is ignored")
    func emptyDownloadIgnored() throws {
        let downloaded = try writeKB(version: "2027.01.01", patterns: 0)
        let bundled = try writeKB(version: "2026.11.23", patterns: 3)
        #expect(KnowledgeBase.selectDirectory(downloaded: downloaded, bundled: bundled) == bundled)
    }
}
