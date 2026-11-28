import Foundation
import Testing
@testable import iCrashDiag

/// The plug flow through the view model — what `DeviceRoster` decides, wired to the probe's
/// stream and to the page. A hand-fed reader stands in for the probe (no process, no phone) and
/// the fake capture backend for the camera.
@MainActor
@Suite("Plugged iPhone in the view model")
struct DevicePlugTests {

    /// Each read of a UDID opens a stream the test feeds by hand.
    final class ManualReader: @unchecked Sendable {
        private let lock = NSLock()
        private var streams: [String: [AsyncStream<DeviceReport>.Continuation]] = [:]

        var reader: AppViewModel.DeviceReader {
            { [self] udid, _ in
                // The closure runs synchronously in `AsyncStream.init`: the continuation is
                // registered before the view model starts consuming.
                AsyncStream { continuation in
                    self.lock.withLock { self.streams[udid, default: []].append(continuation) }
                }
            }
        }

        func reads(of udid: String) -> Int { lock.withLock { streams[udid]?.count ?? 0 } }

        /// Sends `report` on the `index`-th read of its UDID (the last one by default).
        func send(_ report: DeviceReport, read index: Int? = nil) {
            let continuation = lock.withLock { () -> AsyncStream<DeviceReport>.Continuation? in
                guard let all = streams[report.udid], !all.isEmpty else { return nil }
                return all[index ?? all.count - 1]
            }
            continuation?.yield(report)
        }
    }

    private let udid = WitnessDevice.report.udid

    /// `autoRead` off by default: the roster tests below are about the probe, not the logs.
    /// The extractor copies the bundled samples; the history is a throwaway folder.
    private func makeViewModel(_ reader: ManualReader, autoRead: Bool = false,
                               extractor: SampleExtractor? = nil,
                               historyStore: SessionHistoryStore = .throwaway()) -> AppViewModel {
        let extractor = extractor ?? SampleExtractor(samples: AppViewModel.bundledSamplesURL)
        let vm = AppViewModel(readDevice: reader.reader, captureBackend: FakeCaptureBackend(),
                              extractLogs: extractor.extractor, autoCapture: { autoRead },
                              historyStore: historyStore)
        vm.sessionHistory = []
        return vm
    }

    /// A customer's folder: a copy of the bundled samples in a throwaway place.
    private func sampleCopy(named name: String) throws -> URL {
        let samples = try #require(AppViewModel.bundledSamplesURL)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("icd-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: samples, to: folder)
        return folder
    }

