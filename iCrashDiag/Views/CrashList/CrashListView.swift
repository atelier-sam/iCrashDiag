import SwiftUI

/// Any scope but the synthesis: its logs grouped by day on the left, the selected log on the right.
struct LogBrowserView: View {
    @Environment(AppViewModel.self) private var viewModel

    var body: some View {
        @Bindable var viewModel = viewModel
        HSplitView {
            CrashListView()
                .frame(minWidth: 300, idealWidth: 372, maxWidth: 520)
            Group {
                if let crash = viewModel.selectedCrash, !viewModel.isLocked(crash) {
                    CrashDetailView(crash: crash)
                        .id(crash.id)
                } else {
                    ContentUnavailableView {
                        Label { Text("Choose a log", bundle: .module) } icon: { Image(systemName: "doc.text.magnifyingglass") }
                    } description: {
                        Text("Each line says what happened; its detail shows what the log says and what to do.", bundle: .module)
                    }
                    .foregroundStyle(Color.inkSoft)
                }
            }
            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.page)
        }
        // The search field and the order live in the page header (`ContentView.header`): the
        // hidden title bar has no toolbar to hold them.
    }
}

/// The logs of the current scope, one section per day.
///
/// WHY not a `List`: its selection is the system's (a grey or blue band), the one surface left
/// that did not look like the rail beside it (Sam, 2026-11-23: « que ça puisse avoir le même
/// design »). The rows here are selected as the rail's: the warm cream and the terracotta
/// marker. What `List` gave and is kept: the ↑ ↓ keys, the selection trait, scrolling to the
/// selected row.
struct CrashListView: View {
    @Environment(AppViewModel.self) private var viewModel
    @FocusState private var isFocused: Bool
    /// Every log by date instead of one row per cause: there, never put forward (Sam,
    /// 2026-12-02: « il devrait y avoir un mode où on peut les voir, mais pas mis en valeur »).
    @State private var byDate = false
    /// The groups unfolded to their logs.
    @State private var unfolded: Set<String> = []

    var body: some View {
        let logs = viewModel.scopedLogs
        let days = byDate ? LogDay.group(logs) : []
        let groups = byDate ? [] : LogGroup.group(logs)
        // The order on screen, which the arrow keys follow: a folded group is its one row.
        let ordered = byDate
            ? days.flatMap(\.logs)
            : groups.flatMap { unfolded.contains($0.id) || $0.count == 1 ? $0.logs : [representative(of: $0)] }
        let lockedHere = logs.count(where: viewModel.isLocked)
        let showsCause: Bool = {
            if case .cause = viewModel.scope { return false }
            return true
        }()

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1, pinnedViews: [.sectionHeaders]) {
                    if lockedHere > 0 {
                        LockedLogsBanner(lockedCount: lockedHere) { viewModel.showLicenseGate = true }
                            .padding(.bottom, 6)
                    }
                    if !logs.isEmpty {
                        ListModeSwitch(byDate: $byDate, groups: groups.count, logs: logs.count)
                    }
                    if byDate {
                        ForEach(days) { day in
                            Section {
                                ForEach(day.logs) { log in
                                    logRow(log, showsCause: showsCause)
                                }
                            } header: {
                                DayHeader(day: day.day, count: day.logs.count)
                            }
                        }
                    } else {
                        ForEach(groups) { group in
                            if group.count == 1, let log = group.latest {
                                logRow(log, showsCause: showsCause, showsDate: true)
                            } else {
                                groupRows(group, showsCause: showsCause)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 18)
            }
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(.downArrow) { move(1, in: ordered, proxy: proxy) }
            .onKeyPress(.upArrow) { move(-1, in: ordered, proxy: proxy) }
        }
        .background(Color.page)
        .overlay {
            if logs.isEmpty {
                if viewModel.searchText.isEmpty {
                    ContentUnavailableView {
                        Label { Text("No log here", bundle: .module) } icon: { Image(systemName: "tray") }
                    }
                    .foregroundStyle(Color.inkSoft)
                } else {
                    ContentUnavailableView.search(text: viewModel.searchText)
                }
            }
        }
    }

    private func logRow(_ log: CrashLog, showsCause: Bool, showsDate: Bool = false) -> some View {
        LogRow(log: log,
               isSelected: viewModel.selectedCrashID == log.id,
               showsCause: showsCause,
               showsDate: showsDate,
               isLocked: viewModel.isLocked(log)) {
            isFocused = true
            viewModel.select(log)
        }
        .id(log.id)
    }

    /// A group's row, then its logs when unfolded (indented, each with its date).
    @ViewBuilder
    private func groupRows(_ group: LogGroup, showsCause: Bool) -> some View {
        let isUnfolded = unfolded.contains(group.id)
        let shown = representative(of: group)
        GroupRow(group: group,
                 showsCause: showsCause,
                 isUnfolded: isUnfolded,
                 isSelected: !isUnfolded && group.logs.contains { $0.id == viewModel.selectedCrashID },
                 onSelect: {
                     isFocused = true
                     viewModel.select(shown)
                 },
                 onToggle: {
                     if isUnfolded { unfolded.remove(group.id) } else { unfolded.insert(group.id) }
                 })
        // Folded, the row stands for its log: the arrow keys scroll to it by the log's id.
        .id(isUnfolded ? AnyHashable("group-\(group.id)") : AnyHashable(shown.id))
        if isUnfolded {
            ForEach(group.logs) { log in
                logRow(log, showsCause: showsCause, showsDate: true)
                    .padding(.leading, 18)
            }
        }
    }

