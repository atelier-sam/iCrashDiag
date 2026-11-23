import SwiftUI

extension Severity {
    /// The theme's fault colours (`Theme`), tuned per appearance.
    var token: ThemeToken {
        switch self {
        case .critical:      return Theme.critical
        case .hardware:      return Theme.hardware
        case .software:      return Theme.software
        // A fixed token, not `.secondary`: in a sidebar row the hierarchical style drew the dot
        // white on white.
        case .informational: return Theme.informational
        }
    }

    var badgeColor: Color { token.color }
    var badgeIcon: String {
        switch self {
        case .critical:      return "exclamationmark.triangle.fill"
        case .hardware:      return "wrench.fill"
        case .software:      return "ant.fill"
        case .informational: return "info.circle.fill"
        }
    }
}

/// The severity as a dot: sidebar causes, the causes table, list rows. Same colour as the badge.
struct SeverityDot: View {
    let severity: Severity
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(severity.badgeColor)
            .frame(width: size, height: size)
            .accessibilityLabel(Text(severity.displayName))
    }
}

struct SeverityBadge: View {
    let severity: Severity
    /// False beside an `IconTile` that already shows the same symbol.
    var showsIcon = true

    var body: some View {
        HStack(spacing: 4) {
            if showsIcon {
                Image(systemName: severity.badgeIcon)
                    .font(.system(size: 9, weight: .bold))
            }
            Text(severity.displayName)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(severity.badgeColor)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(severity.badgeColor.opacity(0.13), in: Capsule())
        .accessibilityLabel(Text(severity.displayName))
        .accessibilityElement(children: .ignore)
    }
}
