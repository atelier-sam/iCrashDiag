import Foundation

final class KnowledgeBase: Sendable {
    let patterns: [PatternDefinition]
    let models: [String: ModelDefinition]
    let components: [String: ComponentDefinition]
    let version: String
    /// (model, decoded signal) → part. Consulted BEFORE the keyword patterns (`DiagnosisEngine`).
    let partReference: PartReference
    /// Repairs read in public threads (`real-cases.json`), updated with the KB. Shops' cases come
    /// from the community service and this Mac's own from `CaseStore`, merged by `RealCases`.
    let realCases: [RealCase]
    /// `patterns[i].keywords`, lowercased and encoded once at load (matching runs once per
    /// log × pattern × keyword).
    private let compiledKeywords: [[Keyword]]

    /// A keyword ready for byte search.
    struct Keyword: Sendable {
        let utf8: [UInt8]
        /// Length in characters: the specificity used to break confidence ties.
        let length: Int
        /// Short keywords match only as a whole word (`wholeWordMaxLength`).
        let wholeWord: Bool
        /// A keyword that starts / ends with a digit never extends into another number:
        /// "error 9" must not match "error 90", nor "4014" match "14014".
        let digitBefore: Bool
        let digitAfter: Bool

        init(_ keyword: String) {
            let lowered = keyword.lowercased()
            utf8 = Array(lowered.utf8)
            length = lowered.count
            wholeWord = lowered.count <= KnowledgeBase.wholeWordMaxLength
            digitBefore = self.utf8.first.map(KnowledgeBase.isASCIIDigit) ?? false
            digitAfter = self.utf8.last.map(KnowledgeBase.isASCIIDigit) ?? false
        }
    }

    /// Directory where OTA updates of the knowledge base are written (KnowledgeBaseManager).
    static var downloadedDirectory: URL {
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("iCrashDiag/knowledge", isDirectory: true)
    }

    /// Every file of one KB set: what the OTA download fetches (all or nothing), what the mirror
    /// test compares. `scripts/sync-knowledge.sh` repeats the list (bash): keep the two in step.
    static let files = ["version.json", "panic-patterns.json", "iphone-models.json", "components.json",
                        "part-reference.json", "real-cases.json"]

    /// Knowledge base shipped inside the app.
    static var bundledDirectory: URL? {
        Bundle.module.url(forResource: "knowledge", withExtension: nil)
    }

    /// Loads the most recent usable knowledge base: the downloaded one (OTA) or the bundled one.
    ///
    /// WHY not "downloaded always wins" (the former behaviour): a KB is a versioned set. An old
    /// download (e.g. a 32-pattern KB from April) kept overriding a richer KB bundled in a newer
    /// app release — forever. Now the downloaded set is used only when it is valid AND strictly
    /// newer than the bundled one; files are never mixed between the two sets.
    convenience init() {
        let chosen = Self.selectDirectory(downloaded: Self.downloadedDirectory, bundled: Self.bundledDirectory)
        self.init(directory: chosen)
    }

    /// Loads every file from `directory` only (nil → empty KB). Used by tests and by `init()`.
    init(directory: URL?) {
        self.patterns = directory.flatMap { Self.decode(PatternsFile.self, $0, "panic-patterns.json")?.patterns } ?? []
        self.models = directory.flatMap { Self.decode(ModelsFile.self, $0, "iphone-models.json")?.models } ?? [:]
        self.components = directory.flatMap { Self.decode(ComponentsFile.self, $0, "components.json")?.components } ?? [:]
        self.version = directory.flatMap { Self.decode(VersionFile.self, $0, "version.json")?.version } ?? "unknown"
        self.partReference = directory.flatMap { Self.decode(PartReference.self, $0, "part-reference.json") } ?? .empty
        self.realCases = directory.flatMap { Self.decode(RealCasesFile.self, $0, "real-cases.json")?.cases } ?? []
        self.compiledKeywords = patterns.map { $0.keywords.map(Keyword.init) }
    }

    /// Picks the downloaded KB only if it decodes, has patterns, and its version is newer.
    static func selectDirectory(downloaded: URL, bundled: URL?) -> URL? {
        guard let dl = decode(VersionFile.self, downloaded, "version.json"),
              let dlPatterns = decode(PatternsFile.self, downloaded, "panic-patterns.json"),
              !dlPatterns.patterns.isEmpty else {
            return bundled
        }
        guard let bundled, let bd = decode(VersionFile.self, bundled, "version.json") else {
            return downloaded
        }
        return dl.version.compare(bd.version, options: .numeric) == .orderedDescending ? downloaded : bundled
    }

    /// Version of the KB `init()` would load — what the OTA check must compare against.
    static var effectiveVersion: String {
        guard let dir = selectDirectory(downloaded: downloadedDirectory, bundled: bundledDirectory),
              let v = decode(VersionFile.self, dir, "version.json") else { return "0" }
        return v.version
    }

    func modelName(for identifier: String) -> String? {
        models[identifier]?.name
    }

