import SwiftUI

/// Purchase overlay shown over the main window ("Unlock Pro", locked crash, Pro-only export).
///
/// Layout contract (guarded by `LayoutBoundsTests`):
/// - The card has a FIXED width. WHY: macOS computes the window's minimum size by proposing a
///   zero size to its content; with only a max width, wrapped texts collapsed to one glyph per
///   line and the overlay claimed 2 673 pt of height, pushing the buy button off a 1440-pt screen.
/// - When the window is too short for the whole card, only the feature list scrolls: the price
///   and the buy / activate buttons stay visible at any window height.
/// - The user can always leave: ✕ button, Escape key, or a click outside the card.
struct LicenseGateView: View {
    @Environment(AppViewModel.self) private var viewModel
    @State private var showActivate = false

    private let gumroadURL = "https://ateliersam.gumroad.com/l/icrashdiag"
    static let cardWidth: CGFloat = 420

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { viewModel.dismissLicenseGate() }
                .accessibilityHidden(true)

            ViewThatFits(in: .vertical) {
                card(scrollingFeatures: false)
                card(scrollingFeatures: true)
            }
            .padding(24)
        }
        .onExitCommand { viewModel.dismissLicenseGate() }
        .sheet(isPresented: $showActivate) {
            ActivateLicenseView()
        }
    }

    // MARK: - Card

    private func card(scrollingFeatures: Bool) -> some View {
        VStack(spacing: 0) {
            header
            Divider().padding(.horizontal, 24)
            if scrollingFeatures {
                ScrollView { features }
            } else {
                features
            }
            Divider().padding(.horizontal, 24)
            actions
        }
        .frame(width: Self.cardWidth)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.45), radius: 40)
        )
        .overlay(alignment: .topTrailing) { closeButton }
    }

    private var closeButton: some View {
        Button {
            viewModel.dismissLicenseGate()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .padding(14)
        .help(Text("Close", bundle: .module))
        .accessibilityLabel(Text("Close", bundle: .module))
    }

    private var header: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.15))
                    .frame(width: 64, height: 64)
                Image(systemName: "stethoscope")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.orange, Color(red: 1, green: 0.42, blue: 0.21)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Text("$19.99", bundle: .module)
                        .font(.callout)
                        .strikethrough()
                        .foregroundStyle(.secondary)
                    Text("$9.99", bundle: .module)
                        .font(.title)
                        .fontWeight(.bold)
                    Text("launch price", bundle: .module)
                        .font(.caption2)
                        .fontWeight(.medium)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                }
                Text("One-time · your Mac · yours forever", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 24)
        .padding(.bottom, 18)
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 11) {
            GateFeatureRow(icon: "infinity",
                           title: "Unlimited crash logs",
                           subtitle: "Analyze hundreds of logs at once — no cap")
            GateFeatureRow(icon: "doc.richtext",
                           title: "Export PDF & Markdown reports",
                           subtitle: "Send a clean report to your client or repair shop")
            GateFeatureRow(icon: "square.and.arrow.up",
                           title: "Crash share links",
                           subtitle: "Share a diagnosis URL in one click")
            GateFeatureRow(icon: "clock.arrow.circlepath",
                           title: "Full session history",
                           subtitle: "Access every past analysis, per device")
            GateFeatureRow(icon: "text.badge.checkmark",
                           title: "Offline knowledge base (\(viewModel.knowledgeBase.patterns.count) patterns)",
                           subtitle: "All diagnosis runs on your Mac — no cloud, no data sent",
                           color: .blue)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                if let url = URL(string: gumroadURL) {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "cart.fill")
                    Text("Get a License — $9.99", bundle: .module)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(.orange)
            .keyboardShortcut(.defaultAction)

            HStack(spacing: 4) {
                Image(systemName: "checkmark.shield")
                    .font(.caption2)
                    .accessibilityHidden(true)
                Text("30-day money-back guarantee. No questions asked.", bundle: .module)
                    .font(.caption2)
            }
            .foregroundStyle(.secondary)

            Button {
                showActivate = true
            } label: {
                Text("Already have a license key? Activate →", bundle: .module)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button {
                viewModel.dismissLicenseGate()
            } label: {
                Text("Continue with Free (\(AppViewModel.freeFileCap) logs max)", bundle: .module)
                    .font(.callout)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 22)
    }
}

// MARK: - Feature Row

private struct GateFeatureRow: View {
    let icon: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    var color: Color = .orange

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 22, height: 22)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title, bundle: .module)
                    .font(.callout)
                    .fontWeight(.semibold)
                Text(subtitle, bundle: .module)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