    /// Lets the view model's tasks run; true once `condition` holds (`seconds` at most).
    private func eventually(within seconds: Double = 1, _ condition: () -> Bool) async -> Bool {
        let steps = Int(seconds / 0.005)
        for _ in 0..<steps {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return condition()
    }

    @Test("a plugged iPhone is shown at once as 'checking', then as the probe reads it")
    func plugShowsPendingThenReport() async {
        let reader = ManualReader()
        let vm = makeViewModel(reader)

        vm.deviceEvent(.attached(udid))
        #expect(vm.deviceReport?.udid == udid)
        #expect(vm.deviceReport?.pairing == .checking)
        #expect(reader.reads(of: udid) == 1)

        reader.send(WitnessDevice.reading)
        #expect(await eventually { vm.deviceReport?.loaded == [.identity] })
        reader.send(WitnessDevice.report)
        #expect(await eventually { vm.deviceReport?.isComplete == true })
        #expect(vm.deviceReport?.name == "iPhone d'essai")
    }

    @Test("unplugging forgets the iPhone and leaves its page")
    func unplugForgets() async {
        let reader = ManualReader()
        let vm = makeViewModel(reader)
        vm.deviceEvent(.attached(udid))
        reader.send(WitnessDevice.report)
        #expect(await eventually { vm.deviceReport?.isComplete == true })
        vm.page = .device

        vm.deviceEvent(.detached(udid))
        #expect(vm.deviceReport == nil)
        #expect(vm.page == .analysis)
    }

    @Test("a report of the previous connection never reaches the page after a replug")
    func lateReportOfPreviousConnectionIsDropped() async {
        let reader = ManualReader()
        let vm = makeViewModel(reader)
        vm.deviceEvent(.attached(udid))
        vm.deviceEvent(.detached(udid))
        vm.deviceEvent(.attached(udid))
        #expect(reader.reads(of: udid) == 2)

        // The first read answers late: a stale ticket, refused.
        reader.send(WitnessDevice.report, read: 0)
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(vm.deviceReport?.pairing == .checking)

        // The current read answers: shown.
        reader.send(WitnessDevice.report, read: 1)
        #expect(await eventually { vm.deviceReport?.isComplete == true })
    }

    @Test("asking for a new read after Trust restarts the probe of the same iPhone")
    func reprobeStartsANewRead() async {
        let reader = ManualReader()
        let vm = makeViewModel(reader)
        vm.deviceEvent(.attached(udid))
        reader.send(WitnessDevice.untrusted)
        #expect(await eventually { vm.deviceReport?.pairing == .needsTrust })

        vm.deviceEvent(.reprobe(udid))
        #expect(reader.reads(of: udid) == 2)
        reader.send(WitnessDevice.report)
        #expect(await eventually { vm.deviceReport?.pairing == .paired })
    }

    // MARK: - Its logs, read on plug (Sam, 2026-11-23: « de base, ça doit être lu quand on se connecte »)

    @Test("plugging an iPhone opens its page, even over an open analysis")
    func plugOpensItsPage() async {
        let vm = makeViewModel(ManualReader())
        vm.page = .analysis
        vm.deviceEvent(.attached(udid))
        #expect(vm.page == .device)
        #expect(vm.showsPluggedDevice)
    }

    @Test("a trusted iPhone's logs are read once on plug, on its own page, and give its verdict")
    func trustedIPhoneIsReadOnPlug() async {
        let reader = ManualReader()
        let extractor = SampleExtractor(samples: AppViewModel.bundledSamplesURL, gated: true)
        let vm = makeViewModel(reader, autoRead: true, extractor: extractor)
        vm.deviceEvent(.attached(udid))
        reader.send(WitnessDevice.report)

        // While the logs are copied: the page stays the iPhone's and says it is reading;
        // no curtain over the window (`isReadingPluggedDevice`).
        #expect(await eventually { vm.isReadingPluggedDevice })
        #expect(vm.showsPluggedDevice)
        #expect(vm.analysisReport == nil)

        extractor.open()
        #expect(await eventually(within: 20) { vm.analysisReport != nil && vm.readingUDID == nil })
        #expect(extractor.calls == [udid])
        #expect(vm.analysisIsOfPluggedDevice)
        #expect(vm.showsPluggedDevice)
        #expect(vm.scope == .synthesis)
        #expect(vm.sourceLabel == "iPhone d'essai")

        // A later report of the same connection does not read it again.
        reader.send(WitnessDevice.report)
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(extractor.calls == [udid])
    }

    @Test("the verdict's way to the logs leaves the iPhone's page, the rail card leads back")
    func drillDownAndBack() async {
        let reader = ManualReader()
        let vm = makeViewModel(reader, autoRead: true)
        vm.deviceEvent(.attached(udid))
        reader.send(WitnessDevice.report)
        #expect(await eventually(within: 20) { vm.analysisReport != nil && vm.readingUDID == nil })

        vm.show(.allLogs)
        #expect(!vm.showsPluggedDevice)
        vm.showPluggedDevice()
        #expect(vm.showsPluggedDevice)
        #expect(vm.scope == .synthesis)
    }

    @Test("an iPhone that does not trust the Mac is read only once it does")
    func untrustedIPhoneIsReadAfterTrust() async {
        let reader = ManualReader()
        let extractor = SampleExtractor(samples: AppViewModel.bundledSamplesURL)
        let vm = makeViewModel(reader, autoRead: true, extractor: extractor)
        vm.deviceEvent(.attached(udid))
        reader.send(WitnessDevice.untrusted)
        #expect(await eventually { vm.deviceReport?.pairing == .needsTrust })
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(extractor.calls.isEmpty)

        vm.deviceEvent(.reprobe(udid))
        reader.send(WitnessDevice.report)
        #expect(await eventually(within: 20) { vm.analysisReport != nil && vm.readingUDID == nil })
        #expect(extractor.calls == [udid])
    }

    @Test("with automatic reading off, plugging reads nothing and the page offers it")
    func autoReadOff() async {
        let reader = ManualReader()
        let extractor = SampleExtractor(samples: AppViewModel.bundledSamplesURL)
        let vm = makeViewModel(reader, autoRead: false, extractor: extractor)
        vm.deviceEvent(.attached(udid))
        reader.send(WitnessDevice.report)
        #expect(await eventually { vm.deviceReport?.isComplete == true })
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(extractor.calls.isEmpty)
        #expect(vm.analysisReport == nil)
        #expect(vm.showsPluggedDevice)

        // The panel's button.
        await vm.pullFromUSB(udid: udid)
        #expect(extractor.calls == [udid])
        #expect(vm.analysisIsOfPluggedDevice)
    }

    @Test("a folder opened while the iPhone is plugged is its own page, not the iPhone's")
    func folderWhilePlugged() async {
        let reader = ManualReader()
        let vm = makeViewModel(reader)
        vm.deviceEvent(.attached(udid))
        reader.send(WitnessDevice.report)
        #expect(await eventually { vm.deviceReport?.isComplete == true })

        guard let samples = AppViewModel.bundledSamplesURL else {
            Issue.record("no bundled samples")
            return
        }
        await vm.importFolder(url: samples, sourceLabel: "Dossier", saveToHistory: false)
        #expect(!vm.analysisIsOfPluggedDevice)
        #expect(!vm.showsPluggedDevice)
        vm.showPluggedDevice()
        #expect(vm.showsPluggedDevice)
    }

    // MARK: One analysis at a time (Codex review, 2026-11-23)

    @Test("a second read asked while the plug read copies is refused: one copy, one analysis")
    func secondReadDuringPlugRead() async {
        let reader = ManualReader()
        let extractor = SampleExtractor(samples: AppViewModel.bundledSamplesURL, gated: true)
        let vm = makeViewModel(reader, autoRead: true, extractor: extractor)
        vm.deviceEvent(.attached(udid))
        reader.send(WitnessDevice.report)
        #expect(await eventually { vm.isReadingPluggedDevice })

        await vm.pullFromUSB(udid: udid)                       // the menu, during the read
        #expect(extractor.calls == [udid])
        #expect(vm.isReadingPluggedDevice)                      // the first read still owns the page

        extractor.open()
        #expect(await eventually(within: 20) { vm.analysisReport != nil && vm.readingUDID == nil })
        #expect(extractor.calls == [udid])
        #expect(vm.analysisIsOfPluggedDevice)
        #expect(!vm.isLoading)
    }

    @Test("a folder opened during a read takes the window; the read's copy never mixes in")
    func folderOpenedDuringRead() async throws {
        let reader = ManualReader()
        let extractor = SampleExtractor(samples: AppViewModel.bundledSamplesURL, gated: true)
        let vm = makeViewModel(reader, autoRead: true, extractor: extractor)
        vm.deviceEvent(.attached(udid))
        reader.send(WitnessDevice.report)
        #expect(await eventually { vm.isReadingPluggedDevice })

        let samples = try #require(AppViewModel.bundledSamplesURL)
        #expect(await vm.importFolder(url: samples, sourceLabel: "Dossier", saveToHistory: false))
        #expect(vm.readingUDID == nil)                          // the folder's analysis shows, not the read
        let folderLogs = vm.crashLogs.map(\.id)

        extractor.open()                                         // the copy ends after the folder
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(vm.sourceLabel == "Dossier")
        #expect(!vm.analysisIsOfPluggedDevice)
        #expect(vm.crashLogs.map(\.id) == folderLogs)
        #expect(!vm.isLoading && vm.readingUDID == nil)
        // The overtaken copy is dropped, not left in the temporary folder.
        let copy = try #require(extractor.directories.first)
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }

    @Test("a read that fails halfway leaves no half copy behind, and says so")
    func failedReadRemovesItsCopy() async throws {
        let extractor = SampleExtractor(samples: AppViewModel.bundledSamplesURL, failsHalfway: true)
        let vm = makeViewModel(ManualReader(), extractor: extractor)
        await vm.pullFromUSB(udid: udid)

        let copy = try #require(extractor.directories.first)
        #expect(!FileManager.default.fileExists(atPath: copy.path))
        #expect(vm.errorMessage?.contains("device disconnected") == true)
        #expect(!vm.isLoading && vm.readingUDID == nil)
        #expect(vm.crashLogs.isEmpty)                             // the half copy was never analysed
    }

    @Test("re-linking a session that another analysis overtook writes nothing into that session")
    func locateOvertakenWritesNothing() async throws {
        let store = SessionHistoryStore.throwaway()
        let vm = makeViewModel(ManualReader(), historyStore: store)
        let located = try sampleCopy(named: "relie")
        let other = try sampleCopy(named: "autre")
        defer {
            try? FileManager.default.removeItem(at: located)
            try? FileManager.default.removeItem(at: other)
        }
        let session = AnalysisSession(sourceLabel: "Client", crashes: [], sourceFolderPath: "/introuvable")
        store.save(session)
        let cache = store.sessionStorageURL(for: session.id).appendingPathComponent(AppViewModel.crashCacheName)

        let locating = Task { await vm.locateSession(session, at: located) }
        await Task.yield()                                        // its import has begun: it waits for the parser
        #expect(await vm.importFolder(url: other, sourceLabel: "Autre", saveToHistory: false))
        await locating.value

        #expect(vm.sourceLabel == "Autre")                        // the window is the other folder's
        #expect(!FileManager.default.fileExists(atPath: cache.path))
        #expect(store.load().first?.storedFolderPath == nil)

        // Control: nothing overtakes this time, the same call writes the cache and records its path.
        await vm.locateSession(session, at: located)
        #expect(FileManager.default.fileExists(atPath: cache.path))
        #expect(store.load().first?.storedFolderPath == store.sessionStorageURL(for: session.id).path)
    }

    @Test("a single log's verdict never lands over the analysis of a folder opened meanwhile")
    func singleLogOvertakenKeepsItsVerdictOff() async throws {
        let vm = makeViewModel(ManualReader())
        let samples = try #require(AppViewModel.bundledSamplesURL)
        let log = try #require(try FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "ips" })

        // Created in this order, both run on the main actor in this order: the log is parsed and
        // waits for its verdict, then the folder takes the window.
        let single = Task { await vm.open(log) }
        let folder = Task { await vm.importFolder(url: samples, sourceLabel: "Dossier", saveToHistory: false) }
        await Task.yield()
        #expect(vm.isLoading)                                     // the folder is loading

        // A verdict while the folder loads can only be the single log's: the folder's own comes
        // with the end of its loading.
        var verdictWhileLoading = false
        while vm.isLoading {
            if vm.analysisReport != nil { verdictWhileLoading = true }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        await single.value
        _ = await folder.value
        #expect(!verdictWhileLoading)
        #expect(vm.sourceLabel == "Dossier")
        #expect(vm.analysisReport != nil)
    }

    @Test("restoring a session after a KB update shows its label, logs and verdict together, never half")
    func restoreSessionPublishesTogether() async throws {
        let store = SessionHistoryStore.throwaway()
        let vm = makeViewModel(ManualReader(), historyStore: store)
        let first = try sampleCopy(named: "client-a")
        let second = try sampleCopy(named: "client-b")
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        await vm.importFolder(url: first, sourceLabel: "Client A")
        await vm.importFolder(url: second, sourceLabel: "Client B")
        let restored = try #require(vm.sessionHistory.first { $0.sourceLabel == "Client A" })
        // The knowledge base moved since A's cache was written: its logs are diagnosed again.
        let kbFile = try #require(restored.storedFolderURL).appendingPathComponent(AppViewModel.kbCacheName)
        try Data("ancienne".utf8).write(to: kbFile)

        let restoring = Task { await vm.loadSession(restored) }
        await Task.yield()
        // Recomputing: the window is still B's, whole, and busy — never A's name over B's logs.
        #expect(vm.isLoading)
        #expect(vm.sourceLabel == "Client B")

        await restoring.value
        #expect(vm.sourceLabel == "Client A")
        #expect(!vm.isLoading)
        #expect(vm.analysisReport != nil)
        #expect(!vm.crashLogs.isEmpty)
    }

    @Test("another source stops the folder watcher: new files of the first folder never reach it")
    func watcherStopsOnAnotherSource() async throws {
        let reader = ManualReader()
        let vm = makeViewModel(reader)
        let samples = try #require(AppViewModel.bundledSamplesURL)
        let first = FileManager.default.temporaryDirectory
            .appendingPathComponent("icd-veilleur-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: samples, to: first)
        defer { try? FileManager.default.removeItem(at: first) }

        await vm.open(first)
        #expect(vm.watchedFolderURL == first)

        await vm.importFolder(url: samples, sourceLabel: "Autre dossier", saveToHistory: false)
        #expect(vm.watchedFolderURL == nil)
        #expect(vm.sourceLabel == "Autre dossier")
    }
}
