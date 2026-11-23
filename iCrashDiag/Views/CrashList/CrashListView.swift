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

    var body: some View {
        let logs = viewModel.scopedLogs
        let days = LogDay.group(logs)
        // The order on screen, which the arrow keys follow.
        let ordered = days.flatMap(\.logs)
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
                    ForEach(days) { day in
                        Section {
                            ForEach(day.logs) { log in
                                LogRow(log: log,
                                       isSelected: viewModel.selectedCrashID == log.id,
                                       showsCause: showsCause,
                                       isLocked: viewModel.isLocked(log)) {
                                    isFocused = true
                                    viewModel.select(log)
                                }
                                .id(log.id)
                            }
                        } header: {
                            DayHeader(day: day.day, count: day.logs.count)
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
    let isLocked: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            CrashRowView(crash: log, showsCause: showsCause, isLocked: isLocked)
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
