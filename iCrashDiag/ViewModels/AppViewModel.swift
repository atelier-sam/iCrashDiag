import SwiftUI

enum ExportFormat {
    case markdown, json, both
}

enum LoadingStage: Equatable {
    case idle
    case scanning
    case parsing(index: Int, total: Int, file: String)
    case analyzing(done: Int, total: Int)
    case done(count: Int)
}

@Observable
@MainActor
final class AppViewModel {
    var crashLogs: [CrashLog] = [] {
        didSet { _overview = nil }
    }
    var analysisReport: AnalysisReport? {
        didSet { _overview = nil }
    }
    @ObservationIgnored private var _overview: AnalysisOverview?

    /// What the window shows (see `AnalysisScope`). Change it through `show(_:)`.
    private(set) var scope: AnalysisScope = .synthesis
    var selectedCrashID: UUID?
    var searchText = ""
    /// List order: the only sort left. WHY: severity / category / confidence sorts duplicated
    /// what the scopes now show, and broke the day grouping.
    var newestFirst = true
    /// Name of what is analysed (folder name, session label or "iPhone (USB)"), shown in the sidebar.
    private(set) var sourceLabel: String?
    /// Folder the logs were read from, to show a log in the Finder.
    private(set) var sourceFolderURL: URL?
    var isLoading = false
    var loadingStage: LoadingStage = .idle
    var usbAvailable = false

    /// The plugged iPhones and what the probe has read of each (a pure reducer, see
    /// `DeviceRoster`: a late report from an unplugged iPhone is refused there).
    private(set) var devices = DeviceRoster()
    /// The selected iPhone as the device page and the rail show it: its last report, or a
    /// "checking" one until the probe's first answer.
    var deviceReport: DeviceReport? {
        devices.selectedReport ?? devices.selectedUDID.map { DeviceReport.pending(udid: $0) }
    }
    /// The live screen, copied from `screenMirror` (deliberately not observable itself).
    private(set) var mirrorState: MirrorState = .idle
    @ObservationIgnored let screenMirror: ScreenMirror
    /// Reads one iPhone, reports more and more complete (`DeviceProbe.probe`). Injected by the
    /// tests and the capture bench: no process, no phone, no camera.
    typealias DeviceReader = @Sendable (_ udid: String, _ knowledgeBase: KnowledgeBase) -> AsyncStream<DeviceReport>
    @ObservationIgnored private let readDevice: DeviceReader
    @ObservationIgnored private let deviceProbe = DeviceProbe()
    @ObservationIgnored private var probeTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var mirroredUDID: String?
    /// Connections already announced / already pulled automatically: once per plug, not once
    /// per report (the probe sends several, more and more complete).
    @ObservationIgnored private var announced: Set<DeviceRoster.Ticket> = []
    @ObservationIgnored private var autoPulled: Set<DeviceRoster.Ticket> = []
    /// Copies the crash logs of one iPhone into a folder (`idevicecrashreport` in the app).
    /// Injected by the tests and the capture bench: they copy the bundled samples instead.
    typealias LogExtractor = @Sendable (_ udid: String, _ directory: URL) -> (success: Bool, output: String)
    @ObservationIgnored private let extractLogs: LogExtractor
    /// True when `extractLogs` is the real tool, which may be missing from a broken copy.
    @ObservationIgnored private let extractsWithUSBTools: Bool
    /// Whether a trusted iPhone's logs are read as soon as it is plugged (Settings).
    @ObservationIgnored private let autoCaptureEnabled: @MainActor () -> Bool

    /// The two pages of the window when an iPhone is plugged: its own page, or the logs browser.
    ///
    /// WHY `.device` apart from `scope`: the plugged iPhone's page exists before any analysis,
    /// and `AnalysisScope` only means something with one. Once its logs are read, its page and
    /// the synthesis are ONE page (`PhonePage`, `showsPluggedDevice`) — Sam, 2026-11-23:
    /// « les appareils et les diagnostics… pour moi, c'est globalement la même chose… sur la
    /// même interface de base. Ensuite, il suffit juste de cliquer sur la partie diagnostic ».
    enum Page: Equatable, Sendable { case device, analysis }
    var page: Page = .analysis
    /// Raised by the rail's "+" menu and by ⌘O; `ContentView` owns the folder picker.
    var showsFolderPicker = false
    /// The iPhone the current analysis was pulled from, so its page can show the logs' verdict.
    /// Set as soon as its import starts. Nil for a folder, a session or a sample.
    private(set) var analysedDeviceUDID: String?
    /// The iPhone whose logs are being read (extraction, then analysis): its page shows the
    /// reading in place of the full-window loading curtain.
    private(set) var readingUDID: String?
    /// Which `pullFromUSB` owns `readingUDID`: a read that was overtaken must not clear the
    /// marker of the read that came after it.
    private var readingToken: UUID?
    /// One number per analysis started (folder, iPhone, history). Every analysis checks it after
    /// each suspension and stops, without touching the window, once a newer one has started.
    /// WHY: two analyses used to fill `crashLogs` together (a read on plug and a click on "Pull
    /// from iPhone", or a folder opened from the Finder during a read): logs of two sources in one
    /// verdict, saved under the wrong name, and the first to finish cleared the loading state.
    private var analysisGeneration = 0
    /// Counts the batches of new files the watcher handed over (`importNewFiles`).
    private var newFilesBatch = 0
    var errorMessage: String?
    var sessionHistory: [AnalysisSession] = []
    /// The history entry whose logs are on screen, nil for an analysis outside the history
    /// (samples, a plugged iPhone read without saving). WHY: the rail lists the phones and
    /// unfolds the open one under its card; another phone is one click away (Sam, 2026-12-01:
    /// « on ne peut pas facilement revenir à un autre téléphone »).
    private(set) var currentSessionID: UUID?
    var watchedFolderURL: URL?
    var newFilesDetectedCount = 0
    var showLicenseGate = false

