import SwiftUI

/// The page laid over the window while a folder is read: the stage, the count, the file.
///
/// WHY the accent and not orange for the progress: orange means "hardware fault" everywhere
/// else in the window (`Theme.hardware`); a progress ring in that colour announced a fault
/// before the analysis had found one. The orange stays on the brand tile only.
struct LoadingView: View {
    let stage: LoadingStage
    let progress: Double
    let parsed: Int
    let total: Int
    let currentFile: String
    let message: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulseScale: CGFloat = 1.0
    @State private var displayedFile: String = ""

    var body: some View {
        ZStack {
            Color.page.opacity(0.94)
                .background(.ultraThinMaterial)
                .ignoresSafeArea()

            VStack(spacing: 30) {
                ring
                counter
                fileTicker
                bar
            }
            .padding(48)
        }
        .onChange(of: currentFile) { _, new in
            guard !new.isEmpty else { return }
            displayedFile = new
        }
        .onChange(of: stage) { _, new in
            if case .analyzing = new {
                displayedFile = ""
            }
        }
        .transition(.opacity.animation(.easeInOut(duration: 0.25)))
    }

    // MARK: - Parts

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(Color.accent.opacity(0.10), lineWidth: 14)
                .frame(width: 104, height: 104)
                .scaleEffect(pulseScale)
                .opacity(2.0 - pulseScale)

            Circle()
                .stroke(Color.well, lineWidth: 4)
                .frame(width: 88, height: 88)
            Circle()
                .trim(from: 0, to: max(0.02, progress))
                .stroke(Color.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .frame(width: 88, height: 88)
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: progress)

            // The brand tile: the icon's night blue and its orange.
            Circle()
                .fill(Color(red: 0.149, green: 0.176, blue: 0.271))
                .frame(width: 72, height: 72)
            Image(systemName: stageIcon)
                .font(.system(size: 27, weight: .light))
                .foregroundStyle(Theme.ThemeLight.brand)
                .contentTransition(.symbolEffect(.replace))
                .animation(.easeInOut(duration: 0.3), value: stageIcon)
        }
        .accessibilityHidden(true)
        .onAppear { startPulse() }
    }

    private var counter: some View {
        VStack(spacing: 5) {
            if total > 0 {
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text("\(parsed)")
                        .font(.system(size: 38, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.ink)
                        .contentTransition(.numericText(countsDown: false))
                        .animation(.spring(response: 0.25), value: parsed)
                    Text("/ \(total)")
                        .font(.system(size: 19))
                        .monospacedDigit()
                        .foregroundStyle(Color.inkFaint)
                }
            }
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Color.inkSoft)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.3), value: message)
        }
    }

    private var fileTicker: some View {
        ZStack {
            Capsule()
                .fill(Color.well)
                .frame(width: 340, height: 30)
            if !displayedFile.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.inkFaint)
                    Text(displayedFile)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.inkSoft)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 300)
                }
                .transition(.opacity)
                .id(displayedFile)
            } else {
                Text(stageLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.inkFaint)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: displayedFile)
    }

    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.well).frame(height: 3)
                Capsule()
                    .fill(Color.accent)
                    .frame(width: max(6, geo.size.width * progress), height: 3)
                    .animation(.linear(duration: 0.15), value: progress)
            }
        }
        .frame(height: 3)
        .frame(maxWidth: 300)
        .accessibilityElement()
        .accessibilityLabel(Text(stageLabel))
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }

    // MARK: - Stage

    private var stageIcon: String {
        switch stage {
        case .idle, .scanning:           return "magnifyingglass"
        case .parsing:                   return "doc.text.magnifyingglass"
        case .analyzing:                 return "chart.bar.doc.horizontal"
        case .done:                      return "checkmark.circle"
        }
    }

    private var stageLabel: String {
        switch stage {
        case .scanning:    return NSLocalizedString("Scanning…", bundle: .main, comment: "")
        case .parsing:     return NSLocalizedString("Parsing crash logs…", bundle: .main, comment: "")
        case .analyzing:   return NSLocalizedString("Building analysis report…", bundle: .main, comment: "")
        case .done:        return NSLocalizedString("Complete", bundle: .main, comment: "")
        default:           return ""
        }
    }

    private func startPulse() {
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
            pulseScale = 1.18
        }
    }
}
