import SwiftUI

/// « Cas réels »: what was done on phones that showed the same decoded code, and whether it
/// fixed them. Shown under the possible causes, never above: the causes say what to check, the
/// cases say what happened elsewhere.
///
/// WHY no percentage and a count only from three cases (Sam, 2026-12-02: « créer des notes de
/// confiance… d'après des vrais problèmes »): below three, « réglé 1 fois sur 1 » reads as a
/// certainty. Each case stays one line with its source, so the technician judges it.
struct RealCasesSection: View {
    let diagnosis: Diagnosis
    let model: String

    var body: some View {
        DetailSection(title: Text("Real cases", bundle: .module), systemImage: "person.2") {
            RealCasesContent(diagnosis: diagnosis, model: model)
        }
    }
}

/// The same cases in the synthesis' grammar (a `Panel`).
struct RealCasesPanel: View {
    let diagnosis: Diagnosis
    let model: String

    var body: some View {
        Panel(title: Text("Real cases", bundle: .module), systemImage: "person.2") {
            RealCasesContent(diagnosis: diagnosis, model: model)
        }
    }
}

private struct RealCasesContent: View {
    let diagnosis: Diagnosis
    let model: String
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.locale) private var locale
    @State private var recording = false

    var body: some View {
        let cases = viewModel.realCases(for: diagnosis)
        Group {
            VStack(alignment: .leading, spacing: 14) {
                Text("What repairers did on phones showing this code on this model, and whether it fixed them. A count appears from 3 cases.", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)

                if cases.isEmpty {
                    Text("No real case recorded yet for this code on this model.", bundle: .module)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.inkFaint)
                } else {
                    ForEach(RealCaseTally.group(cases)) { tally in
                        TallyBlock(tally: tally, partName: partName(tally.part))
                    }
                }

                Button { recording = true } label: {
                    Label { Text("Record what fixed this phone…", bundle: .module) } icon: { Image(systemName: "plus.circle") }
                }
                .buttonStyle(.borderless)
                .tint(Color.accent)
            }
        }
        .sheet(isPresented: $recording) {
            RecordCaseSheet(diagnosis: diagnosis, model: model)
        }
    }

    private var french: Bool { locale.language.languageCode?.identifier == "fr" }

    private func partName(_ id: String?) -> String? {
        guard let id, let part = viewModel.knowledgeBase.partReference.parts.first(where: { $0.id == id }) else { return nil }
        return french ? part.nameFR : part.nameEN
    }
}

/// One gesture on one kind of part, with its cases (or its count, from three).
private struct TallyBlock: View {
    let tally: RealCaseTally
    let partName: String?
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                RealCaseLabels.gesture(tally.action, partName: partName, kind: tally.partKind)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if tally.isCount {
                    Text("Fixed \(tally.fixed) times out of \(tally.total)", bundle: .module)
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.inkSoft)
                }
            }
            ForEach(tally.cases) { realCase in
                CaseRow(realCase: realCase)
                    .contextMenu {
                        if realCase.origin == .mine {
                            Button(role: .destructive) { viewModel.deleteCase(id: realCase.id) } label: {
                                Text("Delete this case", bundle: .module)
                            }
                        }
                    }
            }
        }
    }
}

/// « ✓ Réglé · iPhone 15 · avril 2025 · Reddit » then the thread's sentence.
private struct CaseRow: View {
    let realCase: RealCase
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: realCase.outcome == .fixed ? "checkmark.circle.fill" : "xmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(realCase.outcome == .fixed ? Color.green : Color.inkFaint)
                .accessibilityLabel(realCase.outcome == .fixed ? Text("Fixed", bundle: .module) : Text("Not fixed", bundle: .module))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    (realCase.outcome == .fixed ? Text("Fixed", bundle: .module) : Text("Not fixed", bundle: .module))
                        .fontWeight(.medium)
                    Text(verbatim: "·")
                    Text(verbatim: viewModel.knowledgeBase.modelName(for: realCase.model) ?? realCase.model)
                    if let month = RealCaseLabels.month(realCase.date, locale: locale) {
                        Text(verbatim: "·")
                        Text(verbatim: month)
                    }
                    Text(verbatim: "·")
                    origin
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.inkSoft)
                if let summary = locale.language.languageCode?.identifier == "fr" ? realCase.summaryFR : realCase.summaryEN {
                    Text(verbatim: summary)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.inkFaint)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private var origin: some View {
        switch realCase.origin {
        case .forum:
            if let source = realCase.source.flatMap(SourceName.parse) {
                Link(destination: source.url) { Text(verbatim: source.name).underline() }
                    .tint(Color.accent)
            } else {
                Text("Forum", bundle: .module)
            }
        case .atelier: Text("A repair shop", bundle: .module)
        case .mine: Text("Your shop", bundle: .module)
        }
    }
}

/// The words of a case, one place for the list and the sheet.
enum RealCaseLabels {
    static func gesture(_ action: RealCase.Action, partName: String?, kind: RealCase.PartKind) -> Text {
        let verb = actionLabel(action)
        guard let partName else { return verb }
        let withPart = verb + Text(verbatim: " : ") + Text(verbatim: partName)
        guard let kindText = kindLabel(kind) else { return withPart }
        // WHY a comma: part names already carry a parenthesis (« Bobine … (dos vitré) »).
        return withPart + Text(verbatim: ", ") + kindText
    }

