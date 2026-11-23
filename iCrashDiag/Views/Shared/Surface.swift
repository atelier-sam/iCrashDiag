import SwiftUI

/// The matter of every panel: the warm cream of the card on the paper, a warm border and, by
/// day, a soft shadow.
///
/// WHY a border (Sam, 2026-11-23: « il faut quand même avoir pas mal de panneaux et des
/// bordures pour bien voir les choses, car potentiellement on peut avoir beaucoup de choses »):
/// cream on cream is too close to show an edge alone; the border is the warm ink at 13 %, never
/// a grey.
/// WHY no tinted background: the colour of a fault lives in its icon tile, its chip and its
/// title, never in a background (orange at 8 % over the dark window read as brown, capture of
/// 2026-11-23).
private struct SurfaceBackground: ViewModifier {
    let padding: CGFloat
    var radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.card)
                    // On the dark earth a shadow is invisible; the border carries the edge.
                    .shadow(color: Color(nsColor: ThemeToken.make(0x2A1F14))
                                .opacity(scheme == .dark ? 0 : 0.05),
                            radius: 10, y: 3)
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.surfaceStroke, lineWidth: 1)
            }
    }
}

extension View {
    /// Puts the content on a panel's matter (`Panel` adds its title).
    func surface(padding: CGFloat = PageMetrics.panelPadding, radius: CGFloat = 14) -> some View {
        modifier(SurfaceBackground(padding: padding, radius: radius))
    }
}

/// A rounded square filled with a level's or severity's colour, its symbol in white — the one
/// place a verdict shows its colour as a fill.
struct IconTile: View {
    let systemName: String
    let color: Color
    var size: CGFloat = 40

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: systemName)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// The app's mark, drawn rather than read from `NSApp.applicationIconImage`: the icon's night
/// blue and its orange stethoscope. WHY drawn: outside the bundle (tests, `swift run`) the
/// application icon is the generic folder.
struct BrandMark: View {
    var size: CGFloat = 24

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.149, green: 0.176, blue: 0.271),
                                          Color(red: 0.172, green: 0.208, blue: 0.314)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: "stethoscope")
                    .font(.system(size: size * 0.52, weight: .medium))
                    .foregroundStyle(Theme.ThemeLight.brand)
            }
            .shadow(color: .black.opacity(size > 40 ? 0.18 : 0), radius: size * 0.14, y: size * 0.05)
            .accessibilityHidden(true)
    }
}

/// A small section label above a group of rows.
struct SectionLabel: View {
    let text: Text

    init(_ text: Text) { self.text = text }

    var body: some View {
        text.eyebrow()
    }
}