    /// The log a folded group opens: its most recent one the free version can show.
    private func representative(of group: LogGroup) -> CrashLog {
        // `LogGroup.group` never makes an empty group.
        group.logs.first { !viewModel.isLocked($0) } ?? group.logs[0]
    }

    /// The next or previous row. A locked row opens the Pro offer and keeps the selection where
    /// it was (`AppViewModel.select`), as clicking it does.
    private func move(_ step: Int, in ordered: [CrashLog], proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !ordered.isEmpty else { return .ignored }
        let current = ordered.firstIndex { $0.id == viewModel.selectedCrashID }
        let next = current.map { min(max($0 + step, 0), ordered.count - 1) } ?? 0
        let log = ordered[next]
        viewModel.select(log)
        proxy.scrollTo(log.id)
        return .handled
    }
}

// MARK: - Rows

/// One selectable row, drawn as the rail's: the warm cream when selected, the terracotta marker
/// on the column's edge, the paper's cream on hover.
private struct LogRow: View {
    let log: CrashLog
    let isSelected: Bool
    let showsCause: Bool
    var showsDate = false
    let isLocked: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            CrashRowView(crash: log, showsCause: showsCause, isLocked: isLocked, showsDate: showsDate)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isSelected ? Color.card : (hovering ? Color.card.opacity(0.5) : .clear))
                }
                .overlay(alignment: .leading) {
                    if isSelected { RailMarker() }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Logs that say the same thing, in one row: the chevron unfolds them, the row opens the most
/// recent. "Bobine de recharge sans fil · SMC S.sensor array [1] = 0x200000 · 29 → 1 déc. · 250".
private struct GroupRow: View {
    let group: LogGroup
    let showsCause: Bool
    let isUnfolded: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onToggle: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button(action: onToggle) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.inkSoft)
                    .rotationEffect(.degrees(isUnfolded ? 90 : 0))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isUnfolded ? Text("Fold these logs", bundle: .module)
                                           : Text("Show each of these logs", bundle: .module))

            Button(action: onSelect) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            if let severity = severity { SeverityDot(severity: severity, size: 7) }
                            Text(verbatim: title)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.ink)
                                .lineLimit(1)
                        }
                        Text(verbatim: subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.inkFaint)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    if group.restarts > 0 {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.inkFaint)
                            .help(Text("The iPhone restarted", bundle: .module))
                            .accessibilityLabel(Text("The iPhone restarted", bundle: .module))
                    }
                    Text(group.count, format: .number)
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.ink)
                }
                .padding(.vertical, 7)
                .padding(.trailing, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 2)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.card : (hovering ? Color.card.opacity(0.5) : .clear))
        }
        .overlay(alignment: .leading) {
            if isSelected { RailMarker() }
        }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var sample: CrashLog? { group.latest }

    /// What the logs share. In a cause's own list the cause is the page's title: the row names
    /// the decoded line instead.
    private var title: String {
        guard let sample else { return "" }
        if showsCause, sample.countsAsFault, let diagnosis = sample.diagnosis { return diagnosis.shortTitle }
        let detail = Self.detail(of: sample)
        return detail.isEmpty ? sample.category.label : detail
    }

    /// The decoded line (when not already the title), then the period.
    private var subtitle: String {
        guard let sample, let first = group.first, let last = group.last else { return "" }
        let period = PeriodText.short(from: first, to: last)
        let detail = Self.detail(of: sample)
        let lead = title == detail ? sample.category.label : detail
        return lead.isEmpty ? period : "\(lead), \(period)"
    }

    private var severity: Severity? {
        guard showsCause, let sample, sample.countsAsFault else { return nil }
        return sample.diagnosis?.severity
    }

    static func detail(of log: CrashLog) -> String {
        if let evidence = log.diagnosis?.evidence, !evidence.isEmpty { return evidence.joined(separator: ", ") }
        return LogSummary.detail(for: log)
    }
}

/// "12 causes · See each log by date": the way to the plain list, kept quiet.
private struct ListModeSwitch: View {
    @Binding var byDate: Bool
    let groups: Int
    let logs: Int

    var body: some View {
        HStack(spacing: 6) {
            if byDate {
                Text("^[\(logs) log](inflect: true), by date", bundle: .module)
            } else {
                Text("^[\(logs) log](inflect: true) in ^[\(groups) group](inflect: true)", bundle: .module)
            }
            Spacer(minLength: 6)
            Button {
                byDate.toggle()
            } label: {
                byDate ? Text("Group by cause", bundle: .module) : Text("Each log by date", bundle: .module)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.inkSoft)
            .underline()
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Color.inkFaint)
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

/// "MERCREDI 13 NOVEMBRE 2024 ··· 4": the day in Bramy's spaced capitals, pinned while its
/// logs scroll under it.
private struct DayHeader: View {
    let day: Date
    let count: Int

    var body: some View {
        HStack {
            Text(day, format: .dateTime.weekday(.wide).day().month(.wide).year())
                .eyebrow()
            Spacer()
            Text(count, format: .number)
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color.inkFaint)
        }
        .padding(.horizontal, 10)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .background(Color.page)
    }
}

// MARK: - Locked logs banner

private struct LockedLogsBanner: View {
    let lockedCount: Int
    let onUpgrade: () -> Void

    var body: some View {
        Button(action: onUpgrade) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("^[\(lockedCount) log](inflect: true) locked", bundle: .module)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.ink)
                    Text("The free version opens the 10 most recent. The verdict counts them all.", bundle: .module)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Text("Go Pro", bundle: .module)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.accent)
            }
            .surface(padding: 12, radius: 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
    }
}
