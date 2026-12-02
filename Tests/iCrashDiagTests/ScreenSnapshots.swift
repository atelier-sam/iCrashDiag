import AppKit
import SwiftUI
import Testing
@testable import iCrashDiag

/// Makes the app's resource bundle answer in one language. WHY: a resource bundle only offers
/// the languages of the MAIN bundle, and the test runner's main bundle is English-only — so
/// `Text(…, bundle: .module)` stayed English whatever AppleLanguages said. Bench only.
final class LanguageBundle: Bundle, @unchecked Sendable {
    nonisolated(unsafe) private static var table: Bundle?

    static func install(language: String, in bundle: Bundle) {
        guard let path = bundle.path(forResource: language, ofType: "lproj"), let lproj = Bundle(path: path) else { return }
        table = lproj
        if object_getClass(bundle) !== LanguageBundle.self { object_setClass(bundle, LanguageBundle.self) }
    }

    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        let missing = "\u{1}icd-missing"
        if let found = Self.table?.localizedString(forKey: key, value: missing, table: tableName), found != missing {
            return found
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}

/// Opt-in capture bench: renders the real screens from a folder of .ips files to PNG, light and
/// dark, at full height — what a design review needs and a 780-pt window cannot show.
///
///     ICD_SNAPSHOT_FOLDER=/path/to/logs ICD_SNAPSHOT_OUT=/path/to/out \
///         swift test --filter ScreenSnapshots
///
/// WHY a bench and not screencapture of the app: the app window cannot be resized without
/// Accessibility rights, and the sidebar shows the user's history (customer serial numbers in
/// folder names). Here the history is empty and nothing is written to Application Support.
/// Real folders are customer data: they never enter the repository, only the PNGs' reviewer sees them.
@MainActor
@Suite("ScreenSnapshots")
struct ScreenSnapshots {

    nonisolated private static var env: [String: String] { ProcessInfo.processInfo.environment }

    /// The interface's language (ICD_SNAPSHOT_LANG, French by default), set like the
    /// -AppleLanguages argument: volatile, nothing written to the defaults.
    private func prepareApp() {
        let language = Self.env["ICD_SNAPSHOT_LANG"] ?? "fr"
        UserDefaults.standard.setVolatileDomain(["AppleLanguages": [language]], forName: UserDefaults.argumentDomain)
        LocalizationShim.install()
        LanguageBundle.install(language: language, in: Bundle.module)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
    }