    static func actionLabel(_ action: RealCase.Action) -> Text {
        switch action {
        case .reseat: Text("Plugged back in", bundle: .module)
        case .replace: Text("Replaced", bundle: .module)
        case .remove: Text("Removed to test", bundle: .module)
        case .clean: Text("Cleaned", bundle: .module)
        case .restore: Text("Restore or iOS update", bundle: .module)
        case .board: Text("Board repair", bundle: .module)
        case .deviceSwap: Text("Phone exchanged", bundle: .module)
        case .other: Text("Other gesture", bundle: .module)
        }
    }

    /// Nil for `none`: a plugged-back flex has no « kind of part ».
    static func kindLabel(_ kind: RealCase.PartKind) -> Text? {
        switch kind {
        case .genuine: Text("new genuine part", bundle: .module)
        case .compatible: Text("compatible part", bundle: .module)
        case .donor: Text("used genuine part", bundle: .module)
        case .unknown: Text("kind of part not given", bundle: .module)
        case .none: nil
        }
    }

    /// `2025-04` → « avril 2025 ».
    static func month(_ yyyyMM: String, locale: Locale) -> String? {
        let parts = yyyyMM.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2,
              let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1])) else { return nil }
        return date.formatted(.dateTime.month(.wide).year().locale(locale))
    }
}

/// « Ce qui a réglé ce téléphone »: four choices and a result, nothing typed.
///
/// WHY no free text: a shop's case is published to every app; a typed note can carry a
/// customer's name. The structured fields are enough to count.
struct RecordCaseSheet: View {
    let diagnosis: Diagnosis
    let model: String
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var part: String = ""
    @State private var action: RealCase.Action = .reseat
    @State private var partKind: RealCase.PartKind = .none
    @State private var outcome: RealCase.Outcome = .fixed
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What fixed this phone?", bundle: .module)
                    .font(.system(size: 17, weight: .semibold))
                Text(verbatim: "\(viewModel.knowledgeBase.modelName(for: model) ?? model) · \(diagnosis.signal?.value ?? "")")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.inkSoft)
            }

            Form {
                Picker(selection: $part) {
                    ForEach(parts, id: \.id) { p in Text(verbatim: p.name).tag(p.id) }
                    Text("No part (restore, exchange…)", bundle: .module).tag("")
                } label: { Text("Part", bundle: .module) }

                Picker(selection: $action) {
                    ForEach(RealCase.Action.allCases, id: \.self) { a in RealCaseLabels.actionLabel(a).tag(a) }
                } label: { Text("What was done", bundle: .module) }

                Picker(selection: $partKind) {
                    Text("No new part", bundle: .module).tag(RealCase.PartKind.none)
                    ForEach([RealCase.PartKind.genuine, .compatible, .donor, .unknown], id: \.self) { k in
                        (RealCaseLabels.kindLabel(k) ?? Text(verbatim: k.rawValue)).tag(k)
                    }
                } label: { Text("Part fitted", bundle: .module) }

                Picker(selection: $outcome) {
                    Text("Fixed", bundle: .module).tag(RealCase.Outcome.fixed)
                    Text("Not fixed", bundle: .module).tag(RealCase.Outcome.notFixed)
                } label: { Text("Result", bundle: .module) }
                .pickerStyle(.segmented)

                Toggle(isOn: $settings.shareCases) { Text("Share with other shops", bundle: .module) }
                Text("Sent: model, code, part, gesture, part fitted, result and month. Never the log, the phone's name or the customer.", bundle: .module)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button { dismiss() } label: { Text("Cancel", bundle: .module) }
                    .keyboardShortcut(.cancelAction)
                Button { save() } label: { Text("Save", bundle: .module) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(diagnosis.signal == nil)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            // The decoded part first: most cases are about it.
            part = parts.first?.id ?? ""
        }
    }

    /// The decoded part first, then the others of the table.
    private var parts: [(id: String, name: String)] {
        let fr = locale.language.languageCode?.identifier == "fr"
        let all = viewModel.knowledgeBase.partReference.parts.map { (id: $0.id, name: fr ? $0.nameFR : $0.nameEN) }
        let decoded = diagnosis.patternID.hasPrefix("ref:") ? String(diagnosis.patternID.dropFirst(4)) : nil
        return all.filter { $0.id == decoded } + all.filter { $0.id != decoded }
    }

    private func save() {
        guard let signal = diagnosis.signal else { return }
        let month = Date().formatted(.iso8601.year().month().dateSeparator(.dash))
        viewModel.recordCase(RealCase(
            id: UUID().uuidString.lowercased(), model: model, signal: signal,
            part: part.isEmpty ? nil : part, action: action, partKind: partKind, outcome: outcome,
            origin: .mine, source: nil, date: month, summaryEN: nil, summaryFR: nil))
        dismiss()
    }
}
