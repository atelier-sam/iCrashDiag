import SwiftUI

/// An analysis as the page shows it: the report and the figures read off it.
struct PhoneAnalysis {
    let report: AnalysisReport
    let overview: AnalysisOverview
}

/// The page of one iPhone, in panels (`PageGrammar.swift`): the plugged iPhone and its logs
/// together, or the logs of a folder alone. Read from top to bottom:
///
///   beside its live screen when plugged: the verdict of its logs (level, part to check, the
///   figures, the way to its logs) — or, until then, what stands in for it (Trust, reading,
///   not read) — and everything the cable reads, one panel per group;
///   then the cause and how often it happens, what to do, a second recurring hardware fault.
///
/// WHY one page for the iPhone and its diagnosis (Sam, 2026-11-23): « j'ai l'impression que
/// c'est toujours deux choses complètement différentes… les appareils et les diagnostics.
/// Alors que pour moi, c'est globalement la même chose… sur la même interface de base. Ensuite,
/// il suffit juste de cliquer sur la partie diagnostic pour aller voir. » The verdict's button
/// opens the logs (`LogBrowserView`), whose header leads back here.
///
/// WHY panels with borders: « il faut quand même avoir pas mal de panneaux et des bordures pour
/// bien voir les choses, car potentiellement on peut avoir beaucoup de choses ».
struct PhonePage<Screen: View>: View {
    @Environment(AppViewModel.self) private var viewModel
    /// The plugged iPhone, when the page is about it.
    let device: DeviceReport?
    /// The analysis of its logs, or of the folder; nil until read.
    let analysis: PhoneAnalysis?
    /// The live screen, drawn in the phone frame (`LiveScreenView` in the app).
    @ViewBuilder var screen: () -> Screen

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: title, subtitle: subtitle, status: status) {
                if analysis != nil { ExportMenu() }
            }
            ScrollView {
                PhonePageContent(device: device, analysis: analysis, screen: screen)
            }
        }
    }

    private var title: Text {
        if let device { return Text(verbatim: device.name ?? device.modelName ?? "iPhone") }
        if let analysis { return PhoneHeader.title(analysis.overview, source: viewModel.sourceLabel) }
        return Text(verbatim: "iPhone")
    }

    private var subtitle: Text? {
        if let device { return DevicePanels.subtitle(device) }
        return analysis.map { PhoneHeader.subtitle($0.overview) }
    }

    /// Where the iPhone stands: Trust awaited, its logs being read, their verdict.
    private var status: StatusChip? {
        if let device, let state = DevicePanels.pairingState(device.pairing) {
            return StatusChip(text: state.text, color: state.colour)
        }
        if let device, viewModel.isReadingLogs(of: device.udid) {
            return StatusChip(text: Text("Reading its logs…", bundle: .module), color: Color.inkFaint)
        }
        if let level = analysis?.report.overallVerdict.level {
            return StatusChip(text: Text(level.title, bundle: .module), color: level.color)
        }
        if device != nil {
            return StatusChip(text: Text("Read through the cable", bundle: .module), color: Theme.healthy.color)
        }
        return nil
    }
}

extension PhonePage where Screen == EmptyView {
    /// The page of a folder of logs: no iPhone plugged, no screen.
    init(analysis: PhoneAnalysis) {
        self.init(device: nil, analysis: analysis) { EmptyView() }
    }
}

/// The page's titles when no iPhone is plugged, also the logs browser's way back.
enum PhoneHeader {
    /// The iPhone the logs come from, else the folder.
    static func title(_ overview: AnalysisOverview, source: String?) -> Text {
        if let name = overview.primaryDevice ?? source { return Text(verbatim: name) }
        return Text("Synthesis", bundle: .module)
    }

    /// "iOS 26.3.1, 1–10 April 2026. 276 faults analysed in 369 files."
    static func subtitle(_ overview: AnalysisOverview) -> Text {
        let meta = [overview.iosVersion.map { "iOS \($0)" }, overview.period.map { PeriodText.long($0) }]
            .compactMap { $0 }
            .joined(separator: ", ")
        let lead = meta.isEmpty ? Text(verbatim: "") : Text(verbatim: "\(meta). ")
        return lead + Text("^[\(overview.faults) fault](inflect: true) analysed in ^[\(overview.filesRead) file](inflect: true).", bundle: .module)
    }
}

/// The page without its header and scroll view, so the capture bench can render it whole.
struct PhonePageContent<Screen: View>: View {
    @Environment(AppViewModel.self) private var viewModel
    let device: DeviceReport?
    let analysis: PhoneAnalysis?
    @ViewBuilder var screen: () -> Screen

