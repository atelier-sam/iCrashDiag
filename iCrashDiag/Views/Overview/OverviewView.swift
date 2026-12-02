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

/// "1 restart" / "250 restarts". WHY not `^[…](inflect: true)`: the inflection engine left
/// « redémarrage » singular (« 250 redémarrage », capture of 2026-12-01) while it plurals
/// « erreur »; both forms are written out instead.
enum RestartCount {
    static func text(_ n: Int) -> Text {
        n == 1 ? Text("1 restart", bundle: .module) : Text("\(n) restarts", bundle: .module)
    }
}

/// The page's titles when no iPhone is plugged, also the logs browser's way back.
enum PhoneHeader {
    /// The iPhone the logs come from, else the folder.
    static func title(_ overview: AnalysisOverview, source: String?) -> Text {
        if let name = overview.primaryDevice ?? source { return Text(verbatim: name) }
        return Text("Synthesis", bundle: .module)
    }

    /// "iOS 18.6.2, 29 November – 1 December 2026. 250 restarts and 71 errors, in 376 files."
    /// WHY restarts and errors apart: « 321 faults » counted app errors as breakdowns.
    static func subtitle(_ overview: AnalysisOverview) -> Text {
        let meta = [overview.iosVersion.map { "iOS \($0)" }, overview.period.map { PeriodText.long($0) }]
            .compactMap { $0 }
            .joined(separator: ", ")
        let lead = meta.isEmpty ? Text(verbatim: "") : Text(verbatim: "\(meta). ")
        let files = overview.filesRead
        let counts: Text = switch (overview.reboots > 0, overview.errors > 0) {
        case (true, true):
            RestartCount.text(overview.reboots)
                + Text(" and ^[\(overview.errors) error](inflect: true), in ^[\(files) file](inflect: true).", bundle: .module)
        case (true, false):
            RestartCount.text(overview.reboots) + Text(", in ^[\(files) file](inflect: true).", bundle: .module)
        case (false, true):
            Text("No restart, ^[\(overview.errors) error](inflect: true), in ^[\(files) file](inflect: true).", bundle: .module)
        case (false, false):
            Text("No restart and no error, in ^[\(files) file](inflect: true).", bundle: .module)
        }
        return lead + counts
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
            // What to do on the left, how often on the right. WHY no "Cause" panel any more: the
            // verdict above carries the part, its log line and its share of the faults; the
            // panel said the part a second time (capture of 2026-12-01).
            // WHY a bounded frequency panel: at equal halves, a strip of three days left most of
            // its panel empty (capture of 2026-11-23).
            let frequency = FrequencyPanel(timeline: overview.timeline,
                                           colour: overview.dominant?.severity.badgeColor ?? Color.inkFaint,
                                           countsRestarts: overview.reboots > 0)
            if let diagnosis = report.dominantDiagnosis {
                if showsFrequency {
                    HStack(alignment: .top, spacing: PageMetrics.gap) {
                        WhatToDo(diagnosis: diagnosis).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        frequency.frame(minWidth: 260, idealWidth: 300, maxWidth: 340)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    WhatToDo(diagnosis: diagnosis)
                }
            } else if showsFrequency {
                frequency.frame(maxWidth: .infinity)
            }

            // What other repairers did for this code on this model (and the button to record
            // what fixed this one). Under « What to do »: the causes say what to check first.
            if let diagnosis = report.dominantDiagnosis, diagnosis.signal != nil,
               let log = viewModel.crashLogs.first(where: { $0.diagnosis?.patternID == diagnosis.patternID && !viewModel.isLocked($0) }) {
                RealCasesPanel(diagnosis: diagnosis, model: log.deviceModel)
            }

            // A second recurring hardware cause of restarts is a second fault: it stays in sight.
            let others = overview.shownRestartCauses.filter {
                $0.patternID != overview.dominant?.patternID && $0.pointsAtHardware
                    && $0.count >= AnalysisOverview.recurringHardwareThreshold
            }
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
            if overview.reboots > 0, overview.errors > 0 {
                // The errors are not hidden, only not headlined: the rail folds them one click away.
                Text("And ^[\(overview.errors) error](inflect: true) without restart, in the logs.", bundle: .module)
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

    /// The diagnosis behind the verdict's part, when the verdict names one.
    private var named: (cause: AnalysisOverview.Cause, diagnosis: Diagnosis)? {
        guard let dominant = overview.dominant, dominant.pointsAtHardware,
              let diagnosis = report.dominantDiagnosis, diagnosis.patternID == dominant.patternID else { return nil }
        return (dominant, diagnosis)
    }

    /// One sentence, read top to bottom: the part, what in the log says so and how sure that is,
    /// how many faults it explains, how to confirm it at the bench, the way to its logs.
    /// WHY the part as the title and not the level: the level is already the header's chip, and
    /// « Panne matérielle » twice then the part four times was the page Sam called « un bordel ».
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 16) {
                IconTile(systemName: level.icon, color: level.color, size: 42)
                VStack(alignment: .leading, spacing: 6) {
                    if let named {
                        Text(verbatim: named.cause.component)
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(Color.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .accessibilityAddTraits(.isHeader)
                        if named.diagnosis.method != .reference,
                           let proof = CauseProof.strongestEvidence(overview.evidence) {
                            CauseProof.proofText(proof, of: named.cause.count)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Color.ink)
                                .lineLimit(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        VerdictProof(diagnosis: named.diagnosis)
                        share(of: named.cause)
                            .font(.system(size: 12.5))
                            .monospacedDigit()
                            .foregroundStyle(Color.inkSoft)
                        // WHY "check first" and not "replace": the code says the phone no longer
                        // reads the part; an unplugged flex gives the same code (the customer
                        // iPhone 15 of 2026-12-01 had its coil flex unplugged).
                        if let causes = named.diagnosis.hypotheses, let first = causes.first {
                            VStack(alignment: .leading, spacing: 3) {
                                (Text("Check first: ", bundle: .module).bold() + Text(verbatim: first.cause))
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(Color.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("The phone no longer reads this part: it is not necessarily faulty. ^[\(causes.count) possible cause](inflect: true), below.", bundle: .module)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.inkSoft)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.top, 4)
                        } else if let bench = named.diagnosis.testProcedure.first {
                            (Text("At the bench: ", bundle: .module).bold() + Text(verbatim: bench))
                                .font(.system(size: 13.5))
                                .foregroundStyle(Color.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 4)
                        }
                    } else {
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
                    }
                    openLogs
                        .padding(.top, 8)
                }
            }
            Hairline()
            ribbon
        }
        .surface(padding: 22)
    }

    /// "In each of the 250 restarts." / "In 240 of the 250 restarts." — counted over the
    /// restarts when the iPhone restarted, over the errors when it never did.
    private func share(of cause: AnalysisOverview.Cause) -> Text {
        if overview.reboots > 0, let restarts = overview.restartCauses.first(where: { $0.patternID == cause.patternID })?.count {
            if overview.reboots == 1 { return Text("In the only restart.", bundle: .module) }
            // Two or more restarts here: the plural is written out (see `RestartCount`).
            return restarts >= overview.reboots
                ? Text("In each of the \(overview.reboots) restarts.", bundle: .module)
                : Text("In \(restarts) of the \(overview.reboots) restarts.", bundle: .module)
        }
        let errors = overview.errorCauses.first(where: { $0.patternID == cause.patternID })?.count ?? cause.count
        return Text("In \(errors) of the ^[\(max(overview.errors, errors)) error](inflect: true).", bundle: .module)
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

    /// Restarts (else faults) and days; on the right, when the last fault happened (is it still
    /// going on?). WHY no confidence figure: it was a percentage written by hand in the base,
    /// shown as 95 % here and 90 % on a log for the same part; the certainty of the table line
    /// (documented, single source, disputed) says it once, in the proof above.
    private var ribbon: some View {
        Ribbon {
            if overview.reboots > 0 {
                RibbonFigure(value: overview.reboots.formatted(), label: Text("Restarts", bundle: .module))
            } else {
                RibbonFigure(value: overview.faults.formatted(), label: Text("Faults", bundle: .module))
            }
            let days = overview.periodDays()
            if days > 0 {
                RibbonRule()
                RibbonFigure(value: days.formatted(), label: Text("Days", bundle: .module))
            }
        } side: {
            if let last = overview.period?.end {
                RibbonRemark(
                    label: overview.reboots > 0 ? Text("Last restart", bundle: .module)
                        : overview.faults > 0 ? Text("Last error", bundle: .module) : Text("Last log", bundle: .module),
                    text: Text(last, format: .dateTime.day().month(.wide).year().hour().minute()))
            }
        }
    }
}

// MARK: - The cause's proof (keyword readings)

/// What a keyword reading rests on, said in a sentence ("Sensor **TG0B** missing in 3 of the 4
/// logs"). A decoded part shows its table line instead (`VerdictProof`). It used to fill a
/// "Cause" panel under the verdict, which said the part a second time.
enum CauseProof {
    /// A missing sensor or a silent service names the part; a panic line only describes.
    static func strongestEvidence(_ evidence: [AnalysisOverview.Evidence]) -> AnalysisOverview.Evidence? {
        evidence.first { $0.kind == .missingSensor }
            ?? evidence.first { $0.kind == .silentService }
            ?? evidence.first { $0.kind == .panicLine }
    }

    /// "Sensor **TG0B** missing in 3 of the 4 logs". WHY two halves: with one log the sentence
    /// read « … dans 1 des 1 journal »; the place now says « dans son journal » or « dans chacun
    /// de ses journaux » when the proof is in all of them.
    static func proofText(_ e: AnalysisOverview.Evidence, of total: Int) -> Text {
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
                // (What the verdict rests on is in the verdict itself, above.)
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
                BlockTitle(Text("Possible causes", bundle: .module))
                ProbabilityList(probabilities: diagnosis.probabilities, severity: diagnosis.severity)
            }
        }
    }

    @ViewBuilder
    private var repair: some View {
        if let causes = diagnosis.hypotheses, !causes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                BlockTitle(Text("Possible causes, simplest to check first", bundle: .module))
                HypothesisList(hypotheses: causes)
            }
        } else if !diagnosis.repairSteps.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                BlockTitle(Text("Repair", bundle: .module))
                StepList(steps: diagnosis.numberedSteps, numbered: true)
            }
        }
    }

    /// With its causes listed, a decoded part's tests confirm the reading ("To confirm"). Without
    /// them, the verdict shows the first test and the others follow. A keyword reading's checks
    /// stay what they were, after the repair.
    @ViewBuilder
    private var checks: some View {
        let decoded = diagnosis.method == .reference
        let listed = diagnosis.hypotheses?.isEmpty == false
        let steps = decoded && !listed ? Array(diagnosis.testProcedure.dropFirst()) : diagnosis.testProcedure
        if !steps.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                BlockTitle(listed ? Text("To confirm", bundle: .module)
                           : decoded ? Text("Also at the bench", bundle: .module)
                           : Text("Check after repair", bundle: .module))
                StepList(steps: steps, numbered: false)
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
    /// The timeline counts restarts (`AnalysisOverview.make` draws them when there are some),
    /// else errors: the title and the peak say which.
    var countsRestarts = true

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
        switch (timeline.unit, countsRestarts) {
        case (.day, true): Text("Restarts per day", bundle: .module)
        case (.week, true): Text("Restarts per week", bundle: .module)
        case (.month, true): Text("Restarts per month", bundle: .module)
        case (.day, false): Text("Errors per day", bundle: .module)
        case (.week, false): Text("Errors per week", bundle: .module)
        case (.month, false): Text("Errors per month", bundle: .module)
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
        let format = switch (timeline.unit == .day, countsRestarts) {
        case (true, true): NSLocalizedString("Peak: %lld restarts on %@", bundle: .main, comment: "Chart peak, per day")
        case (false, true): NSLocalizedString("Peak: %lld restarts, from %@", bundle: .main, comment: "Chart peak, per week or month")
        case (true, false): NSLocalizedString("Peak: %lld errors on %@", bundle: .main, comment: "Chart peak, per day")
        case (false, false): NSLocalizedString("Peak: %lld errors, from %@", bundle: .main, comment: "Chart peak, per week or month")
        }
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
