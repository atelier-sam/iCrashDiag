import Foundation

enum KBUpdateResult: Sendable {
    case updated(toVersion: String)
    case alreadyUpToDate
    case failed(String)
}

actor KnowledgeBaseManager {
    private let remoteBaseURL: URL
    private let localDir: URL
    private let files = ["version.json", "panic-patterns.json", "iphone-models.json", "components.json", "part-reference.json"]

    init(repoOwner: String = "ateliersam86", repoName: String = "iCrashDiag") {
        let rawURL = "https://raw.githubusercontent.com/\(repoOwner)/\(repoName)/main/knowledge/"
        self.remoteBaseURL = URL(string: rawURL) ?? URL(string: "https://raw.githubusercontent.com/ateliersam86/iCrashDiag/main/knowledge/")!
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.localDir = appSupport.appendingPathComponent("iCrashDiag/knowledge")
    }

    /// Convenience: checks and downloads if newer version found. Returns the update result.
    @discardableResult
    func checkAndUpdate() async -> KBUpdateResult {
        // Compare against the KB actually in use (bundled or downloaded, whichever is newer),
        // not the bundled one alone — otherwise an already-downloaded update is fetched again
        // at every launch.
        await checkForUpdates(currentVersion: KnowledgeBase.effectiveVersion)
    }

    @discardableResult
    func checkForUpdates(currentVersion: String) async -> KBUpdateResult {
        do {
            let versionURL = remoteBaseURL.appendingPathComponent("version.json")
            let (data, _) = try await URLSession.shared.data(from: versionURL)
            let remote = try JSONDecoder().decode(VersionFile.self, from: data)

            if remote.version.compare(currentVersion, options: .numeric) == .orderedDescending {
                try await downloadAll()
                return .updated(toVersion: remote.version)
            }
            return .alreadyUpToDate
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func downloadAll() async throws {
        try FileManager.default.createDirectory(at: localDir, withIntermediateDirectories: true)

        // WHY fetch everything before writing anything, and check the status: URLSession does not
        // throw on a 404 — "404: Not Found" used to be written over a JSON file, and a set half
        // old, half new mixed two versions of the base. Now the set is written only when every
        // file came back 200; otherwise the previous set stays untouched.
        var fetched: [(String, Data)] = []
        for file in files {
            let url = remoteBaseURL.appendingPathComponent(file)
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            fetched.append((file, data))
        }
        for (file, data) in fetched {
            try data.write(to: localDir.appendingPathComponent(file), options: .atomic)
        }
    }
}
