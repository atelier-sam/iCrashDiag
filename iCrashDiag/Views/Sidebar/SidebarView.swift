import SwiftUI

/// The left rail: the brand and the import menu, the plugged iPhone, then ONE choice of what
/// the window shows (`AnalysisScope`), the history, and the licence and settings at the foot.
///
/// WHY a rail of our own and not a `List(.sidebar)` in a `NavigationSplitView`: Sam,
/// 2026-11-23 — « le menu de gauche, entre les boutons et les boutons pour compresser le menu,
/// je le trouve d'un ancien temps ». The system list brought the blue selection, the collapse
/// button and two full-width buttons; here the rows are quiet, the selection is a soft ink
/// fill, and importing is one "+".
///
/// WHY every count comes from `AnalysisOverview`: the former sidebar stacked four filter
/// systems whose counts disagreed; the causes add up to the faults and the groups to the files.
struct SidebarView: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.openSettings) private var openSettings
    @State private var showsMinorCauses = false
    /// The rail takes the arrow keys once one of its rows is clicked, as the system list did.
    @FocusState private var hasKeyboardFocus: Bool

    static let width: CGFloat = 240

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                // The traffic lights sit over the rail's top-left corner.
                .padding(.top, 38)
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
                .background(WindowDragArea())

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    deviceSection
                    if let overview = viewModel.overview {
                        analysisSection(overview)
                        causesSection(overview)
                        outsideSection(overview)
                    }
                    historySection
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
            .focusable()
            .focusEffectDisabled()
            .focused($hasKeyboardFocus)
            .onKeyPress(.downArrow) { step(by: 1) }
            .onKeyPress(.upArrow) { step(by: -1) }

            footer
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background(Color.rail.ignoresSafeArea())
        .onAppear { viewModel.checkUSBAvailability() }
        // A folded cause opened from elsewhere (the logs list, a search) unfolds its group, so
        // the selected row is never hidden.
        .onChange(of: viewModel.scope, initial: true) { _, scope in
            switch scope {
            case .unexplained:
                showsMinorCauses = true
            case .cause(let id) where viewModel.overview?.minorCauses.contains(where: { $0.patternID == id }) == true:
                showsMinorCauses = true
            default:
                break
            }
        }
    }

    // MARK: - Header

    /// The rail head: the mark and the name, in the system face like the rest of the window.
    private var header: some View {
        HStack(spacing: 9) {
            BrandMark(size: 22)
            Text(verbatim: "iCrashDiag")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.ink)
            Spacer(minLength: 4)
            importMenu
        }
    }

    private var importMenu: some View {
        Menu {
            Button {
                viewModel.showsFolderPicker = true
            } label: {
                Label { Text("Import Folder…", bundle: .module) } icon: { Image(systemName: "folder") }
            }
            Button {
                Task { await viewModel.pullFromUSB() }
            } label: {
                Label { Text("Pull from iPhone", bundle: .module) } icon: { Image(systemName: "iphone.gen3") }
            }
            .disabled(!viewModel.usbAvailable || viewModel.deviceReport?.pairing != .paired || viewModel.isLoading)
            Divider()
            Button {
                Task { await viewModel.loadSamples() }
            } label: {
                Label { Text("Try with sample logs", bundle: .module) } icon: { Image(systemName: "sparkles") }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.inkSoft)
                .frame(width: 26, height: 26)
                .background(Color.card, in: Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(Text("Import logs", bundle: .module))
        .accessibilityLabel(Text("Import logs", bundle: .module))
    }

    // MARK: - Device

    @ViewBuilder
    private var deviceSection: some View {
        if let device = viewModel.deviceReport {
            // The iPhone's page, which is also the synthesis of its logs once read.
            let isSelected = viewModel.showsPluggedDevice
            Button {
                viewModel.showPluggedDevice()
                hasKeyboardFocus = true
            } label: {
                DeviceRailCard(device: device, isSelected: isSelected)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "cable.connector")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.inkFaint)
                    .frame(width: 18)
                Group {
                    if viewModel.usbAvailable {
                        Text("Plug in an iPhone to read it.", bundle: .module)
                    } else {
                        Text("USB tools are missing from this copy of the app: reinstall iCrashDiag.", bundle: .module)
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.inkFaint)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }

    // MARK: - Scopes

    private func isSelected(_ scope: AnalysisScope) -> Bool {
        !viewModel.showsPluggedDevice && viewModel.page == .analysis && viewModel.scope == scope
    }

    private func row(_ scope: AnalysisScope, title: Text, icon: String? = nil,
                     severity: Severity? = nil, count: Int?, help: Text? = nil) -> some View {
        RailRow(title: title, icon: icon, severity: severity, count: count,
                isSelected: isSelected(scope), help: help) {
            viewModel.show(scope)
            hasKeyboardFocus = true
        }
    }

    /// ↑ / ↓ move the selection along the rows as they are drawn (`railScopes`).
    private func step(by delta: Int) -> KeyPress.Result {
        guard let overview = viewModel.overview else { return .ignored }
        let scopes = overview.railScopes(showsMinorCauses: showsMinorCauses)
        guard !scopes.isEmpty else { return .ignored }
        let current = viewModel.page == .analysis ? scopes.firstIndex(of: viewModel.scope) : nil
        let next = current.map { min(max($0 + delta, 0), scopes.count - 1) } ?? 0
        if next != current { viewModel.show(scopes[next]) }
        return .handled
    }

    /// The logs of the plugged iPhone sit under its card, which is their synthesis: no second
    /// "Synthesis" row. A folder's logs keep their own heading and synthesis.
    private func analysisSection(_ overview: AnalysisOverview) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if viewModel.analysisIsOfPluggedDevice {
                RailSectionLabel(text: Text("Its logs", bundle: .module))
            } else {
                RailSectionLabel(text: Text(verbatim: viewModel.sourceLabel ?? uiString("Analysis")))
                row(.synthesis, title: Text("Synthesis", bundle: .module), icon: "square.text.square", count: nil)
            }
            row(.allLogs, title: Text("All logs", bundle: .module), icon: "list.bullet",
                count: overview.faults + overview.otherLogs)
        }
    }

    @ViewBuilder
    private func causesSection(_ overview: AnalysisOverview) -> some View {
        if overview.faults > 0 {
            VStack(alignment: .leading, spacing: 2) {
                RailSectionLabel(text: Text("Causes of the ^[\(overview.faults) fault](inflect: true)", bundle: .module))
                // The fault (and a second recurring hardware fault) in plain sight; the isolated
                // and minor causes folded under "Other causes", as on the synthesis
                // (`AnalysisOverview.significantCauses`). Without a dominant cause nothing is
                // singled out, so nothing is folded.
                if overview.dominant == nil {
                    ForEach(overview.causes) { cause in causeRow(cause) }
                    unexplainedRow(overview)
                } else {
                    ForEach(overview.significantCauses) { cause in causeRow(cause) }
                    if overview.minorFaults > 0 {
                        RailDisclosure(title: Text("Other causes", bundle: .module),
                                       count: overview.minorFaults,
                                       isExpanded: $showsMinorCauses)
                        if showsMinorCauses {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(overview.minorCauses) { cause in causeRow(cause) }
                                unexplainedRow(overview)
                            }
                            .padding(.leading, 12)
                        }
                    }
                }
            }
        }
    }

    private func causeRow(_ cause: AnalysisOverview.Cause) -> some View {
        row(.cause(cause.patternID), title: Text(verbatim: cause.shortTitle), severity: cause.severity,
            count: cause.count, help: Text(verbatim: cause.title))
    }

    @ViewBuilder
    private func unexplainedRow(_ overview: AnalysisOverview) -> some View {
        if overview.unexplainedFaults > 0 {
            row(.unexplained, title: Text("Unexplained faults", bundle: .module),
                icon: "questionmark.circle", count: overview.unexplainedFaults)
        }
    }

    @ViewBuilder
    private func outsideSection(_ overview: AnalysisOverview) -> some View {
        if overview.otherLogs + overview.telemetry > 0 {
            VStack(alignment: .leading, spacing: 2) {
                RailSectionLabel(text: Text("Outside the verdict", bundle: .module))
                if overview.otherLogs > 0 {
                    row(.otherLogs, title: Text("Other logs", bundle: .module), icon: "doc.text",
                        count: overview.otherLogs,
                        help: Text("Reset records, resource reports, simulated crashes: listed, never judged.", bundle: .module))
                }
                if overview.telemetry > 0 {
                    row(.telemetry, title: Text("Apple telemetry", bundle: .module), icon: "chart.bar.xaxis",
                        count: overview.telemetry,
                        help: Text("Usage statistics iOS collects for Apple: set aside from the verdict.", bundle: .module))
                }
            }
        }
    }

    @ViewBuilder
    private var historySection: some View {
        if !viewModel.sessionHistory.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                RailSectionLabel(text: Text("History", bundle: .module))
                ForEach(viewModel.sessionHistory.prefix(viewModel.overview == nil ? 12 : 5)) { session in
                    SessionHistoryRow(session: session) {
                        Task { await viewModel.loadSession(session) }
                    } onLocate: { url in
                        Task { await viewModel.locateSession(session, at: url) }
                    } onDelete: {
                        viewModel.deleteSession(id: session.id)
                    }
                }
            }
        }
    }

    // MARK: - Footer

    /// The rail foot: a bordered card for the licence when logs are held back, then Settings as
    /// a row of its own with its shortcut.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !viewModel.licenseService.isPro, viewModel.lockedCount > 0, let overview = viewModel.overview {
                let total = overview.faults + overview.otherLogs
                VStack(alignment: .leading, spacing: 4) {
                    Text("Free version", bundle: .module)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.ink)
                    Text("\(total - viewModel.lockedCount) of \(total) logs open.", bundle: .module)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        viewModel.showLicenseGate = true
                    } label: {
                        Text("Go Pro", bundle: .module)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                .surface(padding: 12, radius: 10)
                .padding(.bottom, 4)
            }
            RailRow(title: Text("Settings", bundle: .module), icon: "gearshape",
                    shortcut: "⌘,", isSelected: false,
                    help: Text("Open Settings (⌘,)", bundle: .module)) {
                openSettings()
            }
            licenceRow
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }

    /// "Pro" once licensed, else the way to the licence (the card above says it when logs are
    /// held back).
    @ViewBuilder
    private var licenceRow: some View {
        if viewModel.licenseService.isPro {
            RailRow(title: Text("Pro", bundle: .module), icon: "checkmark.seal",
                    isSelected: false, help: Text("Licence", bundle: .module)) {
                viewModel.showLicenseGate = true
            }
        } else if viewModel.lockedCount == 0 || viewModel.overview == nil {
            RailRow(title: Text("Free version", bundle: .module), icon: "seal",
                    isSelected: false, help: Text("Go Pro", bundle: .module)) {
                viewModel.showLicenseGate = true
            }
        }
    }
}