    var body: some View {
        VStack(alignment: .leading, spacing: PageMetrics.gap) {
            HStack(alignment: .top, spacing: PageMetrics.margin) {
                if let device {
                    PhoneFrame(width: 236, aspectRatio: DevicePanels.screenAspect(productType: device.productType)) {
                        screen()
                    }
                }
                VStack(alignment: .leading, spacing: PageMetrics.gap) {
                    lead
                    if let device, device.pairing == .paired {
                        DevicePanels(report: device)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            // WHY below the iPhone and at full width: the cause, its frequency and the three
            // columns of what to do need the room; beside the phone they fell to one column.
            if let analysis, !isReading {
                SynthesisDetails(report: analysis.report, overview: analysis.overview)
            }
        }
        .padding(.horizontal, PageMetrics.margin)
        .padding(.top, 4)
        .padding(.bottom, PageMetrics.margin)
        .frame(maxWidth: 1180, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var isReading: Bool {
        device.map { viewModel.isReadingLogs(of: $0.udid) } ?? false
    }

    /// The first panel: Trust while the Mac is not trusted, then the reading of its logs, then
    /// their verdict — or the way to read them when they were not.
    @ViewBuilder
    private var lead: some View {
        if let device, device.pairing != .paired {
            PairingPanel(udid: device.udid, state: device.pairing)
        }
        if isReading {
            ReadingPanel()
        } else if let analysis {
            VerdictPanel(report: analysis.report, overview: analysis.overview)
        } else if let device, device.pairing == .paired {
            LogsPanel(udid: device.udid)
        }
    }
}

/// Below the verdict: the cause and how often, what to do, a second fault, the way to all logs.
private struct SynthesisDetails: View {
    let report: AnalysisReport
    let overview: AnalysisOverview
    @Environment(AppViewModel.self) private var viewModel

    var body: some View {
        VStack(alignment: .leading, spacing: PageMetrics.gap) {
            // The cause on the left, how often on the right. Without a spread of faults over
            // time (one day, no fault) the cause stands alone.
            // WHY a bounded frequency panel beside a cause: at equal halves, a strip of three
            // days left most of its panel empty (capture of 2026-11-23); the cause and its proof
            // are the longer read.
            let cause = CausePanel(report: report, overview: overview)
            if showsFrequency {
                HStack(alignment: .top, spacing: PageMetrics.gap) {
                    let frequency = FrequencyPanel(timeline: overview.timeline,
                                                   colour: overview.dominant?.severity.badgeColor ?? Color.inkFaint)
                    if overview.dominant != nil {
                        cause.frame(maxWidth: .infinity)
                        frequency.frame(minWidth: 260, idealWidth: 330, maxWidth: 380)
                    } else {
                        frequency.frame(maxWidth: .infinity)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } else if overview.dominant != nil {
                cause.frame(maxWidth: 520, alignment: .leading)
            }

            if let diagnosis = report.dominantDiagnosis {
                WhatToDo(diagnosis: diagnosis)
            }

            let others = Array(overview.significantCauses.dropFirst())
            if !others.isEmpty {
                Panel(title: Text("Also check", bundle: .module), systemImage: "exclamationmark.triangle",
                      tint: Theme.hardware.color) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(others.enumerated()), id: \.element.id) { index, cause in
                            if index > 0 { Hairline() }
                            AlsoCheckRow(cause: cause) { viewModel.show(.cause(cause.patternID)) }
                        }
                    }
                }
            }

            footer
        }
    }

    private var showsFrequency: Bool {
        overview.faults > 0 && overview.timeline.buckets.count > 1
    }

    /// One quiet line: what was left out of the page, and the way to it.
    private var footer: some View {
        HStack(alignment: .center, spacing: 12) {
            if overview.dominant != nil, overview.minorFaults > 0 {
                // WHY no "isolated or minor": the inflection engine gave up on the "or" and
                // wrote « 46 panne isolée ou mineure » (capture of 2026-11-23).
                Text("And ^[\(overview.minorFaults) minor fault](inflect: true), in the logs.", bundle: .module)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button { viewModel.show(.allLogs) } label: {
                Label { Text("All logs", bundle: .module) } icon: { Image(systemName: "list.bullet") }
            }
            .buttonStyle(HeaderButtonStyle())
        }
        .padding(.top, 4)
    }
}

// MARK: - The verdict

/// The answer first: the level in its colour, the part to check, the advice, the way to the
/// logs, then the figures. The page's "diagnosis part": its button opens the logs.
private struct VerdictPanel: View {
    let report: AnalysisReport
    let overview: AnalysisOverview
    @Environment(AppViewModel.self) private var viewModel

    private var level: VerdictLevel { report.overallVerdict.level }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 16) {
                IconTile(systemName: level.icon, color: level.color, size: 42)
                VStack(alignment: .leading, spacing: 5) {
                    Text(level.title, bundle: .module)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Color.ink)
                        .accessibilityAddTraits(.isHeader)
                    if let answer {
                        answer
                            .font(.system(size: 14.5))
                            .foregroundStyle(Color.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    Text(level.advice, bundle: .module)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                    openLogs
                        .padding(.top, 8)
                }
            }
            Hairline()
            ribbon
        }
        .surface(padding: 22)
    }

    /// The logs of the dominant cause, else every log; nothing when there is none to read.
    @ViewBuilder
    private var openLogs: some View {
        if let dominant = overview.dominant {
            Button { viewModel.show(.cause(dominant.patternID)) } label: {
                Text("Open ^[\(dominant.count) log](inflect: true)", bundle: .module)
            }
            .buttonStyle(PrimaryButtonStyle())
            .fixedSize()
        } else if overview.faults + overview.otherLogs > 0 {
            Button { viewModel.show(.allLogs) } label: {
                Text("See the logs", bundle: .module)
            }
            .buttonStyle(HeaderButtonStyle())
            .fixedSize()
        }
    }

    /// "Part to check: **Lightning flex cable**", or the cause when it names no part.
    private var answer: Text? {
        if let dominant = overview.dominant {
            return dominant.pointsAtHardware
                ? Text("Part to check: **\(dominant.component)**", bundle: .module)
                : Text(verbatim: dominant.shortTitle)
        }
        if overview.faults > 0 {
            return Text("No known cause for the ^[\(overview.faults) fault](inflect: true).", bundle: .module)
        }
        return nil
    }

    /// Faults, restarts, days, confidence; and on the right, when the last fault happened (is
    /// it still going on?).
    private var ribbon: some View {
        Ribbon {
            RibbonFigure(value: overview.faults.formatted(), label: Text("Faults", bundle: .module))
            RibbonRule()
            RibbonFigure(value: overview.reboots.formatted(), label: Text("Restarts", bundle: .module))
            let days = overview.periodDays()
            if days > 0 {
                RibbonRule()
                RibbonFigure(value: days.formatted(), label: Text("Days", bundle: .module))
            }
            if level != .clear {
                RibbonRule()
                RibbonFigure(value: "\(report.overallVerdict.confidence)", unit: Text(verbatim: "%"),
                             label: Text("Confidence", bundle: .module))
            }
        } side: {
            if let last = overview.period?.end {
                RibbonRemark(
                    label: overview.faults > 0 ? Text("Last fault", bundle: .module) : Text("Last log", bundle: .module),
                    text: Text(last, format: .dateTime.day().month(.wide).year().hour().minute()))
            }
        }
    }
}

// MARK: - The cause

/// The dominant cause: its name, its proof, the share of faults it explains. Only built when
/// there is a dominant cause. WHY no button here: the verdict above carries the way to its
/// logs; two "Open 12 logs" a few lines apart read as two different things.
private struct CausePanel: View {
    let report: AnalysisReport
    let overview: AnalysisOverview

    var body: some View {
        if let dominant = overview.dominant {
            Panel(title: Text("Cause", bundle: .module), systemImage: "scope",
                  tint: dominant.severity.badgeColor) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: dominant.shortTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .help(dominant.title)
                    if let proof = Self.strongestEvidence(overview.evidence) {
                        proofText(proof, of: dominant.count)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.inkSoft)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 6)
                    }
                    Spacer(minLength: 16)
                    share(dominant.count, colour: dominant.severity.badgeColor)
                }
                .frame(maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    /// "Explains 237 of the 276 faults" over a thin bar.
    private func share(_ count: Int, colour: Color) -> some View {
        let total = max(overview.faults, 1)
        let fraction = min(1, Double(count) / Double(total))
        return VStack(alignment: .leading, spacing: 7) {
            Text("Explains \(count) of the ^[\(overview.faults) fault](inflect: true)", bundle: .module)
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color.inkSoft)
            Capsule()
                .fill(Color.well)
                .frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(colour).frame(width: max(4, proxy.size.width * fraction))
                    }
                }
                .accessibilityHidden(true)
        }
    }

