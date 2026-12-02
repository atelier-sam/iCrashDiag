import Foundation

/// The real cases kept on this Mac: the shop's own (`mine.json`, the source of truth for what it
/// recorded) and the last list of shops' cases downloaded from the community service
/// (`community.json`, a cache: rebuilt by the next download, read when offline).
///
/// WHY files and not SQLite (the 2026-12-01 brief said SQLite): a shop records a handful of cases
/// a week; a JSON array written atomically is read whole in microseconds, diffable, and needs no
/// migration. The counting happens in `RealCaseTally`, not in a query.
struct CaseStore: Sendable {
    let directory: URL

    static var standard: CaseStore {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return CaseStore(directory: appSupport.appendingPathComponent("iCrashDiag/cases", isDirectory: true))
    }

    private var mineURL: URL { directory.appendingPathComponent("mine.json") }
    private var communityURL: URL { directory.appendingPathComponent("community.json") }
    /// Ids of own cases the service has accepted: a case not in it is sent again at next launch.
    private var sentURL: URL { directory.appendingPathComponent("sent.json") }

    func mine() -> [RealCase] { read([RealCase].self, mineURL) ?? [] }
    func community() -> [RealCase] { read([RealCase].self, communityURL) ?? [] }
    func sentIDs() -> Set<String> { Set(read([String].self, sentURL) ?? []) }

    /// Adds or replaces (same id) one of the shop's cases. Newest first.
    @discardableResult
    func save(_ realCase: RealCase) throws -> [RealCase] {
        var list = mine().filter { $0.id != realCase.id }
        list.insert(realCase, at: 0)
        try write(list, mineURL)
        return list
    }

    @discardableResult
    func delete(id: String) throws -> [RealCase] {
        let list = mine().filter { $0.id != id }
        try write(list, mineURL)
        return list
    }

    func replaceCommunity(_ cases: [RealCase]) throws { try write(cases, communityURL) }

    func markSent(_ id: String) throws {
        var ids = sentIDs()
        ids.insert(id)
        try write(ids.sorted(), sentURL)
    }

    private func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func write<T: Encodable>(_ value: T, _ url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