    let licenseService = LicenseService.shared

    /// The cases this shop recorded (`CaseStore.mine`), newest first.
    private(set) var myCases: [RealCase] = []
    /// The shops' cases last downloaded from the community service (cached for offline use).
    private(set) var communityCases: [RealCase] = []
    let caseStore: CaseStore

    /// Injected by the tests and the capture bench: an import there must never write into the
    /// technician's own history.
    private let historyStore: SessionHistoryStore
    private let folderWatcher = FolderWatcher()
    nonisolated(unsafe) private var licenseObservers: [any NSObjectProtocol] = []

    // Derived loading values for the view
    var loadingProgress: Double {
        switch loadingStage {
        case .idle, .scanning, .done: return 0
        case .parsing(let i, let t, _): return t > 0 ? Double(i) / Double(t) * 0.9 : 0
        case .analyzing(let d, let t): return t > 0 ? 0.9 + Double(d) / Double(t) * 0.1 : 0.9
        }
    }
    var loadingParsed: Int {
        switch loadingStage {
        case .parsing(let i, _, _): return i
        case .analyzing(let d, _), .done(let d): return d
        default: return 0
        }
    }
    var loadingTotal: Int {
        switch loadingStage {
        case .parsing(_, let t, _), .analyzing(_, let t): return t
        default: return 0
        }
    }
    var loadingCurrentFile: String {
        if case .parsing(_, _, let f) = loadingStage { return f }
        return ""
    }
    var loadingMessage: String {
        switch loadingStage {
        case .idle: return ""
        case .scanning: return "Scanning for .ips files…"
        case .parsing(let i, let t, _): return "\(i) / \(t)"
        case .analyzing: return "Building report…"
        case .done(let c): return "Loaded \(c) crash logs"
        }
    }

    var knowledgeBase: KnowledgeBase
    var parserEngine: CrashParserEngine
    var diagnosisEngine: DiagnosisEngine
    let usbService = USBDeviceService()
    let exportService = ExportService()

