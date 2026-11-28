import Foundation
import Testing
@testable import iCrashDiag

/// Task #15 (Sam, 2026-11-24): the history re-analysed Sam's iPhone 16 from a copy holding only
/// the top of its extraction — the 81 SMC panics were all in `Retired/` — and said « software,
/// memory pressure ». These tests rebuild that layout with the bundled samples: the kernel panic
/// sits in `Retired/`, the three other logs at the top.
@MainActor
@Suite("History copy of an extraction")
struct HistoryCopyTests {

    @MainActor
    private struct Sandbox {
        let root: URL
        let extraction: URL          // the technician's folder: 3 logs on top, the panic in Retired/
        let topOnly: URL             // the same 3 logs, no Retired/ — what an old copy held
        let store: SessionHistoryStore

        init() throws {
            let fm = FileManager.default
            let samples = try #require(AppViewModel.bundledSamplesURL)
            root = fm.temporaryDirectory.appendingPathComponent("icd-copie-\(UUID().uuidString)", isDirectory: true)
            extraction = root.appendingPathComponent("Desktop/iPhone17,3-essai", isDirectory: true)
            topOnly = root.appendingPathComponent("Desktop/haut-seulement", isDirectory: true)
            let retired = extraction.appendingPathComponent("Retired", isDirectory: true)
            try fm.createDirectory(at: retired, withIntermediateDirectories: true)
            try fm.createDirectory(at: topOnly, withIntermediateDirectories: true)
            for file in try fm.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)
            where file.pathExtension == "ips" {
                if file.lastPathComponent == Self.panic {
                    try fm.copyItem(at: file, to: retired.appendingPathComponent(file.lastPathComponent))
                } else {
                    try fm.copyItem(at: file, to: extraction.appendingPathComponent(file.lastPathComponent))
                    try fm.copyItem(at: file, to: topOnly.appendingPathComponent(file.lastPathComponent))
                }
            }
            store = SessionHistoryStore(directory: root.appendingPathComponent("AppSupport/iCrashDiag"))
        }

        static let panic = "sample-kernel-panic.ips"

        func viewModel() -> AppViewModel {
            AppViewModel(captureBackend: FakeCaptureBackend(), historyStore: store)
        }
    }

    @Test("a saved analysis copies the logs of Retired/ too, and marks its copy complete")
    func saveCopiesSubfolders() async throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let vm = box.viewModel()

        await vm.importFolder(url: box.extraction, sourceLabel: "iPhone 16")

        #expect(vm.crashLogs.contains { $0.fileName == Sandbox.panic })
        let session = try #require(vm.sessionHistory.first { $0.sourceLabel == "iPhone 16" })
        let copy = try #require(session.storedFolderURL)
        #expect(FileManager.default.fileExists(atPath: copy.appendingPathComponent("Retired/\(Sandbox.panic)").path))
        #expect(SessionHistoryStore.isCompleteCopy(copy))
    }

    @Test("a session whose old copy lost Retired/ is analysed again from the original folder, panic included")
    func oldTopOnlyCopyIsRebuiltFromTheSource() async throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let vm = box.viewModel()
        // Sam's state on 2026-11-24: a copy with the top logs only AND a cache computed from them.
        await vm.importFolder(url: box.topOnly, sourceLabel: "copie ancienne")
        let old = try #require(vm.sessionHistory.first { $0.sourceLabel == "copie ancienne" })
        let oldCopy = try #require(old.storedFolderURL)
        try FileManager.default.removeItem(at: oldCopy.appendingPathComponent(SessionHistoryStore.completeCopyMarker))
        let session = AnalysisSession(sourceLabel: "iPhone 16", crashes: [],
                                      storedFolderPath: oldCopy.path, sourceFolderPath: box.extraction.path)
        box.store.save(session)
        vm.sessionHistory = box.store.load()

        await vm.loadSession(session)

        #expect(vm.sourceLabel == "iPhone 16")
        #expect(vm.crashLogs.contains { $0.fileName == Sandbox.panic })   // the cache of 3 would hide it
        let rebuilt = try #require(box.store.load().first { $0.id == session.id }?.storedFolderURL)
        #expect(rebuilt.path != oldCopy.path)
        #expect(SessionHistoryStore.isCompleteCopy(rebuilt))
        #expect(FileManager.default.fileExists(atPath: rebuilt.appendingPathComponent("Retired/\(Sandbox.panic)").path))
    }

    @Test("control: a complete copy is restored from its cache, the original folder is not needed")
    func completeCopyStillOpensWithoutTheSource() async throws {
        let box = try Sandbox()
        defer { try? FileManager.default.removeItem(at: box.root) }
        let vm = box.viewModel()
        await vm.importFolder(url: box.extraction, sourceLabel: "iPhone 16")
        let session = try #require(vm.sessionHistory.first { $0.sourceLabel == "iPhone 16" })
        try FileManager.default.removeItem(at: box.extraction)              // the Desktop folder is gone

        await vm.importFolder(url: box.topOnly, sourceLabel: "autre", saveToHistory: false)
        await vm.loadSession(session)

        #expect(vm.sourceLabel == "iPhone 16")
        #expect(vm.crashLogs.contains { $0.fileName == Sandbox.panic })
    }
}