    /// A missing sensor or a silent service names the part; a panic line only describes.
    static func strongestEvidence(_ evidence: [AnalysisOverview.Evidence]) -> AnalysisOverview.Evidence? {
        evidence.first { $0.kind == .missingSensor }
            ?? evidence.first { $0.kind == .silentService }
            ?? evidence.first { $0.kind == .panicLine }
    }

    /// "Sensor **TG0B** missing in 3 of the 4 logs". WHY two halves: with one log the sentence
    /// read « … dans 1 des 1 journal »; the place now says « dans son journal » or « dans chacun
    /// de ses journaux » when the proof is in all of them.
    private func proofText(_ e: AnalysisOverview.Evidence, of total: Int) -> Text {
        let what: Text = switch e.kind {
        case .missingSensor: Text("Sensor **\(e.text)** missing", bundle: .module)
        case .silentService: Text("**\(e.text)** silent", bundle: .module)
        case .panicLine: Text("“\(e.text)”", bundle: .module)
        }
        let place: Text = if total <= 1 {
            Text("in its log", bundle: .module)
        } else if e.count >= total {
            Text("in each of its logs", bundle: .module)
        } else {
            Text("in \(e.count) of the ^[\(total) log](inflect: true)", bundle: .module)
        }
        return what + Text(verbatim: " ") + place
    }
}

