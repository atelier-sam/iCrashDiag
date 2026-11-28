import SwiftUI
import UniformTypeIdentifiers

/// The window: the rail on the left (`SidebarView`), the page on the right — the plugged
/// iPhone, the synthesis at full width, or a list with the selected log beside it.
///
/// WHY an `HStack` under a hidden title bar and not a `NavigationSplitView`: Sam, 2026-11-23,
/// found the system sidebar « d'un ancien temps » (collapse button, blue selection, big
/// buttons). What the system gave and is rebuilt here: moving the window (`WindowDragArea` in
/// the rail head and each `PageHeader`), the search field and ⌘F (`HeaderSearchField`), ⌘O
/// (`iCrashDiagApp` commands), the minimum size (below).
///
/// WHY not three columns: the list column was always there, even on the overview, so the
/// verdict had a third of the window and the technician scrolled 369 file names.
struct ContentView: View {
    @Environment(AppViewModel.self) private var viewModel

    /// Below this the synthesis' three columns and the log detail no longer fit.
    static let minimumSize = CGSize(width: 1000, height: 640)

    var body: some View {
        // Named apart from `viewModel`: the drop handler's Task must capture the environment
        // object, not this local (Swift 6 refuses to send it).
        @Bindable var bindable = viewModel
        ZStack {
            // No line between the rail and the page: Bramy parts them by the two creams alone.
            HStack(spacing: 0) {
                SidebarView()
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.page)
            }
            .ignoresSafeArea()

            // Loading curtain for a folder; the plugged iPhone's logs are read on its own page
            // (`ReadingPanel`), so plugging an iPhone never hides the window.
            if viewModel.isLoading && !viewModel.isReadingPluggedDevice {
                LoadingView(
                    stage: viewModel.loadingStage,
                    progress: viewModel.loadingProgress,
                    parsed: viewModel.loadingParsed,
                    total: viewModel.loadingTotal,
                    currentFile: viewModel.loadingCurrentFile,
                    message: viewModel.loadingMessage
                )
                .ignoresSafeArea()
                .zIndex(100)
                .transition(.opacity.animation(.easeInOut(duration: 0.25)))
            }

            // License gate overlay
            if viewModel.showLicenseGate {
                LicenseGateView()
                    .ignoresSafeArea()
                    .zIndex(200)
                    .transition(.opacity.animation(.easeInOut(duration: 0.3)))
            }
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .foregroundStyle(Color.ink)
        .tint(Color.accent)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: viewModel.isLoading)
        .alert(Text("Error", bundle: .module), isPresented: .init(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button { viewModel.errorMessage = nil } label: { Text("OK", bundle: .module) }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        // The one folder picker of the window: the rail's "+", the welcome page and ⌘O raise
        // `showsFolderPicker` (there were three pickers, and ⌘O only worked on the welcome page).
        .fileImporter(isPresented: $bindable.showsFolderPicker, allowedContentTypes: [.folder]) { result in
            // `open` watches the folder only if its analysis was not overtaken (it used to watch
            // a folder whose import a newer one had cancelled).
            if case .success(let url) = result {
                Task { await viewModel.open(url) }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in await viewModel.open(url) }
                }
            }
            return true
        }
    }

    // MARK: - Page

    /// One page per iPhone (`PhonePage`): plugged, with its logs' verdict once read; or the
    /// logs of a folder. One level down, the lists of logs (`LogBrowserView`).
    @ViewBuilder
    private var page: some View {
        let analysis = viewModel.analysisReport.flatMap { report in
            viewModel.overview.map { PhoneAnalysis(report: report, overview: $0) }
        }
        if viewModel.showsPluggedDevice, let device = viewModel.deviceReport {
            PhonePage(device: device, analysis: viewModel.analysisIsOfPluggedDevice ? analysis : nil) {
                LiveScreenView(udid: device.udid, pairing: device.pairing)
            }
        } else if let analysis {
            if viewModel.scope == .synthesis {
                PhonePage(analysis: analysis)
            } else {
                VStack(spacing: 0) {
                    header
                    LogBrowserView()
                }
            }
        } else {
            WelcomeView()
        }
    }

    /// The header of a list of logs: the way back to the iPhone's page, the list's name, search,
    /// order, export.
    @ViewBuilder
    private var header: some View {
        @Bindable var viewModel = viewModel
        PageHeader(title: title, subtitle: subtitle, back: back) {
            HeaderSearchField(text: $viewModel.searchText,
                              prompt: Text("Search these logs", bundle: .module))
            Menu {
                Picker(selection: $viewModel.newestFirst) {
                    Text("Newest first", bundle: .module).tag(true)
                    Text("Oldest first", bundle: .module).tag(false)
                } label: {
                    Text("Order", bundle: .module)
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .menuStyle(.button)
            .buttonStyle(HeaderButtonStyle())
            .menuIndicator(.hidden)
            .fixedSize()
            .help(Text("Order of the list", bundle: .module))
            .accessibilityLabel(Text("Order of the list", bundle: .module))
            ExportMenu()
        }
    }

    // MARK: - Title

    /// Back to the page of the iPhone these logs come from (plugged or not).
    private var back: PageBack? {
        guard let overview = viewModel.overview else { return nil }
        let name: String
        if viewModel.analysisIsOfPluggedDevice, let device = viewModel.deviceReport {
            name = device.name ?? device.modelName ?? "iPhone"
        } else {
            name = overview.primaryDevice ?? viewModel.sourceLabel ?? uiString("Synthesis")
        }
        let vm = viewModel
        return PageBack(name: name) { vm.show(.synthesis) }
    }

    /// The list's name: "All logs", the cause…
    /// WHY `Text` and not `String(localized:)`: that one picks the language of the process's main
    /// bundle by itself, past the LocalizationShim; `Text(…, bundle: .module)` is the path every
    /// other label takes.
    private var title: Text {
        guard let overview = viewModel.overview else { return Text(verbatim: "iCrashDiag") }
        switch viewModel.scope {
        case .synthesis: return PhoneHeader.title(overview, source: viewModel.sourceLabel)
        case .allLogs: return Text("All logs", bundle: .module)
        case .cause(let id):
            if let cause = overview.causes.first(where: { $0.patternID == id }) { return Text(verbatim: cause.shortTitle) }
            return Text("Cause", bundle: .module)
        case .unexplained: return Text("Unexplained faults", bundle: .module)
        case .otherLogs: return Text("Other logs", bundle: .module)
        case .telemetry: return Text("Apple telemetry", bundle: .module)
        }
    }

    /// "276 logs".
    private var subtitle: Text {
        Text("^[\(viewModel.scopedLogs.count) log](inflect: true)", bundle: .module)
    }
}

// MARK: - Export

/// The report's exports, in the header of the iPhone's page and of its lists.
struct ExportMenu: View {
    @Environment(AppViewModel.self) private var viewModel

    var body: some View {
        let isPro = viewModel.licenseService.isPro
        return Menu {
            Button { viewModel.copyReportToClipboard() } label: {
                Label { Text("Copy as Markdown", bundle: .module) } icon: { Image(systemName: isPro ? "doc.on.clipboard" : "lock.fill") }
            }
            Button { viewModel.saveReportAsFile() } label: {
                Label { Text("Save as Markdown…", bundle: .module) } icon: { Image(systemName: isPro ? "doc.text" : "lock.fill") }
            }
            Button { viewModel.saveReportAsJSON() } label: {
                Label { Text("Save as JSON…", bundle: .module) } icon: { Image(systemName: isPro ? "curlybraces" : "lock.fill") }
            }
            Divider()
            Button { viewModel.exportPDF() } label: {
                Label { Text("Export PDF…", bundle: .module) } icon: { Image(systemName: isPro ? "doc.richtext" : "lock.fill") }
            }
        } label: {
            Label { Text("Export", bundle: .module) } icon: { Image(systemName: "square.and.arrow.up") }
                .labelStyle(.titleAndIcon)
        }
        .menuStyle(.button)
        .buttonStyle(HeaderButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help(isPro ? Text("Export the report", bundle: .module) : Text("Export the report — requires Pro", bundle: .module))
    }
}
