import SwiftUI

// The pieces every page is made of. Sam, 2026-11-23, after a pass that copied Bramy whole
// (Fraunces headlines, text laid on the paper without frames):
//
//   « C'est surtout les couleurs et certains petits trucs que je voulais que tu reprennes :
//   l'espacement, le fait que ça puisse être assez respirant. Car, pour notre application, il
//   faut quand même avoir pas mal de panneaux et des bordures pour bien voir les choses. »
//
// So: Bramy's creams and terracotta (`Theme`), its generous spacing; the system font; and every
// group of information in a bordered panel (`Panel`), because a log folder can hold a lot and
// the eye needs edges to sort it.
//
// Spacing, the same on every page: 28 pt around the page, 16 pt between panels, 20 pt inside.

enum PageMetrics {
    static let margin: CGFloat = 28
    static let gap: CGFloat = 16
    static let panelPadding: CGFloat = 20
}

/// A bordered panel: an icon and a title, an optional accessory on the right, then its content.
struct Panel<Content: View, Accessory: View>: View {
    let title: Text
    var systemImage: String?
    /// The icon's colour: the accent by default, a severity's colour where the panel is about
    /// one.
    var tint: Color = .accent
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 16)
                        .accessibilityHidden(true)
                }
                title
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                accessory()
            }
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .surface(padding: PageMetrics.panelPadding)
    }
}

extension Panel where Accessory == EmptyView {
    init(title: Text, systemImage: String? = nil, tint: Color = .accent,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, systemImage: systemImage, tint: tint, accessory: { EmptyView() }, content: content)
    }
}

/// Where a thing stands, in a word and its colour: « Lu par le câble » in moss, « En attente de
/// Se fier » in terracotta. A tinted capsule, never a filled block.
struct StatusChip: View {
    let text: Text
    let color: Color
    var systemImage: String?

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .bold))
            } else {
                Circle().frame(width: 6, height: 6)
            }
            text
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(color.opacity(0.12), in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// A row of figures inside a panel, each parted by a thin rule, and on the right one remark.
struct Ribbon<Figures: View, Side: View>: View {
    @ViewBuilder var figures: () -> Figures
    @ViewBuilder var side: () -> Side

    var body: some View {
        HStack(alignment: .center, spacing: 26) {
            HStack(alignment: .center, spacing: 26) { figures() }
                .fixedSize()
            // No closing rule when there is no remark: it would stand alone at the end.
            if Side.self != EmptyView.self {
                RibbonRule()
                side()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension Ribbon where Side == EmptyView {
    init(@ViewBuilder figures: @escaping () -> Figures) {
        self.init(figures: figures) { EmptyView() }
    }
}

/// "276" over "Restarts": the figure, its unit, its label.
struct RibbonFigure: View {
    let value: String
    var unit: Text?
    let label: Text
    /// The provenance when the figure is not read as is ("estimated").
    var note: Text?
    var valueColor: Color = .ink

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: value)
                    .font(.system(size: 24, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                if let unit {
                    unit
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.inkFaint)
                }
            }
            HStack(spacing: 6) {
                label
                    .font(.system(size: 12))
                    .foregroundStyle(Color.inkSoft)
                if let note { ProvenanceTag(text: note) }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The remark on the right of a ribbon: a small label, a sentence.
struct RibbonRemark<Trailing: View>: View {
    let label: Text
    let text: Text
    var textColor: Color = .ink
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                label
                    .font(.system(size: 12))
                    .foregroundStyle(Color.inkSoft)
                text
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(textColor)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

extension RibbonRemark where Trailing == EmptyView {
    init(label: Text, text: Text, textColor: Color = .ink) {
        self.init(label: label, text: text, textColor: textColor) { EmptyView() }
    }
}

/// The heading of a part of a panel ("Likely causes", "Repair"): small, semibold, sentence case.
struct BlockTitle: View {
    let text: Text
    var color: Color = .inkSoft

    init(_ text: Text, color: Color = .inkSoft) {
        self.text = text
        self.color = color
    }

    var body: some View {
        text
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The line between two rows of a panel.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Color.rule).frame(height: 1).accessibilityHidden(true)
    }
}

/// The vertical rule between two figures of a ribbon, or two columns of a panel.
/// WHY a fixed height: the ribbon is sized to its content (`fixedSize`), where a bare shape
/// would take its default 10 pt.
struct RibbonRule: View {
    var height: CGFloat = 40

    var body: some View {
        Rectangle().fill(Color.rule).frame(width: 1, height: height).accessibilityHidden(true)
    }
}

/// The one strong button of a page: the brown ink on the cream by day, the terracotta at night,
/// the paper's colour for its text (Bramy's plan button).
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.onAction.color)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Theme.action.color.opacity(configuration.isPressed ? 0.82 : 1),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
    }
}

extension View {
    /// A small label above or beside content (a day in the logs list, a section of the rail):
    /// semibold, sentence case, the faint ink.
    func eyebrow(size: CGFloat = 11.5, color: Color = .inkFaint) -> some View {
        self
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(color)
            .accessibilityAddTraits(.isHeader)
    }
}