    @Test("render the device page from a witness iPhone (no iPhone needed)",
          .enabled(if: ScreenSnapshots.env["ICD_SNAPSHOT_OUT"] != nil))
    func renderDevicePage() async throws {
        prepareApp()
        let out = URL(fileURLWithPath: Self.env["ICD_SNAPSHOT_OUT"] ?? "/tmp")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let vm = AppViewModel(historyStore: .throwaway())
        vm.sessionHistory = []
        let appearances = [(false, "clair"), (true, "sombre")]

        for (dark, suffix) in appearances {
            for (name, report) in [("appareil", WitnessDevice.report), ("appareil-se-fier", WitnessDevice.untrusted),
                                   ("appareil-lecture", WitnessDevice.reading)] {
                try render(PhonePage(device: report, analysis: nil) { WitnessDevice.Screen() }
                            .background(Color.page),
                           vm: vm, width: 1024, height: 860, dark: dark,
                           to: out.appendingPathComponent("\(name)-\(suffix).png"))
            }
            // The narrowest window (1000 pt) leaves 744 pt to the page: one column of cards.
            try render(PhonePage(device: WitnessDevice.report, analysis: nil) { WitnessDevice.Screen() }
                        .background(Color.page),
                       vm: vm, width: 744, height: 1500, dark: dark,
                       to: out.appendingPathComponent("appareil-etroit-\(suffix).png"))
        }

        // The whole window as the technician lives it: the iPhone plugged, its logs read at once
        // (the bundled samples stand in for them), then their verdict on its page, then one
        // level down. The capture backend is fake: the phone frame shows "connecting".
        let witness = WitnessDevice.report
        let extractor = SampleExtractor(samples: AppViewModel.bundledSamplesURL, gated: true)
        let plugged = AppViewModel(readDevice: { _, _ in
            AsyncStream { $0.yield(witness); $0.finish() }
        }, captureBackend: FakeCaptureBackend(), extractLogs: extractor.extractor,
           autoCapture: { true }, historyStore: .throwaway())
        plugged.sessionHistory = []
        plugged.usbAvailable = true
        plugged.deviceEvent(.attached(witness.udid))
        // WHY await here: `render` spins a nested run loop inside a main-actor job, which does
        // not run other main-actor jobs — the report would never land before the shot.
        for _ in 0..<400 where !plugged.isReadingPluggedDevice {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        try #require(plugged.isReadingPluggedDevice)
        for (dark, suffix) in appearances {
            try render(ContentView(), vm: plugged, width: 1280, height: 860, dark: dark,
                       to: out.appendingPathComponent("fenetre-appareil-lecture-\(suffix).png"))
        }

        extractor.open()
        for _ in 0..<4000 where plugged.analysisReport == nil || plugged.readingUDID != nil {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        try #require(plugged.analysisIsOfPluggedDevice)
        let analysed = try #require(plugged.analysisReport.flatMap { r in
            plugged.overview.map { PhoneAnalysis(report: r, overview: $0) }
        })
        // Tall enough for the whole page: its own height plus the header.
        let pageHeight = NSHostingController(rootView: PhonePageContent(device: plugged.deviceReport, analysis: analysed) {
            WitnessDevice.Screen()
        }.environment(plugged)).sizeThatFits(in: CGSize(width: 1000, height: 100_000)).height
        let fullHeight = min(max(860, ceil(pageHeight) + 90), 3200)

        for (dark, suffix) in appearances {
            plugged.showPluggedDevice()
            try render(ContentView(), vm: plugged, width: 1280, height: 860, dark: dark,
                       to: out.appendingPathComponent("fenetre-appareil-\(suffix).png"))
            try render(ContentView(), vm: plugged, width: 1280, height: fullHeight, dark: dark,
                       to: out.appendingPathComponent("fenetre-appareil-entiere-\(suffix).png"))
            // The verdict's button: the logs of the dominant cause, else all of them.
            if let dominant = analysed.overview.dominant {
                plugged.show(.cause(dominant.patternID))
            } else {
                plugged.show(.allLogs)
            }
            try render(ContentView(), vm: plugged, width: 1280, height: 860, dark: dark,
                       to: out.appendingPathComponent("fenetre-appareil-journaux-\(suffix).png"))
        }
        plugged.stopMirroring()

        for (dark, suffix) in appearances {
            // The live screen's states, side by side, without a camera session.
            let states: [(MirrorState, PairingState)] = [
                (.waitingForDevice, .needsTrust), (.waitingForDevice, .paired), (.needsPermission, .paired),
                (.denied, .paired), (.failed("The capture session did not start."), .paired),
            ]
            try render(HStack(spacing: 24) {
                           ForEach(Array(states.enumerated()), id: \.offset) { _, item in
                               // 200 pt: narrower than the page's 236, the worst case for wrapping.
                               PhoneFrame(width: 200, aspectRatio: 19.5 / 9) {
                                   ScreenStatus(state: item.0, pairing: item.1)
                               }
                           }
                       }
                       .padding(24)
                       .frame(maxWidth: .infinity, maxHeight: .infinity)
                       .background(Color.page),
                       vm: vm, width: 1200, height: 520, dark: dark,
                       to: out.appendingPathComponent("ecran-etats-\(suffix).png"))
        }
    }

    @Test("render synthesis, a cause and the window for ICD_SNAPSHOT_FOLDER",
          .enabled(if: ScreenSnapshots.env["ICD_SNAPSHOT_FOLDER"] != nil && ScreenSnapshots.env["ICD_SNAPSHOT_OUT"] != nil))
    func renderScreens() throws {
        prepareApp()

        let folder = URL(fileURLWithPath: Self.env["ICD_SNAPSHOT_FOLDER"] ?? "/")
        let out = URL(fileURLWithPath: Self.env["ICD_SNAPSHOT_OUT"] ?? "/tmp")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let kb = KnowledgeBase(directory: RealFolderReport.repoKnowledgeDir)
        let parser = CrashParserEngine(knowledgeBase: kb)
        // The screens' language for the parts and steps too, not only for the labels.
        let engine = DiagnosisEngine(knowledgeBase: kb, french: (Self.env["ICD_SNAPSHOT_LANG"] ?? "fr") == "fr")
        var logs: [CrashLog] = []
        if let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) {
            for case let url as URL in e where url.pathExtension.lowercased() == "ips" {
                guard var log = try? parser.parseFile(url: url) else { continue }
                log.diagnosis = engine.diagnose(crash: log)
                logs.append(log)
            }
        }
        try #require(!logs.isEmpty, "no .ips under \(folder.path)")
        let report = engine.analyzeAll(crashes: logs)

        let vm = AppViewModel(historyStore: .throwaway())
        // The other phones of the rail: made-up entries (models only, no customer's name), so
        // the list of phones shows without the user's own history.
        vm.sessionHistory = [
            AnalysisSession(date: .now.addingTimeInterval(-3_600 * 5), sourceLabel: "a", deviceModel: "iPhone 14 Pro",
                            crashes: [], storedFolderPath: "/nonexistent/a"),
            AnalysisSession(date: .now.addingTimeInterval(-86_400 * 2), sourceLabel: "b", deviceModel: "iPhone SE (2nd generation)",
                            crashes: [], storedFolderPath: "/nonexistent/b"),
            AnalysisSession(date: .now.addingTimeInterval(-86_400 * 6), sourceLabel: "c", deviceModel: "iPhone 16",
                            crashes: [], storedFolderPath: "/nonexistent/c"),
        ]
        vm.present(logs: logs, report: report, sourceLabel: folder.lastPathComponent, folderURL: folder)
        let overview = try #require(vm.overview)