// MARK: - What to do

/// Probabilities, repair and checks of the dominant cause, as three columns of one panel. In
/// the free version only when a log of that cause is open — the same rule as its detail pane.
private struct WhatToDo: View {
    let diagnosis: Diagnosis
    @Environment(AppViewModel.self) private var viewModel

    var body: some View {
        let readable = viewModel.crashLogs.contains {
            $0.diagnosis?.patternID == diagnosis.patternID && !viewModel.isLocked($0)
        }
        Panel(title: Text("What to do", bundle: .module), systemImage: "wrench.and.screwdriver") {
            if readable {
              VStack(alignment: .leading, spacing: 14) {
                // What the verdict rests on, before what to do about it.
                VerdictProof(diagnosis: diagnosis)
                // Read left to right: what is likely, what to do, how to verify.
                // idealWidth: ViewThatFits compares IDEAL widths, and a step's unwrapped line is
                // 400 pt — without it three columns never "fit", even in a wide window.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 28) {
                        probabilities.frame(minWidth: 200, idealWidth: 220, maxWidth: .infinity, alignment: .leading)
                        repair.frame(minWidth: 230, idealWidth: 260, maxWidth: .infinity, alignment: .leading)
                        checks.frame(minWidth: 230, idealWidth: 260, maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(alignment: .top, spacing: 28) {
                        probabilities.frame(minWidth: 200, idealWidth: 220, maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 22) {
                            repair
                            checks
                        }
                        .frame(minWidth: 260, idealWidth: 290, maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 22) {
                        probabilities
                        repair
                        checks
                    }
                }
              }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "lock")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.inkFaint)
                    Text("The repair steps show once a log of this cause is open. Pro opens every log.", bundle: .module)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button { viewModel.showLicenseGate = true } label: { Text("Go Pro", bundle: .module) }
                        .buttonStyle(PrimaryButtonStyle())
                }
            }
        }
    }

    @ViewBuilder
    private var probabilities: some View {
        if !diagnosis.probabilities.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                BlockTitle(Text("Likely causes", bundle: .module))
                ProbabilityList(probabilities: diagnosis.probabilities, severity: diagnosis.severity)
            }
        }
    }

    @ViewBuilder
    private var repair: some View {
        if !diagnosis.repairSteps.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                BlockTitle(Text("Repair", bundle: .module))
                StepList(steps: diagnosis.numberedSteps, numbered: true)
            }
        }
    }

    @ViewBuilder
    private var checks: some View {
        if !diagnosis.testProcedure.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                BlockTitle(Text("Check after repair", bundle: .module))
                StepList(steps: diagnosis.testProcedure, numbered: false)
            }
        }
    }
}

// MARK: - Frequency

/// Faults per day (week, month) as a strip of cells: one cell per period, four tones of the
/// cause's colour, the empty days in the well's cream so a gap shows. The first and last dates
/// under it, the peak said in a sentence.
private struct FrequencyPanel: View {
    let timeline: FaultTimeline
    let colour: Color

    /// Widest cell and gap: a short period does not stretch into a few huge blocks.
    private static let cell: CGFloat = 22
    private static let gap: CGFloat = 3

