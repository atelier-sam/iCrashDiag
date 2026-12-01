import SwiftUI
import AppKit

/// One log, read top to bottom: what it is and when, its cause, what it says, what to do.
/// Each block is a bordered panel (`PageGrammar.swift`), as on the synthesis and the device page.
struct CrashDetailView: View {
    let crash: CrashLog
    @Environment(AppViewModel.self) private var viewModel
    @State private var showRaw = false
    @State private var showShareSheet = false
    @State private var isSubmittingUnknown = false
    @State private var unknownSubmitted = false
    @State private var feedbackSent: Bool? = nil   // nil = not sent, true = helpful, false = not helpful

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PageMetrics.gap) {
                header
                    .padding(.bottom, 4)

                if let diagnosis = crash.diagnosis {
                    CauseBox(diagnosis: diagnosis, restarted: crash.isRebootEvent, isFault: crash.countsAsFault)
                } else {
                    unknownCause
                }

                let facts = LogSummary.facts(for: crash)
                if !facts.isEmpty {
                    DetailSection(title: Text("What the log says", bundle: .module), systemImage: "doc.text") {
                        Text(facts.joined(separator: "\n"))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Color.ink)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(Color.well.opacity(0.7), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                if let diagnosis = crash.diagnosis {
                    if !diagnosis.probabilities.isEmpty {
                        DetailSection(title: Text("Possible causes", bundle: .module), systemImage: "list.bullet") {
                            ProbabilityList(probabilities: diagnosis.probabilities, severity: diagnosis.severity)
                        }
                    }
                    if !diagnosis.repairSteps.isEmpty {
                        DetailSection(title: diagnosis.hypotheses?.isEmpty == false
                                      ? Text("Possible causes, simplest to check first", bundle: .module)
                                      : Text("Repair", bundle: .module),
                                      systemImage: "wrench.and.screwdriver") {
                            if let causes = diagnosis.hypotheses, !causes.isEmpty {
                                HypothesisList(hypotheses: causes)
                            } else {
                                StepList(steps: diagnosis.numberedSteps, numbered: true)
                            }
                        }
                    }
                    if !diagnosis.testProcedure.isEmpty {
                        DetailSection(title: diagnosis.hypotheses?.isEmpty == false
                                      ? Text("To confirm", bundle: .module)
                                      : Text("Check after repair", bundle: .module),
                                      systemImage: "checkmark.circle") {
                            StepList(steps: diagnosis.testProcedure, numbered: false)
                        }
                    }
                }

                actions

                if showRaw {
                    RawPanicView(
                        text: crash.panicString ?? crash.rawBody,
                        highlights: crash.missingSensors + [crash.faultingService].compactMap { $0 }
                    )
                    .frame(minHeight: 240, maxHeight: 480)
                }

                if let diagnosis = crash.diagnosis, diagnosis.confidencePercent >= 20 {
                    feedbackRow
                }
            }
            .padding(.horizontal, PageMetrics.margin)
            .padding(.vertical, 24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $showShareSheet) {
            ShareCrashView(crash: crash)
        }
    }

    // MARK: - Parts

    /// "Kernel panic, Friday 10 April 2026 at 10:45:06" + file · device · iOS.
    private var header: some View {
        // WHY the date on its own line: glued after the kind ("Watchdog, Vendredi 10 avril…")
        // the formatter capitalised the weekday mid-sentence.
        VStack(alignment: .leading, spacing: 5) {
            Text(crash.category.label)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.ink)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            Text(crash.timestamp, format: .dateTime.weekday(.wide).day().month(.wide).year().hour().minute().second())
                .font(.system(size: 13))
                .foregroundStyle(Color.inkSoft)
            Text(LogSummary.source(of: crash))
                .font(.system(size: 11.5))
                .foregroundStyle(Color.inkFaint)
                .textSelection(.enabled)
        }
    }

    private var unknownCause: some View {
        Panel(title: Text("Cause", bundle: .module), systemImage: "questionmark.circle", tint: Color.inkFaint) {
            VStack(alignment: .leading, spacing: 8) {
                Text("No known cause", bundle: .module)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.ink)
                Text("No pattern of the knowledge base matches this log. Copy it for an AI, or send it so the base learns it.", bundle: .module)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Task { await submitUnknownPattern() }
                } label: {
                    if isSubmittingUnknown {
                        ProgressView().controlSize(.small)
                    } else if unknownSubmitted {
                        Label { Text("Sent, thank you", bundle: .module) } icon: { Image(systemName: "checkmark.circle.fill") }
                            .foregroundStyle(Theme.healthy.color)
                    } else {
                        Label { Text("Send to improve the knowledge base", bundle: .module) } icon: { Image(systemName: "arrow.up.circle") }
                    }
                }
                .buttonStyle(HeaderButtonStyle())
                .padding(.top, 4)
                .disabled(isSubmittingUnknown || unknownSubmitted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// WHY `ViewThatFits`: in a narrow detail column the four labels wrapped inside their
    /// buttons (« Copier pour / une IA »); they go on two rows instead.
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { firstActions; secondActions }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { firstActions }
                HStack(spacing: 8) { secondActions }
            }
        }
        .buttonStyle(HeaderButtonStyle())
        .lineLimit(1)
    }

    @ViewBuilder
    private var firstActions: some View {
        Button {
            showRaw.toggle()
        } label: {
            showRaw ? Text("Hide full text", bundle: .module) : Text("Full text", bundle: .module)
        }
        Button {
            copyForAI()
        } label: {
            Text("Copy for an AI", bundle: .module)
        }
        .help(Text("Copies the diagnosis and the raw panic as Markdown", bundle: .module))
    }

    @ViewBuilder
    private var secondActions: some View {
        Button {
            if let url = viewModel.fileURL(of: crash) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        } label: {
            Text("Show in Finder", bundle: .module)
        }
        .disabled(viewModel.fileURL(of: crash) == nil)
        Button {
            showShareSheet = true
        } label: {
            Label { Text("Share…", bundle: .module) } icon: { Image(systemName: "square.and.arrow.up") }
        }
    }

    private var feedbackRow: some View {
        HStack(spacing: 6) {
            Text("Did this cause help?", bundle: .module)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.inkFaint)
            if let sent = feedbackSent {
                Label {
                    sent ? Text("Helpful", bundle: .module) : Text("Not helpful", bundle: .module)
                } icon: {
                    Image(systemName: sent ? "hand.thumbsup.fill" : "hand.thumbsdown.fill")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Color.inkSoft)
            } else {
                Button { Task { await sendFeedback(helpful: true) } } label: {
                    Image(systemName: "hand.thumbsup")
                }
                .accessibilityLabel(Text("Helpful", bundle: .module))
                Button { Task { await sendFeedback(helpful: false) } } label: {
                    Image(systemName: "hand.thumbsdown")
                }
                .accessibilityLabel(Text("Not helpful", bundle: .module))
            }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
    }

    // MARK: - Actions

    private func submitUnknownPattern() async {
        isSubmittingUnknown = true
        let ok = await CommunityService.shared.submitUnknown(crash)
        isSubmittingUnknown = false
        unknownSubmitted = ok
    }

    private func sendFeedback(helpful: Bool) async {
        guard let patternID = crash.diagnosis?.patternID else { return }
        await CommunityService.shared.submitFeedback(patternID: patternID, helpful: helpful, crash: crash)
        feedbackSent = helpful
    }

    /// Markdown in English: it is read by an AI, not by the customer.
    private func copyForAI() {
        var md = "# Crash log: \(crash.fileName)\n\n"
        md += "- **Kind**: \(crash.category.rawValue)\n"
        md += "- **Device**: \(crash.deviceName ?? crash.deviceModel)\n"
        md += "- **iOS**: \(crash.osVersion)\(crash.buildVersion.map { " (\($0))" } ?? "")\n"
        md += "- **Date**: \(crash.timestamp.ISO8601Format())\n"
        md += "- **Device restarted**: \(crash.isRebootEvent ? "yes" : "no")\n\n"

        if let diag = crash.diagnosis {
            md += "## Diagnosis\n"
            // No percentages: they were hand-written, never measured (2026-12-01).
            md += "**\(diag.title)**\n"
            md += "Component: \(diag.component)\n"
            if let evidence = diag.evidence, !evidence.isEmpty { md += "Evidence: \(evidence.joined(separator: "; "))\n" }
            md += "\n"
            for p in diag.probabilities {
                md += "- \(p.cause)\n"
            }
            md += "\n### Repair\n"
            for (i, s) in diag.numberedSteps.enumerated() { md += "\(i + 1). \(s)\n" }
        }
        if !crash.missingSensors.isEmpty {
            md += "\nMissing sensors: \(crash.missingSensors.joined(separator: ", "))\n"
        }
        if let ps = crash.panicString {
            md += "\n## Raw panic\n```\n\(ps)\n```\n"
        }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
    }
}