        // Tall enough to show the whole synthesis: the page's own height plus the title bar.
        let pageHeight = NSHostingController(rootView: PhonePageContent(
            device: nil, analysis: PhoneAnalysis(report: report, overview: overview)) { EmptyView() }
            .environment(vm)).sizeThatFits(in: CGSize(width: 1000, height: 100_000)).height
        let fullHeight = min(max(860, ceil(pageHeight) + 60), 3200)

        for dark in [false, true] {
            let suffix = dark ? "sombre" : "clair"
            // The welcome page: nothing loaded yet (history hidden, it is the user's own).
            let empty = AppViewModel()
            empty.sessionHistory = []
            empty.usbAvailable = true
            try render(ContentView(), vm: empty, width: 1280, height: 820, dark: dark,
                       to: out.appendingPathComponent("fenetre-accueil-\(suffix).png"))
            // The whole window on the synthesis (full page, then the first screen), then on the dominant cause.
            try render(ContentView(), vm: vm, width: 1280, height: fullHeight, dark: dark,
                       to: out.appendingPathComponent("synthese-\(suffix).png"))
            try render(ContentView(), vm: vm, width: 1280, height: 860, dark: dark,
                       to: out.appendingPathComponent("fenetre-synthese-\(suffix).png"))
            if let dominant = overview.dominant {
                vm.show(.cause(dominant.patternID))
                try render(ContentView(), vm: vm, width: 1280, height: 860, dark: dark,
                           to: out.appendingPathComponent("fenetre-cause-\(suffix).png"))
                vm.show(.synthesis)
            }
            // The sheet that records a real case (the cases themselves are on the synthesis page).
            // WHY a set height: a Form takes all the height offered, and `render` offers
            // 100 000 pt when asked for the natural height.
            if let diagnosis = report.dominantDiagnosis, diagnosis.signal != nil,
               let model = vm.crashLogs.first(where: { $0.diagnosis?.patternID == diagnosis.patternID })?.deviceModel {
                try render(RecordCaseSheet(diagnosis: diagnosis, model: model), vm: vm, width: 480, height: 560,
                           dark: dark, to: out.appendingPathComponent("fiche-cas-\(suffix).png"))
            }
            // Every log of the phone, grouped by what they say.
            vm.show(.allLogs)
            try render(ContentView(), vm: vm, width: 1280, height: 860, dark: dark,
                       to: out.appendingPathComponent("fenetre-journaux-\(suffix).png"))
            vm.show(.synthesis)
        }
    }

    /// Renders `view` in an off-screen window at 2× and writes a PNG. A nil height takes the
    /// height the view asks for at that width.
    private func render<V: View>(_ view: V, vm: AppViewModel, width: CGFloat, height: CGFloat?,
                                 dark: Bool, to url: URL) throws {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // WHY the locale in the environment: a resource bundle only offers the languages of the
        // main bundle, and the test runner's is English; SwiftUI's Text follows this locale.
        let rooted = view
            .environment(vm)
            .environment(\.locale, Locale(identifier: Self.env["ICD_SNAPSHOT_LANG"] ?? "fr"))
            .environment(\.colorScheme, dark ? .dark : .light)
            .background(Color(nsColor: .windowBackgroundColor))
        let controller = NSHostingController(rootView: rooted)
        let h = height ?? controller.sizeThatFits(in: CGSize(width: width, height: 100_000)).height
        let rect = NSRect(x: 0, y: 0, width: width, height: ceil(h))

        // The app's window: `.windowStyle(.hiddenTitleBar)` = a transparent title bar over a
        // full-size content view, traffic lights over the rail.
        let window = NSWindow(contentRect: rect,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = appearance
        window.contentViewController = controller
        window.setContentSize(rect.size)
        // Key window: the sidebar draws its selection in the accent colour, not black.
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        // Lets SwiftUI, the split view and the chart finish their first passes.
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))

        // The window server's own picture (selection colour, vibrancy); cacheDisplay below is the
        // fallback when screencapture is missing or refused (no Screen Recording right).
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), url.path]
        if (try? capture.run()) != nil {
            capture.waitUntilExit()
            if capture.terminationStatus == 0, FileManager.default.fileExists(atPath: url.path) { return }
        }

        let host = controller.view
        let scale: CGFloat = 2
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(rect.width * scale), pixelsHigh: Int(rect.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = rect.size
        NSAppearance.current = appearance
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
    }
}