    var body: some View {
        let peak = max(timeline.peak, 1)
        Panel(title: title, systemImage: "calendar") {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: Self.gap) {
                        ForEach(timeline.buckets) { bucket in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(tone(bucket, peak: peak))
                                .frame(maxWidth: .infinity)
                                .help(cellHelp(bucket))
                        }
                    }
                    .frame(height: 34)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(title)
                    .accessibilityValue(peakText ?? "")

                    if let first = timeline.buckets.first, let last = timeline.buckets.last {
                        // A short strip has no room for two dates at its ends: one span under it.
                        if timeline.buckets.count < 12 {
                            Text(verbatim: PeriodText.short(from: first.start, to: last.start))
                                .fixedSize()
                        } else {
                            HStack {
                                Text(first.start, format: axisFormat)
                                Spacer()
                                Text(last.start, format: axisFormat)
                            }
                        }
                    }
                }
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Color.inkFaint)
                .frame(maxWidth: CGFloat(timeline.buckets.count) * (Self.cell + Self.gap) - Self.gap,
                       alignment: .leading)

                if let peakText {
                    Text(verbatim: peakText)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Four steps, never a continuous gradient; the faults of other causes in the faint ink.
    private func tone(_ bucket: FaultTimeline.Bucket, peak: Int) -> Color {
        guard bucket.total > 0 else { return Color.well }
        let share = Double(bucket.total) / Double(peak)
        let step = share > 0.75 ? 1.0 : share > 0.5 ? 0.72 : share > 0.25 ? 0.5 : 0.3
        return (bucket.main > 0 ? colour : Color.inkFaint).opacity(step)
    }

    private func cellHelp(_ bucket: FaultTimeline.Bucket) -> String {
        let date = bucket.start.formatted(timeline.unit == .month
            ? .dateTime.month(.wide).year()
            : .dateTime.day().month(.wide))
        return "\(date): \(bucket.total)"
    }

    private var title: Text {
        switch timeline.unit {
        case .day: Text("Faults per day", bundle: .module)
        case .week: Text("Faults per week", bundle: .module)
        case .month: Text("Faults per month", bundle: .module)
        }
    }

    private var axisFormat: Date.FormatStyle {
        switch timeline.unit {
        case .day, .week: .dateTime.day().month(.abbreviated)
        case .month: .dateTime.month(.abbreviated).year(.twoDigits)
        }
    }

    private var peakText: String? {
        guard let peak = timeline.buckets.max(by: { $0.total < $1.total }), peak.total > 0 else { return nil }
        let date = peak.start.formatted(timeline.unit == .month
            ? .dateTime.month(.wide).year()
            : .dateTime.day().month(.wide))
        // NSLocalizedString: the key is taken verbatim (a String(localized:) literal escapes "%").
        let format = timeline.unit == .day
            ? NSLocalizedString("Peak: %lld faults on %@", bundle: .main, comment: "Chart peak, per day")
            : NSLocalizedString("Peak: %lld faults, from %@", bundle: .main, comment: "Chart peak, per week or month")
        return String(format: format, peak.total, date)
    }
}

// MARK: - A second fault

/// A second recurring hardware cause: one row of the "Also check" panel, opens its logs.
private struct AlsoCheckRow: View {
    let cause: AnalysisOverview.Cause
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                SeverityDot(severity: cause.severity, size: 8)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: cause.shortTitle)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                    Text("Part to check: **\(cause.component)**", bundle: .module)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.inkSoft)
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 3) {
                    Text("^[\(cause.count) log](inflect: true)", bundle: .module)
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.ink)
                    Text(verbatim: PeriodText.short(from: cause.first, to: cause.last))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.inkFaint)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(hovering ? Color.inkSoft : Color.inkFaint)
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 8)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovering ? Color.well.opacity(0.5) : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(cause.title)
    }
}

// MARK: - Dates

/// Period texts of the synthesis, in the interface's language.
enum PeriodText {
    /// "1–10 April 2026", or one date when the period fits in a day.
    static func long(_ period: DateInterval, calendar: Calendar = .current) -> String {
        if calendar.isDate(period.start, inSameDayAs: period.end) {
            return period.start.formatted(.dateTime.day().month(.wide).year())
        }
        return (period.start..<period.end).formatted(.interval.day().month(.wide).year())
    }

    /// "6 Apr" or "1 → 10 Apr" or "28 Mar → 2 Apr", for short lists.
    static func short(from first: Date, to last: Date, calendar: Calendar = .current) -> String {
        let dayMonth = Date.FormatStyle.dateTime.day().month(.abbreviated)
        if calendar.isDate(first, inSameDayAs: last) { return first.formatted(dayMonth) }
        let sameMonth = calendar.isDate(first, equalTo: last, toGranularity: .month)
        let start = sameMonth ? first.formatted(.dateTime.day()) : first.formatted(dayMonth)
        return "\(start) → \(last.formatted(dayMonth))"
    }
}