    /// The pattern that best explains `text`: highest confidence first, then the most specific
    /// matching keyword (the longest one).
    ///
    /// WHY the tie-break: a generic pattern and a specific one often share a confidence, and the
    /// first one in file order used to win. The longer keyword names the fault more precisely
    /// ("SMC BSC failure, TB0T" says more than "SMC Panic").
    ///
    /// WHY bytes (`memmem`) and not `String.contains`: Foundation's `contains` compares
    /// grapheme by grapheme. A panic's own description is ~21 KB; × ~1 000 keywords it took
    /// ~2 s per panic — 168 s for one customer iPhone (81 panics, Nov 2026). Both sides are
    /// lowercased with the same `lowercased()`, so byte equality is the substring test.
    func bestMatch(in text: String) -> PatternDefinition? {
        let haystack = Array(text.lowercased().utf8)
        var best: (index: Int, confidence: Int, specificity: Int)?
        haystack.withUnsafeBytes { hay in
            for (index, keywords) in compiledKeywords.enumerated() {
                var longest = 0
                for keyword in keywords where keyword.length > longest && Self.bytes(hay, contain: keyword) {
                    longest = keyword.length
                }
                guard longest > 0 else { continue }
                let confidence = patterns[index].confidence
                if let b = best, (b.confidence, b.specificity) >= (confidence, longest) { continue }
                best = (index, confidence, longest)
            }
        }
        return best.map { patterns[$0.index] }
    }

    /// Keywords this short only match as a whole word.
    /// WHY: 12 patterns use 3-letter keywords (asd, SIM, LCI, MSR, PMU…); as substrings they
    /// fire inside unrelated words ("simulated", "calcium").
    static let wholeWordMaxLength = 4

    /// Same test as `bestMatch` applies to one keyword (kept for tests and readability).
    static func text(_ text: String, contains keyword: String) -> Bool {
        Array(text.lowercased().utf8).withUnsafeBytes { bytes($0, contain: Keyword(keyword)) }
    }

    /// Byte substring search; a whole-word keyword must not touch a letter or a digit.
    static func bytes(_ hay: UnsafeRawBufferPointer, contain keyword: Keyword) -> Bool {
        let n = keyword.utf8.count
        guard n > 0, hay.count >= n, let base = hay.baseAddress else { return false }
        return keyword.utf8.withUnsafeBytes { needle -> Bool in
            guard let needleBase = needle.baseAddress else { return false }
            var offset = 0
            while offset <= hay.count - n {
                guard let found = memmem(base + offset, hay.count - offset, needleBase, n) else { return false }
                let start = base.distance(to: UnsafeRawPointer(found))
                let end = start + n
                let wordOK = !keyword.wholeWord
                    || (isBoundary(before: start, in: hay) && isBoundary(after: end, in: hay))
                let numberOK = !(keyword.digitBefore && start > 0 && isASCIIDigit(hay[start - 1]))
                    && !(keyword.digitAfter && end < hay.count && isASCIIDigit(hay[end]))
                if wordOK && numberOK { return true }
                offset = start + 1
            }
            return false
        }
    }

    /// Word boundary just before byte `index`: start of text, or a character that is neither a
    /// letter nor a digit ("é" continues a word, "—" or "→" does not).
    private static func isBoundary(before index: Int, in hay: UnsafeRawBufferPointer) -> Bool {
        guard index > 0 else { return true }
        let last = index - 1
        if hay[last] < 0x80 { return !isASCIIWordByte(hay[last]) }
        // Walk back over UTF-8 continuation bytes (10xxxxxx) to the lead byte.
        var first = last
        while first > 0 && first > last - 3 && hay[first] & 0xC0 == 0x80 { first -= 1 }
        return !isWordScalar(UnsafeRawBufferPointer(rebasing: hay[first...last]))
    }

    /// Word boundary at byte `index` (the byte after a match): end of text, or a character that
    /// is neither a letter nor a digit.
    private static func isBoundary(after index: Int, in hay: UnsafeRawBufferPointer) -> Bool {
        guard index < hay.count else { return true }
        let lead = hay[index]
        if lead < 0x80 { return !isASCIIWordByte(lead) }
        let width = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : 2
        return !isWordScalar(UnsafeRawBufferPointer(rebasing: hay[index..<min(index + width, hay.count)]))
    }

    fileprivate static func isASCIIDigit(_ b: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(b)
    }

    private static func isASCIIWordByte(_ b: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(b)
            || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(b)
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(b)
    }

    /// Same rule as the former `Character.isLetter || isNumber`, on one UTF-8 encoded character.
    private static func isWordScalar(_ utf8: UnsafeRawBufferPointer) -> Bool {
        guard let scalar = String(decoding: utf8, as: UTF8.self).unicodeScalars.first else { return false }
        return scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }

    func component(for id: String) -> ComponentDefinition? {
        components[id]
    }

    /// The part to show for a pattern's component id: its name in components.json, else the id
    /// made readable. WHY: 75 component ids cited by hardware patterns have no entry in
    /// components.json (2026-11-23), so the screen showed "gpu_chip" or "nand_chip".
    func componentName(for id: String) -> String {
        components[id]?.name ?? Self.readableComponentID(id)
    }

    /// "gpu_chip" → "GPU chip", "thermal_monitor_daemon" → "Thermal monitor daemon",
    /// "i2c_bus" → "I2C bus". An id that already reads as a name is returned unchanged.
    static func readableComponentID(_ id: String) -> String {
        guard id.contains("_") || id == id.lowercased() else { return id }
        let words = id.split(separator: "_").map { word -> String in
            let w = String(word)
            return acronyms.contains(w) ? w.uppercased() : w
        }
        guard let first = words.first else { return id }
        let head = acronyms.contains(first.lowercased()) ? first : first.prefix(1).uppercased() + first.dropFirst()
        return ([head] + words.dropFirst()).joined(separator: " ")
    }

    private static let acronyms: Set<String> = [
        "gpu", "cpu", "nand", "dram", "sep", "pmu", "sim", "gps", "usb", "i2c", "spmi", "oled", "ddic",
        "rf", "apfs", "xnu", "vm", "dart", "iommu", "agx", "ic", "nvm", "id", "als", "smc", "soc",
    ]

    // MARK: - Private loaders

    private static func decode<T: Decodable>(_ type: T.Type, _ dir: URL, _ file: String) -> T? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(file)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