extension AnalysisOverview {
    /// The scopes of the rail, top to bottom, as `SidebarView` draws them: what ↑ / ↓ walk.
    /// A folded group's rows are skipped, as they are hidden. Kept beside the view it mirrors;
    /// `SidebarNavigationTests` pins the order.
    func railScopes(showsMinorCauses: Bool) -> [AnalysisScope] {
        var scopes: [AnalysisScope] = [.synthesis, .allLogs]
        if faults > 0 {
            if dominant == nil {
                scopes += causes.map { .cause($0.patternID) }
                if unexplainedFaults > 0 { scopes.append(.unexplained) }
            } else {
                scopes += significantCauses.map { .cause($0.patternID) }
                if minorFaults > 0, showsMinorCauses {
                    scopes += minorCauses.map { .cause($0.patternID) }
                    if unexplainedFaults > 0 { scopes.append(.unexplained) }
                }
            }
        }
        if otherLogs > 0 { scopes.append(.otherLogs) }
        if telemetry > 0 { scopes.append(.telemetry) }
        return scopes
    }
}

// MARK: - Rows

/// The small label above a group of rows, in sentence case like every label of the window.
private struct RailSectionLabel: View {
    let text: Text

    var body: some View {
        text
            .eyebrow(size: 10)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 10)
            .padding(.bottom, 5)
    }
}