// MARK: - Cause box

/// The cause of this log, as the synthesis draws its cause: a panel titled with the severity,
/// in its colour; the title, the part, then what the reader weighs it with.
private struct CauseBox: View {
    let diagnosis: Diagnosis
    let restarted: Bool
    let isFault: Bool

    var body: some View {
        Panel(title: Text(diagnosis.severity.displayName), systemImage: diagnosis.severity.badgeIcon,
              tint: diagnosis.severity.badgeColor) {
            VStack(alignment: .leading, spacing: 8) {
                Text(diagnosis.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .lineSpacing(1)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                // A decoded part IS the title: « Pièce à contrôler : <the same part> » under it
                // said it twice (capture of 2026-12-01).
                if diagnosis.pointsAtHardware, diagnosis.component != diagnosis.title {
                    Text("Part to check: **\(diagnosis.component)**", bundle: .module)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.inkSoft)
                }
                // WHY no "confidence 90 %": a percentage written by hand in the base, which said
                // 95 % for a wrong part (Sam, 2026-12-01: « ce taux de confiance est totalement
                // mauvais »). What the verdict rests on is `VerdictProof`, below.
                if restarted || !isFault {
                    HStack(spacing: 6) {
                        if restarted { Text("the iPhone restarted", bundle: .module) }
                        if restarted && !isFault { Text(verbatim: "·") }
                        if !isFault { Text("outside the verdict", bundle: .module) }
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.inkFaint)
                    .padding(.top, 2)
                }
                VerdictProof(diagnosis: diagnosis)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Shared blocks (detail and synthesis)

/// Why the verdict can be trusted — or why it cannot: the log lines it rests on, how sure the
/// reference table is, where it comes from. A keyword reading says plainly that it is one.
///
/// WHY on screen: a technician orders a part on this verdict. "Proximity sensor 95 %" with
/// nothing behind it (1.3.1, iPhone 15 whose log named the wireless coil) looked as sure as a
/// decoded code; the reader could not tell a reading from a guess.
struct VerdictProof: View {
    let diagnosis: Diagnosis

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let evidence = diagnosis.evidence, !evidence.isEmpty {
                ForEach(evidence, id: \.self) { line in
                    Text(verbatim: line)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Color.ink)
                        .textSelection(.enabled)
                }
            }
            switch diagnosis.method ?? .keyword {
            case .reference:
                // WHY every source by name: "source +4" showed one link and hid four (Sam,
                // 2026-12-02: « tu indiques que c'est documenté, sauf que je ne vois aucun lien »).
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.seal")
                        Text(certaintyLabel, bundle: .module)
                    }
                    if let links = SourceLinks.text(diagnosis.sources ?? []) {
                        links
                            .tint(Color.accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Color.inkSoft)
            case .undecodedSignal:
                Label {
                    Text("Code read from the log but not listed for this model: no part is named.", bundle: .module)
                } icon: { Image(systemName: "questionmark.diamond") }
                .font(.system(size: 11.5))
                .foregroundStyle(Color.inkSoft)
            case .keyword:
                Label {
                    Text("Approximate reading (keyword match): confirm at the bench before ordering a part.", bundle: .module)
                } icon: { Image(systemName: "exclamationmark.triangle") }
                .font(.system(size: 11.5))
                .foregroundStyle(Color.inkSoft)
            }
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }

    private var certaintyLabel: LocalizedStringKey {
        switch diagnosis.certainty {
        // WHY not "documented": the pages often copy each other and few report a repair
        // outcome (veille of 2026-12-01); the label says what the line really is.
        case .documented: "Code listed for this model by several repair sources"
        case .singleSource: "Code for this model, single source"
        case .disputed: "Disputed code: rule out the alternatives"
        case nil: "Code for this model"
        }
    }
}

/// "Sources: iFixit · repair.wiki · iPad Rehab", each name a link. One Text, so the line wraps.
enum SourceLinks {
    @MainActor
    static func text(_ sources: [String]) -> Text? {
        let named = sources.compactMap(SourceName.parse)
        guard !named.isEmpty else { return nil }
        var line = AttributedString(NSLocalizedString("Sources: ", bundle: .main, comment: "Before the list of sources"))
        for (i, source) in named.enumerated() {
            if i > 0 { line += AttributedString(" · ") }
            var name = AttributedString(source.name)
            name.link = source.url
            name.underlineStyle = .single
            line += name
        }
        return Text(line)
    }
}

/// The possible causes of a decoded code, numbered in the order to check them: the cause in
/// bold, the check under it, its source when one says so.
struct HypothesisList: View {
    let hypotheses: [Diagnosis.Hypothesis]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(hypotheses.enumerated()), id: \.offset) { index, hypothesis in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(index + 1, format: .number)
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.inkSoft)
                        .frame(width: 14, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: hypothesis.cause)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: hypothesis.check)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.inkSoft)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                        if let source = hypothesis.source.flatMap(SourceName.parse) {
                            Link(destination: source.url) { Text(verbatim: source.name).underline() }
                                .font(.system(size: 11.5))
                                .tint(Color.accent)
                        }
                    }
                }
                .textSelection(.enabled)
            }
        }
    }
}

