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
    @State private var showsOutside = false
    @State private var showsErrors = false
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
                // The phones: the plugged iPhone, the open one (unfolded under its card), then the
                // others of the history, each one click away. WHY this shape: every analysis used
                // to take the whole rail, and going back to another phone meant finding it in a
                // short history at the bottom (Sam, 2026-12-01).
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        deviceSection
                        if let overview = viewModel.overview {
                            if !viewModel.analysisIsOfPluggedDevice {
                                sessionCard(overview)
                            }
                            analysisRows(overview)
                                .padding(.leading, 12)
                        }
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
            guard let overview = viewModel.overview else { return }
            switch scope {
            case .unexplained:
                if overview.unexplainedRestarts > 0 { showsMinorCauses = true } else { showsErrors = true }
            case .cause(let id) where overview.foldedRestartCauses.contains(where: { $0.patternID == id }):
                showsMinorCauses = true
            case .cause(let id) where overview.errorCauses.contains(where: { $0.patternID == id }):
                showsErrors = true
            case .otherLogs, .telemetry:
                showsOutside = true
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
        } else if !viewModel.usbAvailable {
            // WHY only this error and no "Plug in an iPhone" hint: an icon and a line of text in
            // the rail read as a row nobody could click (Sam, 01/12: « plein de choses qui ne
            // sont pas cliquables »); the welcome page already says how to plug one in.
            Text("USB tools are missing from this copy of the app: reinstall iCrashDiag.", bundle: .module)
                .font(.system(size: 12))
                .foregroundStyle(Theme.hardware.color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
        }
    }

    /// The folder's own card, like the plugged iPhone's: the device and the dates its logs cover,
    /// never the folder's internal name ("53E56ABE-…"). It opens the synthesis.
    private func sessionCard(_ overview: AnalysisOverview) -> some View {
        let isSelected = isSelected(.synthesis)
        return Button {
            viewModel.show(.synthesis)
            hasKeyboardFocus = true
        } label: {
            RailCard(icon: "iphone.gen3",
                     title: overview.primaryDevice ?? viewModel.sourceLabel ?? uiString("Analysis"),
                     subtitle: Self.sessionSubtitle(overview),
                     isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// "29 Nov – 1 Dec, 250 restarts": what the logs cover, in the rail's width.
    static func sessionSubtitle(_ overview: AnalysisOverview) -> Text {
        let count: Text = if overview.reboots > 0 {
            RestartCount.text(overview.reboots)
        } else if overview.errors > 0 {
            Text("^[\(overview.errors) error](inflect: true)", bundle: .module)
        } else {
            Text("No fault", bundle: .module)
        }
        guard let period = overview.period else { return count }
        return Text(verbatim: PeriodText.short(from: period.start, to: period.end) + ", ") + count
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
        let scopes = overview.railScopes(showsMinorCauses: showsMinorCauses, showsErrors: showsErrors,
                                         showsOutside: showsOutside)
        guard !scopes.isEmpty else { return .ignored }
        let current = viewModel.page == .analysis ? scopes.firstIndex(of: viewModel.scope) : nil
        let next = current.map { min(max($0 + delta, 0), scopes.count - 1) } ?? 0
        if next != current { viewModel.show(scopes[next]) }
        return .handled
    }

    /// What the open phone's logs hold, under its card (the card is the synthesis): all its
    /// logs, its restarts, then its errors and the logs outside the verdict, folded.
    private func analysisRows(_ overview: AnalysisOverview) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            row(.allLogs, title: Text("All logs", bundle: .module), icon: "list.bullet",
                count: overview.faults + overview.otherLogs)
            restartSection(overview)
            errorSection(overview)
            outsideSection(overview)
        }
    }

    /// The restarts: the faults the customer lives. Their main causes in plain sight, the rest
    /// folded under "Other causes". WHY restarts and not every fault: « 321 pannes » for 250
    /// restarts and 71 app errors read as a ravaged phone (Sam, 2026-12-01).
    @ViewBuilder
    private func restartSection(_ overview: AnalysisOverview) -> some View {
        if overview.reboots > 0 {
            VStack(alignment: .leading, spacing: 2) {
                RailSectionLabel(text: RestartCount.text(overview.reboots))
                ForEach(overview.shownRestartCauses) { cause in causeRow(cause) }
                if overview.foldedRestarts > 0 {
                    RailDisclosure(title: Text("Other causes", bundle: .module),
                                   count: overview.foldedRestarts,
                                   isExpanded: $showsMinorCauses)
                    if showsMinorCauses {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(overview.foldedRestartCauses) { cause in causeRow(cause) }
                            if overview.unexplainedRestarts > 0 { unexplainedRow(overview) }
                        }
                        .padding(.leading, 12)
                    }
                }
            }
        }
    }

    /// The errors that did not restart the iPhone: folded, still one click away. With no
    /// restart at all they are the whole story, so they show under a label of their own.
    @ViewBuilder
    private func errorSection(_ overview: AnalysisOverview) -> some View {
        if overview.errors > 0 {
            VStack(alignment: .leading, spacing: 2) {
                if overview.reboots == 0 {
                    RailSectionLabel(text: Text("^[\(overview.errors) error](inflect: true), no restart", bundle: .module))
                    errorRows(overview)
                } else {
                    RailDisclosure(title: Text("Errors without restart", bundle: .module),
                                   count: overview.errors, isExpanded: $showsErrors)
                    if showsErrors {
                        errorRows(overview).padding(.leading, 12)
                    }
                }
            }
        }
    }

    private func errorRows(_ overview: AnalysisOverview) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(overview.errorCauses) { cause in causeRow(cause) }
            if overview.unexplainedRestarts == 0 { unexplainedRow(overview) }
        }
    }

    private func causeRow(_ cause: AnalysisOverview.Cause) -> some View {
        row(.cause(cause.patternID), title: Text(verbatim: cause.shortTitle), severity: cause.severity,
            count: cause.count, help: Text(verbatim: cause.title))
    }

    /// Every unexplained log is one list (`.unexplained`): its row sits with the restarts when
    /// some restart is unexplained, else with the errors, never twice.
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
                // Folded: logs the verdict does not judge are noise until asked for.
                RailDisclosure(title: Text("Outside the verdict", bundle: .module),
                               count: overview.otherLogs + overview.telemetry,
                               isExpanded: $showsOutside)
                if showsOutside {
                    outsideRows(overview)
                        .padding(.leading, 12)
                }
            }
        }
    }

    @ViewBuilder
    private func outsideRows(_ overview: AnalysisOverview) -> some View {
        VStack(alignment: .leading, spacing: 2) {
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

    /// The other phones of the history (the open one is unfolded above, not repeated here).
    @ViewBuilder
    private var historySection: some View {
        let others = viewModel.sessionHistory.filter { $0.id != viewModel.currentSessionID }
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                RailSectionLabel(text: viewModel.overview == nil && viewModel.deviceReport == nil
                                 ? Text("Phones", bundle: .module) : Text("Other phones", bundle: .module))
                ForEach(others.prefix(15)) { session in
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

    /// The rail foot: Settings with its shortcut, then the licence. WHY no "Free version" card
    /// any more: the logs list already says which logs are held back and how to open them; a
    /// second invitation on the same screen was one more thing to read.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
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

    /// "Pro" once licensed, else the way to the licence.
    @ViewBuilder
    private var licenceRow: some View {
        if viewModel.licenseService.isPro {
            RailRow(title: Text("Pro", bundle: .module), icon: "checkmark.seal",
                    isSelected: false, help: Text("Licence", bundle: .module)) {
                viewModel.showLicenseGate = true
            }
        } else {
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
    func railScopes(showsMinorCauses: Bool, showsErrors: Bool = false, showsOutside: Bool = false) -> [AnalysisScope] {
        var scopes: [AnalysisScope] = [.synthesis, .allLogs]
        if reboots > 0 {
            scopes += shownRestartCauses.map { .cause($0.patternID) }
            if foldedRestarts > 0, showsMinorCauses {
                scopes += foldedRestartCauses.map { .cause($0.patternID) }
                if unexplainedRestarts > 0, unexplainedFaults > 0 { scopes.append(.unexplained) }
            }
        }
        // With no restart the errors are the whole story: drawn unfolded.
        if errors > 0, showsErrors || reboots == 0 {
            scopes += errorCauses.map { .cause($0.patternID) }
            if unexplainedRestarts == 0, unexplainedFaults > 0 { scopes.append(.unexplained) }
        }
        if showsOutside {
            if otherLogs > 0 { scopes.append(.otherLogs) }
            if telemetry > 0 { scopes.append(.telemetry) }
        }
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
                    // Two lines: a part's name (« Bobine de recharge sans fil (vitre arrière) »)
                    // cut to « Wireless charge coi… » said nothing.
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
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

    /// The name, the state under it, the moss dot while the Mac is trusted.
    var body: some View {
        RailCard(icon: "iphone.gen3", title: device.name ?? device.modelName ?? "iPhone",
                 subtitle: status, isSelected: isSelected) {
            Circle()
                .fill(device.pairing == .paired ? Theme.healthy.color : Color.inkFaint)
                .frame(width: 6, height: 6)
                .shadow(color: device.pairing == .paired ? Theme.healthy.color : .clear, radius: 3)
                .accessibilityLabel(Text("Connected", bundle: .module))
        }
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

/// A card at the head of the rail (the plugged iPhone, an opened folder): bordered like the
/// page's panels, an icon tile, a title and a line under it. It is the synthesis' own row.
private struct RailCard<Trailing: View>: View {
    let icon: String
    let title: String
    let subtitle: Text
    let isSelected: Bool
    @ViewBuilder var trailing: () -> Trailing
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(isSelected ? Color.accent : Color.inkSoft)
                .frame(width: 32, height: 32)
                .background(Color.page, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                subtitle
                    .font(.system(size: 11))
                    .foregroundStyle(Color.inkSoft)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 2)
            trailing()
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
}

extension RailCard where Trailing == EmptyView {
    init(icon: String, title: String, subtitle: Text, isSelected: Bool) {
        self.init(icon: icon, title: title, subtitle: subtitle, isSelected: isSelected) { EmptyView() }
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
                // A phone: its name (never the folder's internal name when the device is known),
                // its model, when it was read. WHY no severity dots: three coloured numbers per
                // row looked like controls and said nothing a technician could act on.
                HStack(spacing: 10) {
                    Image(systemName: "iphone.gen3")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.inkSoft)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: session.deviceName ?? session.deviceModel ?? session.sourceLabel)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        HStack(spacing: 4) {
                            if session.deviceName != nil, let model = session.deviceModel {
                                Text(verbatim: model + ",")
                            }
                            // "il y a 41 min", "à l'instant" — the abbreviated style wrote "-41 min", "+0 s".
                            Text(session.date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(Color.inkFaint)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 0)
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
