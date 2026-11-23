import AppKit
import Foundation
import Testing
@testable import iCrashDiag

/// Walls of the "What's New" chain: the delivered version always has notes, and the notes are
/// well-formed. `scripts/livrer.sh` runs these tests on the release commit before tagging it.
@Suite("Changelog")
struct ChangelogTests {

    private static func semver(_ v: String) -> [Int] { v.split(separator: ".").compactMap { Int($0) } }

    private var plistVersion: String {
        get throws {
            let url = Fixtures.repoRoot.appendingPathComponent("iCrashDiag/Resources/Info.plist")
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
            return try #require(plist?["CFBundleShortVersionString"] as? String)
        }
    }

    @Test("the version in Info.plist has its own notes")
    func plistVersionHasNotes() throws {
        let v = try plistVersion
        #expect(Changelog.entry(for: v) != nil, "no Changelog entry for \(v): run scripts/livrer.sh, never bump by hand")
    }

    @Test("the newest notes are those of the Info.plist version")
    func newestIsCurrent() throws {
        #expect(Changelog.entries.first?.version == (try plistVersion))
    }

    @Test("versions are unique and strictly descending")
    func versionsDescending() {
        let versions = Changelog.entries.map { Self.semver($0.version) }
        for (a, b) in zip(versions, versions.dropFirst()) {
            #expect(a.lexicographicallyPrecedes(b) == false && a != b, "\(a) must be newer than \(b)")
        }
    }

    @Test("every entry has items, a valid month and real SF Symbols")
    func wellFormed() {
        for e in Changelog.entries {
            #expect(!e.items.isEmpty, "\(e.version): no item — a delivery must say what changed")
            #expect(e.month.wholeMatch(of: /\d{4}-\d{2}/) != nil, "\(e.version): month \(e.month)")
            for item in e.items {
                #expect(NSImage(systemSymbolName: item.icon, accessibilityDescription: nil) != nil,
                        "\(e.version): unknown SF Symbol \(item.icon)")
                #expect(!item.title.isEmpty, "\(e.version): empty title")
            }
        }
    }

    @Test("generated versions come after the frozen legacy ones")
    func generatedAfterLegacy() throws {
        let newestLegacy = try #require(Changelog.legacy.first).version
        #expect(newestLegacy == "1.3.1")
        for e in Changelog.generated {
            #expect(Self.semver(newestLegacy).lexicographicallyPrecedes(Self.semver(e.version)))
        }
    }

    @Test("a trailer phrase splits into title and detail")
    func split() {
        #expect(ChangelogItem.split("Fair verdict — Panics are no longer drowned.") == ("Fair verdict", "Panics are no longer drowned."))
        #expect(ChangelogItem.split("Just a title") == ("Just a title", ""))
        let item = ChangelogItem(kind: .fix, en: "Buy screen — Fits any screen.", fr: "Écran d'achat — Tient sur tout écran.")
        #expect(item.icon == ChangelogKind.fix.defaultIcon)
        #expect(item.titleFR == "Écran d'achat")
    }
}