/// A block of the detail: one bordered panel with its icon and title.
struct DetailSection<Content: View>: View {
    let title: Text
    var systemImage: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        Panel(title: title, systemImage: systemImage) {
            content()
        }
    }
}

/// Repair steps (numbered) or checks (bulleted).
struct StepList: View {
    let steps: [String]
    let numbered: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Group {
                        if numbered {
                            Text(verbatim: "\(index + 1)")
                                .font(.system(size: 12.5, weight: .semibold))
                                .monospacedDigit()
                        } else {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: 11))
                        }
                    }
                    .foregroundStyle(Color.inkFaint)
                    .frame(width: 16, alignment: .trailing)
                    Text(step)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.ink)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// The possible causes of a keyword reading, as a plain list. WHY no percentage nor meter:
/// "85 %" was written by hand in the base in April, never measured, and read as a measure
/// (Sam, 2026-12-01). Real counts come from the shop's own cases (phase 3).
struct ProbabilityList: View {
    let probabilities: [Probability]
    let severity: Severity

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(probabilities.enumerated()), id: \.offset) { _, probability in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(severity.badgeColor)
                        .frame(width: 5, height: 5)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                        .accessibilityHidden(true)
                    Text(probability.cause)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .help(probability.description)
            }
        }
    }
}

/// A 3-pt line: the well's cream, the part filled in colour.
struct Meter: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.well)
                Capsule().fill(color)
                    .frame(width: max(3, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}