/// One choice of the rail, as Bramy draws its side items: an icon or a severity dot, a title,
/// a count. Selected = the warm cream, the ink, and the terracotta marker on the rail's edge;
/// hovered = the paper.
struct RailRow: View {
    let title: Text
    var icon: String?
    var severity: Severity?
    var count: Int?
    /// A keyboard shortcut shown where the count goes ("⌘,").
    var shortcut: String?
    let isSelected: Bool
    var help: Text?
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if let severity {
                        SeverityDot(severity: severity, size: 7)
                    } else if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.ink : Color.inkSoft)
                    }
                }
                .frame(width: 16)
                title
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Color.ink : Color.inkSoft)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if let count {
                    Text(count, format: .number)
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.inkFaint)
                } else if let shortcut {
                    Text(verbatim: shortcut)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.inkFaint)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.card : (isHovered ? Color.page : .clear))
            }
            .overlay(alignment: .leading) {
                if isSelected { RailMarker() }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help ?? Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Bramy's selection marker: a short terracotta bar on the rail's very edge. Also marks the
/// selected log of a list (`CrashListView`), whose rows sit 10 pt inside their column as well.
struct RailMarker: View {
    var body: some View {
        UnevenRoundedRectangle(cornerRadii: .init(bottomTrailing: 2, topTrailing: 2), style: .continuous)
            .fill(Color.accent)
            .frame(width: 3, height: 18)
            // The rows sit 10 pt inside the rail: the marker touches its left edge.
            .offset(x: -10)
            .accessibilityHidden(true)
    }
}

/// "Other causes ›": folds the isolated and minor causes.
private struct RailDisclosure: View {
    let title: Text
    let count: Int
    @Binding var isExpanded: Bool
    @State private var isHovered = false

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.22)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.inkFaint)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 16)
                title
                    .font(.system(size: 13))
                    .foregroundStyle(Color.inkSoft)
                Spacer(minLength: 4)
                Text(count, format: .number)
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.inkFaint)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? Color.page : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityValue(isExpanded ? Text("Expanded", bundle: .module) : Text("Collapsed", bundle: .module))
    }
}