    /// Every parameter stays at its default in the app: the real probe, the real AVFoundation
    /// capture, `idevicecrashreport`, the Settings switch, the technician's history.
    init(readDevice: DeviceReader? = nil, captureBackend: (any CaptureBackend)? = nil,
         extractLogs: LogExtractor? = nil, autoCapture: (@MainActor () -> Bool)? = nil,
         historyStore: SessionHistoryStore = .shared, caseStore: CaseStore = .standard) {
        self.caseStore = caseStore
        self.myCases = caseStore.mine()
        self.communityCases = caseStore.community()
        let probe = DeviceProbe()
        self.readDevice = readDevice ?? { udid, kb in probe.probe(udid: udid, knowledgeBase: kb) }
        self.screenMirror = ScreenMirror(backend: captureBackend ?? AVFoundationCaptureBackend())
        // A fresh service: `self.usbService` cannot be read before every property is set, and
        // the service holds no state.
        self.extractLogs = extractLogs ?? { udid, directory in
            USBDeviceService().extractCrashLogs(udid: udid, to: directory)
        }
        self.extractsWithUSBTools = extractLogs == nil
        self.autoCaptureEnabled = autoCapture ?? { AppSettings.shared.autoCaptureLogs }
        self.historyStore = historyStore
        let kb = KnowledgeBase()
        self.knowledgeBase = kb
        self.parserEngine = CrashParserEngine(knowledgeBase: kb)
        self.diagnosisEngine = DiagnosisEngine(knowledgeBase: kb)
        self.sessionHistory = historyStore.load()
        // Observer pour l'activation licence
        let activatedToken = NotificationCenter.default.addObserver(
            forName: .licenseActivated,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.unlockAllCrashes()
            }
        }
        let deactivatedToken = NotificationCenter.default.addObserver(
            forName: .licenseDeactivated,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.relockCrashes()
            }
        }
        licenseObservers = [activatedToken, deactivatedToken]
        screenMirror.onStateChange = { [weak self] state in self?.mirrorState = state }
    }

    deinit {
        licenseObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// Every number of the analysis screen, computed once per report (see `AnalysisOverview`).
    var overview: AnalysisOverview? {
        guard let report = analysisReport else { return nil }
        if let cached = _overview { return cached }
        let made = AnalysisOverview.make(logs: crashLogs, report: report)
        _overview = made
        return made
    }

    /// The logs of the current scope, searched and in the chosen order.
    var scopedLogs: [CrashLog] {
        scope.logs(in: crashLogs, search: searchText, newestFirst: newestFirst)
    }

    var selectedCrash: CrashLog? {
        crashLogs.first { $0.id == selectedCrashID }
    }

    // MARK: - The plugged iPhone and its logs

    /// True when the loaded analysis is the plugged iPhone's own logs: its page and the
    /// synthesis are then one page, and the rail has one entry for both.
    var analysisIsOfPluggedDevice: Bool {
        analysedDeviceUDID != nil && analysedDeviceUDID == devices.selectedUDID
    }

    /// True when the window shows the plugged iPhone's page (`PhonePage` with its screen).
    var showsPluggedDevice: Bool {
        guard deviceReport != nil else { return false }
        if page == .device || analysisReport == nil { return true }
        return analysisIsOfPluggedDevice && scope == .synthesis
    }

    /// The rail's iPhone card: its page, with its logs' verdict when they are the ones loaded.
    func showPluggedDevice() {
        if analysisIsOfPluggedDevice { show(.synthesis) } else { page = .device }
    }

    /// True while the logs of `udid` are copied and analysed.
    func isReadingLogs(of udid: String) -> Bool { readingUDID == udid }

    /// The plugged iPhone's logs are being read: its page says so, no curtain over the window.
    var isReadingPluggedDevice: Bool {
        readingUDID != nil && readingUDID == devices.selectedUDID
    }

    /// Shows a scope. A list opens on its first readable log, so the detail pane is never empty
    /// when there is something to read.
    func show(_ newScope: AnalysisScope) {
        page = .analysis
        scope = newScope
        searchText = ""
        selectedCrashID = scopedLogs.first { !isLocked($0) }?.id
    }

    /// The file of `crash` on disk, searched in the analysed folder and its subfolders
    /// (the parser reads them recursively). Nil for a sample or a removed folder.
    func fileURL(of crash: CrashLog) -> URL? {
        guard let folder = sourceFolderURL else { return nil }
        let direct = folder.appendingPathComponent(crash.fileName)
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            if url.lastPathComponent == crash.fileName { return url }
        }
        return nil
    }

    /// Opens a log from the list; a locked one opens the Pro offer instead.
    func select(_ crash: CrashLog) {
        if isLocked(crash) {
            showLicenseGate = true
        } else {
            selectedCrashID = crash.id
        }
    }

    /// Back to the synthesis, nothing selected: used when a new folder or session is loaded.
    /// Starts an analysis: one still running stops at its next check (`analysisGeneration`).
    private func beginAnalysis() -> Int {
        analysisGeneration &+= 1
        // A new source takes the window: no history entry is the open one until it says so.
        currentSessionID = nil
        return analysisGeneration
    }

    /// Another source took the window: the iPhone page stops showing its reading.
    private func endReading() {
        readingUDID = nil
        readingToken = nil
    }

    private func resetScope() {
        page = .analysis
        analysedDeviceUDID = nil
        scope = .synthesis
        searchText = ""
        selectedCrashID = nil
    }

    // MARK: - Import (Batched Progressive Streaming)

    static let freeFileCap = 10
    // IDs of crash logs locked behind Pro (beyond the 10-file cap)
    private(set) var lockedCrashIDs: Set<UUID> = []

    /// Session cache file names. The suffix is the analysis schema: bump it whenever parsing,
    /// classification or the report changes, so a session saved by an older build is re-analysed
    /// from its copied .ips files instead of showing a stale verdict.
    /// v2 (1.4.0 dev): telemetry split out, panic reason matching, four-level verdict.
    /// v3 (1.4.0): simulated reports are not faults; patterns counted over faults only.
    /// v4 (1.4.0): dates from file names, digit-edged keywords, readable component names; the
    /// knowledge-base version is stored beside the cache (`kbCacheName`).
    static let crashCacheName = "crashlogs.v4.json"
    static let reportCacheName = "report.v4.json"
    /// Version of the knowledge base the cached diagnoses come from. WHY: the KB is updated over
    /// the air without an app release; a session cached before an update kept its old verdict.
    static let kbCacheName = "knowledge-version.v4.txt"

    /// Free tier: the 10 most recent logs that are not telemetry stay open, the rest is locked.
    /// WHY not the first 10 files of any kind: with analytics mixed in, a free user could get
    /// ten Siri feedback files and none of the panics.
    func freeCapLockedIDs(for logs: [CrashLog]) -> Set<UUID> {
        guard !licenseService.isPro else { return [] }
        let lockable = logs.filter { !$0.category.isTelemetry }
        return Set(lockable.dropFirst(Self.freeFileCap).map(\.id))
    }

    func isLocked(_ crash: CrashLog) -> Bool {
        !licenseService.isPro && lockedCrashIDs.contains(crash.id)
    }

    var lockedCount: Int { lockedCrashIDs.count }

    /// Shows an analysis computed elsewhere, with the same locks and scope as an import.
    /// WHY: the capture bench (`ScreenSnapshots`) renders the real screens from a folder without
    /// writing a session to the user's history or copying files into Application Support.
    func present(logs: [CrashLog], report: AnalysisReport, sourceLabel: String, folderURL: URL?) {
        _ = beginAnalysis()
        stopWatching()
        endReading()
        isLoading = false
        loadingStage = .idle
        resetScope()
        crashLogs = logs.sorted { $0.timestamp > $1.timestamp }
        analysisReport = report
        lockedCrashIDs = freeCapLockedIDs(for: crashLogs)
        self.sourceLabel = sourceLabel
        sourceFolderURL = folderURL
    }

    /// `device`: the iPhone the folder was pulled from, written into the session. WHY a
    /// parameter: the session used to take the iPhone plugged in at that moment, so a customer's
    /// folder opened while another phone charged was saved under that phone's name.
    /// `deviceUDID`: the plugged iPhone these logs were just copied from (`pullFromUSB`); its
    /// page shows their verdict.
    /// Returns false when a newer analysis overtook this one: the window is not its own any more.
    @discardableResult
    func importFolder(url: URL, sourceLabel: String? = nil, saveToHistory: Bool = true,
                      device: DeviceReport? = nil, deviceUDID: String? = nil) async -> Bool {
        let generation = beginAnalysis()
        // Another source replaces the analysis: the watched folder must stop feeding it.
        if let watched = watchedFolderURL, watched.standardizedFileURL != url.standardizedFileURL {
            stopWatching()
        }
        // A folder opened during a read takes the window: its loading shows, not the read's.
        if deviceUDID == nil { endReading() }
        isLoading = true
        loadingStage = .scanning
        crashLogs = []
        lockedCrashIDs = []
        analysisReport = nil
        resetScope()
        analysedDeviceUDID = deviceUDID
        self.sourceLabel = sourceLabel ?? url.lastPathComponent
        sourceFolderURL = url

        let engine = parserEngine
        let diag = diagnosisEngine
        var buffer: [CrashLog] = []
        let batchSize = 20
        var parsedCount = 0

        for await event in engine.parseDirectoryStream(url: url) {
            // Overtaken by a newer analysis: leaving the loop ends the stream and its parsing.
            guard generation == analysisGeneration else { return false }
            switch event {
            case .empty:
                break

            case .total(let n):
                loadingStage = .parsing(index: 0, total: n, file: "")

            case .progress(let index, let total, _, let fileName, let crash):
                if index % 5 == 0 || index == total {
                    loadingStage = .parsing(index: index, total: total, file: fileName)
                } else if case .parsing(_, _, _) = loadingStage {
                    loadingStage = .parsing(index: index, total: total, file: loadingCurrentFile)
                }

                if var c = crash {
                    c.diagnosis = diag.diagnose(crash: c)
                    buffer.append(c)
                    parsedCount += 1
                }

                // Flush batch to UI
                let shouldFlush = buffer.count >= batchSize || index == total
                if shouldFlush && !buffer.isEmpty {
                    let batch = buffer
                    buffer = []
                    withAnimation(.easeOut(duration: 0.25)) {
                        crashLogs.append(contentsOf: batch)
                    }
                }
            }
        }

        guard generation == analysisGeneration else { return false }
        // Flush any remaining
        if !buffer.isEmpty {
            withAnimation(.easeOut(duration: 0.25)) {
                crashLogs.append(contentsOf: buffer)
            }
        }

        // Analyzing stage — run off main thread then apply
        let total = crashLogs.count
        loadingStage = .analyzing(done: 0, total: total)

        // Lock logs beyond free cap — but report is always computed from ALL logs
        // so the verdict ("hardware issue detected") reflects the true picture.
        // Details of locked logs are hidden behind the paywall in the UI.
        lockedCrashIDs = freeCapLockedIDs(for: crashLogs)

        let snapshot = crashLogs
        let report = await Task.detached(priority: .userInitiated) {
            diag.analyzeAll(crashes: snapshot)
        }.value
        guard generation == analysisGeneration else { return false }

        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            crashLogs.sort { $0.timestamp > $1.timestamp }
            analysisReport = report
        }

        // Re-apply lock order after sort (sort changes dropFirst order)
        lockedCrashIDs = freeCapLockedIDs(for: crashLogs)

        loadingStage = .done(count: crashLogs.count)
        isLoading = false

        // Notify analysis complete
        NotificationService.analysisComplete(
            count: crashLogs.count,
            verdict: report.overallVerdict.summary
        )

        // Persist session to history + copy .ips files for later restore
        if !crashLogs.isEmpty && saveToHistory {
            let label = sourceLabel ?? url.lastPathComponent
            let sessionId = UUID()
            let storageURL = historyStore.sessionStorageURL(for: sessionId)

            // Every log the parser read, subfolders included (`Retired/` holds most panics of an
            // extraction): the copy is what a later re-analysis reads.
            SessionHistoryStore.copyLogs(from: url, into: storageURL)

            // Cache parsed results so restore skips re-parsing
            writeCache(to: storageURL)

            let session = AnalysisSession(
                date: .now,
                sourceLabel: label,
                deviceName: device?.name,
                deviceModel: device?.modelName,
                iosVersion: device?.osVersion,
                crashes: crashLogs,
                storedFolderPath: storageURL.path,
                sourceFolderPath: url.path
            )
            historyStore.save(session)
            sessionHistory = historyStore.load()
            currentSessionID = session.id
        }
        return true
    }

    /// Restore a previous session — loads from cache if available, re-parses only if needed
    func loadSession(_ session: AnalysisSession) async {
        guard let folderURL = session.storedFolderURL else {
            errorMessage = "Session folder not found. Use \"Locate folder…\" to point to it."
            return
        }
        // Verify the folder actually exists before touching it (avoids macOS privacy prompt crash)
        guard FileManager.default.fileExists(atPath: folderURL.path) else {
            errorMessage = "Folder \"\(folderURL.lastPathComponent)\" is no longer available. Use \"Locate folder…\" to find it."
            return
        }

        // A copy made before 1.4.0 holds only the top of the analysed folder, and its cache was
        // computed from it: neither is the whole iPhone. While the original folder is still
        // there, analyse IT again and store a complete copy (task #15, 2026-11-28).
        if let stored = session.storedFolderPath,
           folderURL.standardizedFileURL.path == URL(fileURLWithPath: stored).standardizedFileURL.path,
           !SessionHistoryStore.isCompleteCopy(folderURL),
           let sourcePath = session.sourceFolderPath,
           FileManager.default.fileExists(atPath: sourcePath) {
            await reanalyse(session, from: URL(fileURLWithPath: sourcePath), isOriginal: true)
            return
        }

        let crashCache  = folderURL.appendingPathComponent(Self.crashCacheName)
        let reportCache = folderURL.appendingPathComponent(Self.reportCacheName)
        let kbCache     = folderURL.appendingPathComponent(Self.kbCacheName)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970

        if let cd = try? Data(contentsOf: crashCache),
           let cachedLogs = try? decoder.decode([CrashLog].self, from: cd) {
            // Takes the window at once: an import or a read still running stops, and its loading
            // state is cleared here (it would never clear it itself once overtaken).
            let generation = beginAnalysis()
            stopWatching()
            endReading()
            // Held until this session is on screen: the rail's buttons that read or open
            // something stay disabled meanwhile (they were free during the recomputing below).
            isLoading = true
            loadingStage = .analyzing(done: 0, total: cachedLogs.count)
            let cachedKB = (try? String(contentsOf: kbCache, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let kbChanged = cachedKB != knowledgeBase.version

            // A KB updated since the cache was written: diagnose again (no re-parse needed).
            let engine = diagnosisEngine
            let logs = kbChanged
                ? await Task.detached(priority: .userInitiated) { engine.rediagnosed(cachedLogs) }.value
                : cachedLogs
            guard generation == analysisGeneration else { return }

            // Report always covers ALL logs — shows the true verdict.
            // Pro with an up-to-date cache: cached report (fast path). Otherwise recomputed from
            // all logs, so a stale cache (old KB, or one computed from the first 10 files) never shows.
            var report: AnalysisReport?
            if licenseService.isPro, !kbChanged,
               let rd = try? Data(contentsOf: reportCache) {
                report = try? decoder.decode(AnalysisReport.self, from: rd)
            }
            if report == nil {
                report = await Task.detached(priority: .userInitiated) { engine.analyzeAll(crashes: logs) }.value
                guard generation == analysisGeneration else { return }
            }

            // Label, folder, logs and verdict arrive TOGETHER, once nothing can overtake them:
            // the label used to change before the logs, so for the length of the recomputing the
            // window showed the previous iPhone's analysis under this session's name.
            resetScope()
            sourceLabel = session.sourceLabel
            sourceFolderURL = folderURL
            crashLogs = logs
            relockCrashes()               // freemium cap, before anything is surfaced
            analysisReport = report
            loadingStage = .idle
            isLoading = false
            if kbChanged { writeCache(to: folderURL) }

            sessionHistory = historyStore.load()
            currentSessionID = session.id
            return
        }

        // Fallback: re-parse (old sessions without cache, or corrupted cache). `folderURL` is the
        // original folder only when the copy is gone (`restorableURL`).
        let isOriginal = session.storedFolderPath.map {
            folderURL.standardizedFileURL.path != URL(fileURLWithPath: $0).standardizedFileURL.path
        } ?? true
        await reanalyse(session, from: folderURL, isOriginal: isOriginal)
    }

    /// Re-parses `source` for `session`, then stores the cache — and, when `source` is the
    /// technician's ORIGINAL folder, a complete copy of its logs — under the session's id.
    /// WHY the copy: this path used to write the cache alone, so a session rebuilt here had no
    /// logs of its own left to re-read at the next schema or KB change. WHY never from a copy:
    /// re-copying an old, top-only copy would mark it complete.
    private func reanalyse(_ session: AnalysisSession, from source: URL, isOriginal: Bool) async {
        // Overtaken, the window holds another analysis: writing its logs into this session's
        // cache would lie.
        guard await importFolder(url: source, sourceLabel: session.sourceLabel, saveToHistory: false) else { return }

        let storageURL = historyStore.sessionStorageURL(for: session.id)
        if isOriginal, storageURL.standardizedFileURL.path != source.standardizedFileURL.path {
            SessionHistoryStore.copyLogs(from: source, into: storageURL)
        }
        writeCache(to: storageURL)
        historyStore.updateStoredPath(id: session.id, path: storageURL.path)
        sessionHistory = historyStore.load()
        currentSessionID = session.id
    }

    /// Writes the session cache: parsed logs, report, and the KB version they were diagnosed with.
    private func writeCache(to storageURL: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        if let data = try? encoder.encode(crashLogs) {
            try? data.write(to: storageURL.appendingPathComponent(Self.crashCacheName), options: .atomic)
        }
        if let report = analysisReport, let data = try? encoder.encode(report) {
            try? data.write(to: storageURL.appendingPathComponent(Self.reportCacheName), options: .atomic)
        }
        try? Data(knowledgeBase.version.utf8)
            .write(to: storageURL.appendingPathComponent(Self.kbCacheName), options: .atomic)
    }

    /// Re-link a grayed-out session to a folder the user located manually
    func locateSession(_ session: AnalysisSession, at url: URL) async {
        historyStore.updateSourcePath(id: session.id, path: url.path)
        sessionHistory = historyStore.load()
        // Overtaken, the window holds another analysis: its logs must not be written into the
        // cache of the session being re-linked (Codex re-review, 2026-11-24).
        // Cache results and a complete copy, so next open is instant and re-readable.
        await reanalyse(session, from: url, isOriginal: true)
    }

    func dismissLicenseGate() {
        showLicenseGate = false
    }

    private func unlockAllCrashes() {
        guard licenseService.isPro else { return }
        lockedCrashIDs = []
        showLicenseGate = false
    }

    private func relockCrashes() {
        let locked = freeCapLockedIDs(for: crashLogs)
        guard !locked.isEmpty else { return }
        lockedCrashIDs = locked
        showLicenseGate = true
    }

    func deleteSession(id: UUID) {
        historyStore.delete(id: id)
        sessionHistory = historyStore.load()
    }

    // MARK: - Folder watching

    func startWatching(folder: URL) {
        watchedFolderURL = folder
        folderWatcher.start(watching: folder) { [weak self] newURLs in
            guard let self else { return }
            Task { @MainActor in
                await self.importNewFiles(urls: newURLs, from: folder)
            }
        }
    }

    func stopWatching() {
        folderWatcher.stop()
        watchedFolderURL = nil
    }

    /// New files of the watched `folder`, added to ITS analysis only.
    /// WHY the checks: the watcher used to feed whatever analysis was on screen, so a file landing
    /// in customer A's folder changed the verdict of iPhone B read meanwhile.
    private func importNewFiles(urls: [URL], from folder: URL) async {
        let isItsAnalysis = {
            self.watchedFolderURL == folder && self.sourceFolderURL == folder && !self.isLoading
        }
        guard isItsAnalysis() else { return }
        let generation = analysisGeneration
        // Two batches of one folder share the generation: only the LAST one publishes its report,
        // the earlier one (computed from fewer logs) finishing second would overwrite it.
        newFilesBatch &+= 1
        let batch = newFilesBatch
        newFilesDetectedCount += urls.count
        for url in urls {
            guard let crash = try? parserEngine.parseFile(url: url) else { continue }
            var diagnosed = crash
            diagnosed.diagnosis = diagnosisEngine.diagnose(crash: crash)
            withAnimation(.easeOut(duration: 0.2)) {
                crashLogs.append(diagnosed)
            }
        }
        if !crashLogs.isEmpty {
            let snap = crashLogs
            let diag = diagnosisEngine
            let report = await Task.detached(priority: .userInitiated) {
                diag.analyzeAll(crashes: snap)
            }.value
            guard generation == analysisGeneration, batch == newFilesBatch, isItsAnalysis() else { return }
            withAnimation { analysisReport = report }
        }
    }

    /// One entry point for every item handed to the app: Finder "Open With", `open -a`, a drop
    /// on the window or on the Dock icon. A folder is analysed and watched; a .ips is added.
    func open(_ url: URL) async {
        let isFolder = url.hasDirectoryPath
            || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        if isFolder {
            if await importFolder(url: url) { startWatching(folder: url) }
        } else if url.pathExtension.lowercased() == "ips" {
            await importSingleIPS(url: url)
        }
    }

    /// Import a single .ips file (e.g. double-clicked from Finder or drag-dropped)
    func importSingleIPS(url: URL) async {
        guard let crash = try? parserEngine.parseFile(url: url) else { return }
        var diagnosed = crash
        diagnosed.diagnosis = diagnosisEngine.diagnose(crash: crash)
        if crashLogs.isEmpty {
            sourceLabel = url.lastPathComponent
            sourceFolderURL = url.deletingLastPathComponent()
        }
        withAnimation(.easeOut(duration: 0.2)) {
            crashLogs.append(diagnosed)
            crashLogs.sort { $0.timestamp > $1.timestamp }
        }
        // Enforce freemium cap — prevents bypass via repeated single-file imports
        relockCrashes()
        if !crashLogs.isEmpty {
            // Report always covers all logs — shows true verdict to motivate upgrade
            let generation = analysisGeneration
            let snap = crashLogs
            let diag = diagnosisEngine
            let report = await Task.detached(priority: .userInitiated) {
                diag.analyzeAll(crashes: snap)
            }.value
            // A folder or session opened meanwhile owns the window: this verdict is of logs
            // that are no longer on screen.
            guard generation == analysisGeneration else { return }
            withAnimation { analysisReport = report }
        }
    }

    // MARK: - USB

    /// Extracts the crash logs of `requested`, else of the selected iPhone, and analyses them.
    func pullFromUSB(udid requested: String? = nil) async {
        guard !extractsWithUSBTools || usbService.isAvailable else {
            errorMessage = NSLocalizedString("The USB tools are missing from this copy of iCrashDiag. Reinstall the app.",
                                             bundle: .main, comment: "USB extraction unavailable")
            return
        }
        // One analysis at a time, reserved BEFORE the first suspension: a second read started
        // meanwhile (the menu, a read on plug) would interleave its logs with this one's.
        guard !isLoading else { return }
        isLoading = true
        loadingStage = .scanning
        let generation = beginAnalysis()

        let svc = usbService
        // Without the USB monitor (Settings › polling off) the roster is empty: ask the tool,
        // off the main actor (it is a process).
        var target = requested ?? devices.selectedUDID
        if target == nil {
            target = await Task.detached(priority: .userInitiated) { svc.listDevices().first }.value
            guard generation == analysisGeneration else { return }   // a folder opened meanwhile owns the window
        }
        guard let udid = target else {
            isLoading = false
            loadingStage = .idle
            errorMessage = NSLocalizedString("No iPhone detected. Connect it with a USB cable.",
                                             bundle: .main, comment: "USB extraction without a device")
            return
        }
        let device = devices.report(for: udid)
        let token = UUID()
        readingUDID = udid
        readingToken = token
        defer { if readingToken == token { endReading() } }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("iCrashDiag-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let extract = extractLogs
        let result = await Task.detached(priority: .userInitiated) {
            extract(udid, tempDir)
        }.value
        guard generation == analysisGeneration else {
            // Overtaken while copying (a folder opened from the Finder, a session reopened): the
            // window shows that one now; this copy is dropped, the iPhone's page offers the read again.
            try? FileManager.default.removeItem(at: tempDir)
            return
        }
        if result.success {
            let label = device?.name ?? "iPhone (USB)"
            // Overtaken during the analysis, nothing kept a reference to this copy (the history is
            // written only by an analysis that ends): it is dropped like the others.
            if !(await importFolder(url: tempDir, sourceLabel: label, device: device, deviceUDID: udid)) {
                try? FileManager.default.removeItem(at: tempDir)
            }
        } else {
            // A failed copy can leave half of the logs behind: they are never analysed.
            try? FileManager.default.removeItem(at: tempDir)
            errorMessage = "USB extraction failed: \(result.output)"
            isLoading = false
            loadingStage = .idle
        }
    }

    // MARK: - Plugged iPhones

    /// What `USBMonitor` saw. Starts one probe per new connection, forgets the gone ones.
    /// Plugging the iPhone the window follows opens its page: the app is there for it.
    func deviceEvent(_ event: DeviceRoster.Event) {
        apply(devices.reduce(event))
        if case .attached(let udid) = event, devices.selectedUDID == udid { page = .device }
    }

    /// The pairing card's button: the iPhone shows "Trust this computer?", then it is read again.
    /// WHY only on a click: the probe never pairs by itself (`DeviceProbe.validatePairing` looks
    /// the pair record up before any session), so plugging a customer's iPhone never pops the
    /// dialog behind the technician's back.
    func askToTrust(udid: String) async {
        let probe = deviceProbe
        _ = await probe.pair(udid: udid)
        deviceEvent(.reprobe(udid))
    }

    /// The device page shows the screen of `udid` (called when it appears or changes device).
    func startMirroring(udid: String) {
        mirroredUDID = udid
        screenMirror.start(udid: udid)
    }

    /// The device page is gone: the iPhone shows a recording indicator while a session runs.
    func stopMirroring() {
        mirroredUDID = nil
        screenMirror.stop()
    }

    private func apply(_ delta: DeviceRoster.Delta) {
        for udid in delta.detached {
            probeTasks.removeValue(forKey: udid)?.cancel()
            announced = announced.filter { $0.udid != udid }
            autoPulled = autoPulled.filter { $0.udid != udid }
            if udid == mirroredUDID { stopMirroring() }
        }
        // The last iPhone is gone: back to the analysis, so the next plug does not jump pages.
        if devices.selectedUDID == nil, page == .device { page = .analysis }
        for ticket in delta.toProbe { startProbe(ticket) }
    }

    private func startProbe(_ ticket: DeviceRoster.Ticket) {
        probeTasks[ticket.udid]?.cancel()
        let stream = readDevice(ticket.udid, knowledgeBase)
        // Cancelling this task ends the stream, which cancels the probe at its next step.
        probeTasks[ticket.udid] = Task { [weak self] in
            for await report in stream {
                guard let self, !Task.isCancelled else { return }
                if !self.devices.reduce(.report(report, ticket)).reportRejected {
                    self.reportArrived(report, ticket: ticket)
                }
            }
        }
    }

    /// Once per connection: the notification when its name is known, the reading of its logs
    /// (on by default, Settings) when the Mac is trusted — extraction needs it.
    /// WHY on by default (Sam, 2026-11-23): « de base, ça doit être lu quand on se connecte
    /// aussi, pour voir s'il y a un problème de base. L'application est dédiée à ça. »
    private func reportArrived(_ report: DeviceReport, ticket: DeviceRoster.Ticket) {
        if let name = report.name, !announced.contains(ticket) {
            announced.insert(ticket)
            NotificationService.deviceConnected(name: name,
                                                readsLogs: autoCaptureEnabled() && report.pairing == .paired)
        }
        guard autoCaptureEnabled(), report.pairing == .paired, report.loaded.contains(.identity),
              !isLoading, !autoPulled.contains(ticket) else { return }
        autoPulled.insert(ticket)
        Task { await pullFromUSB(udid: ticket.udid) }
    }

    // MARK: - Export

    func copyReportToClipboard() {
        guard licenseService.isPro else { showLicenseGate = true; return }
        guard let report = analysisReport else { return }
        let md = exportService.generateMarkdown(crashes: crashLogs, report: report)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
    }

    func saveReportAsFile() {
        guard licenseService.isPro else { showLicenseGate = true; return }
        guard let report = analysisReport else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "iCrashDiag-Report.md"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let md = exportService.generateMarkdown(crashes: crashLogs, report: report)
        try? md.write(to: url, atomically: true, encoding: .utf8)
    }

    /// JSON of every log and the report. WHY behind Pro like the others: it used to sit, ungated,
    /// at the bottom of the overview — the free version exported what the Export menu locked.
    func saveReportAsJSON() {
        guard licenseService.isPro else { showLicenseGate = true; return }
        guard let report = analysisReport else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "iCrashDiag-Report.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try exportService.generateJSON(crashes: crashLogs, report: report,
                                                      includeRawBody: AppSettings.shared.exportIncludeRawBody)
            try data.write(to: url, options: .atomic)
        } catch {
            errorMessage = String(format: NSLocalizedString("JSON export failed: %@", bundle: .main, comment: ""),
                                  error.localizedDescription)
        }
    }

    func exportPDF() {
        guard licenseService.isPro else { showLicenseGate = true; return }
        guard let report = analysisReport else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "iCrashDiag-Report.pdf"
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let html = exportService.generateHTML(crashes: crashLogs, report: report)
        Task { @MainActor in
            do {
                let exporter = PDFExporter()
                let data = try await exporter.export(html: html)
                try data.write(to: url)
            } catch {
                errorMessage = "PDF export failed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Sample Logs (demo / onboarding)

    func loadSamples() async {
        guard let samplesURL = Self.bundledSamplesURL else { return }
        await importFolder(url: samplesURL, sourceLabel: "Sample Logs")
    }

    /// The four sample logs shipped in the app (also the tests' and the bench's fake iPhone).
    static var bundledSamplesURL: URL? {
        Bundle.module.resourceURL?.appendingPathComponent("samples")
    }

    // MARK: - USB Availability

    func checkUSBAvailability() {
        usbAvailable = usbService.isAvailable
    }

    // MARK: - Real cases

    /// Every real case that describes `diagnosis`: this shop's first, then other shops', then the
    /// forum cases of the KB.
    func realCases(for diagnosis: Diagnosis) -> [RealCase] {
        RealCases.matching(diagnosis, in: [myCases, communityCases, knowledgeBase.realCases])
    }

    /// Records what was done on a phone, then shares it when the shop allows it. The local save
    /// comes first and never depends on the network: a case not accepted by the service is sent
    /// again by `refreshCommunityCases()`.
    func recordCase(_ realCase: RealCase) {
        do {
            myCases = try caseStore.save(realCase)
        } catch {
            errorMessage = uiString("The case could not be saved: %@", error.localizedDescription)
            return
        }
        guard AppSettings.shared.shareCases else { return }
        let store = caseStore
        let key = licenseService.licenseKey
        let device = LicenseService.deviceId()
        Task.detached {
            if await CommunityService.shared.submitCase(realCase, licenseKey: key, deviceID: device) {
                try? store.markSent(realCase.id)
            }
        }
    }

    func deleteCase(id: String) {
        myCases = (try? caseStore.delete(id: id)) ?? myCases
    }

    /// At launch: downloads the shops' cases (the cache stays when offline) and sends again the
    /// own cases the service has not accepted yet.
    func refreshCommunityCases() async {
        if let fresh = await CommunityService.shared.fetchCases() {
            communityCases = fresh
            try? caseStore.replaceCommunity(fresh)
        }
        guard AppSettings.shared.shareCases else { return }
        let sent = caseStore.sentIDs()
        let key = licenseService.licenseKey
        let device = LicenseService.deviceId()
        for realCase in myCases where !sent.contains(realCase.id) {
            if await CommunityService.shared.submitCase(realCase, licenseKey: key, deviceID: device) {
                try? caseStore.markSent(realCase.id)
            }
        }
    }

    // MARK: - Knowledge Base reload

    /// Reloads KnowledgeBase from disk (after an OTA update) without restarting the app.
    /// Also rebuilds parserEngine and diagnosisEngine so new patterns are used immediately.
    /// Logs already on screen are diagnosed again: an update must change the open analysis too.
    func reloadKnowledgeBase() {
        let kb = KnowledgeBase()
        knowledgeBase = kb
        parserEngine = CrashParserEngine(knowledgeBase: kb)
        diagnosisEngine = DiagnosisEngine(knowledgeBase: kb)

        guard !crashLogs.isEmpty else { return }
        let engine = diagnosisEngine
        let snapshot = crashLogs
        Task {
            let (logs, report) = await Task.detached(priority: .userInitiated) {
                let logs = engine.rediagnosed(snapshot)
                return (logs, engine.analyzeAll(crashes: logs))
            }.value
            // Another folder may have been opened meanwhile: only replace the same logs.
            guard crashLogs.map(\.id) == snapshot.map(\.id) else { return }
            crashLogs = logs
            analysisReport = report
        }
    }
}
