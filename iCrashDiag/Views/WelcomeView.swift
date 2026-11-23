import SwiftUI

/// The page when nothing is loaded and no iPhone is open: the two ways in, the iPhone first.
///
/// WHY the iPhone first: the device is what is diagnosed, its logs only enrich it (Sam,
/// 2026-11-23). WHY no feature list: the former page sold the app (« Parse all .ips crash
/// types… ») to someone who had already opened it; this one says what to do next.
///
/// Built of the window's panels (`PageGrammar.swift`): a title, a sentence, then the two ways
/// in as two bordered panels side by side.
struct WelcomeView: View {
    @Environment(AppViewModel.self) private var viewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .frame(height: 56)
                .frame(maxWidth: .infinity)
                .background(WindowDragArea())

            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Plug in an iPhone, or open its logs", bundle: .module)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(Color.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("iCrashDiag reads the iPhone through the cable, then explains its faults from its crash logs.", bundle: .module)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // WHY fixedSize: both panels take the height of the taller one, not the page's.
                HStack(alignment: .top, spacing: PageMetrics.gap) {
                    plugPanel.frame(maxWidth: .infinity)
                    folderPanel.frame(maxWidth: .infinity)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 48)
            .padding(.top, 20)
            .frame(maxWidth: 940, alignment: .leading)

            Spacer(minLength: 24)

            HStack(spacing: 18) {
                Button {
                    Task { await viewModel.loadSamples() }
                } label: {
                    Text("Try with sample logs", bundle: .module)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.accent)
                }
                .buttonStyle(.plain)
                Text("Or drop a folder of .ips files anywhere in this window.", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.inkFaint)
            }
            .padding(.horizontal, 48)
            .padding(.bottom, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Panels

    /// The iPhone, the first way in: what to do on it, then the app waiting for it.
    private var plugPanel: some View {
        Panel(title: Text("Plug in the iPhone", bundle: .module), systemImage: "cable.connector") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Unlock it, then Trust.", bundle: .module)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Color.ink)
                Text("Its identity, battery and storage appear here, with its screen live.", bundle: .module)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.inkSoft)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 10)
                if viewModel.usbAvailable {
                    HStack(spacing: 8) {
                        WaitingDot()
                        Text("Waiting for an iPhone…", bundle: .module)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.inkSoft)
                    }
                } else {
                    Text("USB tools are missing from this copy of the app: reinstall iCrashDiag.", bundle: .module)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.critical.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// The folder, the second way in: where the files come from, its one button.
    private var folderPanel: some View {
        Panel(title: Text("Open a folder of logs", bundle: .module), systemImage: "folder") {
            VStack(alignment: .leading, spacing: 10) {
                Text("The .ips files of Settings › Privacy & Security › Analytics & Improvements › Analytics Data, copied to the Mac.", bundle: .module)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.inkSoft)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 10)
                Button {
                    viewModel.showsFolderPicker = true
                } label: {
                    Text("Choose a folder…", bundle: .module)
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// A dot that breathes while the app waits for a device. Still when Reduce Motion is on.
private struct WaitingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDim = false

    var body: some View {
        Circle()
            .fill(Color.accent)
            .frame(width: 7, height: 7)
            .opacity(isDim ? 0.3 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { isDim = true }
            }
            .accessibilityHidden(true)
    }
}