// MARK: - Device card

/// The plugged iPhone at the head of the rail: it opens the device page.
private struct DeviceRailCard: View {
    let device: DeviceReport
    let isSelected: Bool
    @State private var isHovered = false

    /// A bordered card like the page's panels: the name, the state under it, the moss dot
    /// while the Mac is trusted.
    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "iphone.gen3")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(isSelected ? Color.accent : Color.inkSoft)
                .frame(width: 32, height: 32)
                .background(Color.page, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: device.name ?? device.modelName ?? "iPhone")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                status
                    .font(.system(size: 11))
                    .foregroundStyle(Color.inkSoft)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            Circle()
                .fill(device.pairing == .paired ? Theme.healthy.color : Color.inkFaint)
                .frame(width: 6, height: 6)
                .shadow(color: device.pairing == .paired ? Theme.healthy.color : .clear, radius: 3)
                .accessibilityLabel(Text("Connected", bundle: .module))
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected || isHovered ? Color.card : Color.card.opacity(0.55))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.surfaceStroke, lineWidth: 1)
        }
        .overlay(alignment: .leading) {
            if isSelected { RailMarker() }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }

    /// "iPhone 15, iOS 26.3.1" once read; until then what the technician has to do.
    private var status: Text {
        switch device.pairing {
        case .paired, .checking:
            let line = [device.modelName, device.osVersion.map { "iOS \($0)" }].compactMap { $0 }.joined(separator: ", ")
            return line.isEmpty ? Text("Reading…", bundle: .module) : Text(verbatim: line)
        case .needsTrust: return Text("Waiting for Trust", bundle: .module)
        case .locked: return Text("iPhone locked", bundle: .module)
        case .failed: return Text("Does not answer", bundle: .module)
        }
    }
}

// MARK: - SessionHistoryRow

private struct SessionHistoryRow: View {
    let session: AnalysisSession
    let onTap: () -> Void
    var onLocate: ((URL) -> Void)? = nil
    var onDelete: (() -> Void)? = nil

    @State private var showLocatePicker = false
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(session.sourceLabel)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 6)
                        // "il y a 41 min", "à l'instant" — the abbreviated style wrote "-41 min", "+0 s".
                        Text(session.date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.inkFaint)
                            .lineLimit(1)
                    }
                    // The same dots as the causes: one severity, one colour, everywhere.
                    HStack(spacing: 10) {
                        if session.severityCounts.isEmpty {
                            Text(session.severitySummary)
                        }
                        ForEach(session.severityCounts, id: \.severity) { item in
                            HStack(spacing: 4) {
                                SeverityDot(severity: item.severity, size: 6)
                                Text(item.count, format: .number).monospacedDigit()
                            }
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Color.inkSoft)
                    .lineLimit(1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(session.severitySummary))
                    .help(Text(session.severitySummary))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isHovered ? Color.page : .clear)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .disabled(!session.isRestorable)
            .opacity(session.isRestorable ? 1.0 : 0.5)
            .help(session.isRestorable
                  ? Text("Click to reload this session", bundle: .module)
                  : Text("Folder not found — use Locate to point to it", bundle: .module))
            .contextMenu {
                if let onDelete {
                    Button(role: .destructive, action: onDelete) {
                        Text("Remove from history", bundle: .module)
                    }
                }
            }

            if !session.isRestorable {
                Button {
                    showLocatePicker = true
                } label: {
                    Label { Text("Locate folder…", bundle: .module) } icon: { Image(systemName: "folder.badge.questionmark") }
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accent)
                }
                .buttonStyle(.plain)
                .padding(.leading, 10)
                .fileImporter(isPresented: $showLocatePicker, allowedContentTypes: [.folder]) { result in
                    if case .success(let url) = result {
                        onLocate?(url)
                    }
                }
            }
        }
    }
}
