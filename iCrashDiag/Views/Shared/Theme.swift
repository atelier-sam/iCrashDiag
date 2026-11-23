import AppKit
import SwiftUI

/// One colour of the theme, in light ("paper") and dark ("earth") appearance.
///
/// WHY values kept as numbers and not only as `Color`: `ThemeTests` computes contrast and the
/// distance between colours from them; a `Color` built from a dynamic `NSColor` cannot be read
/// back reliably outside a view.
struct ThemeToken: Sendable, Equatable {
    /// 0xRRGGBB, opaque.
    let light: UInt32
    let dark: UInt32
    /// Opacity applied to both (1 for an opaque token).
    var alpha: Double = 1

    var nsColor: NSColor {
        let l = Self.make(light, alpha: alpha)
        let d = Self.make(dark, alpha: alpha)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l
        }
    }

    var color: Color { Color(nsColor: nsColor) }

    static func make(_ hex: UInt32, alpha: Double = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: CGFloat(alpha))
    }
}

/// The palette of the whole window. The single source: no view writes a colour of its own.
///
/// WHERE IT COMES FROM (Sam, 2026-11-23: « que l'interface puisse avoir plus l'apparence de
/// notre application Bramy… notamment plus avec mes couleurs »): Bramy's palette as its own
/// dashboard writes it (`Idée HTML/dashboards/bramy-dashboard.html`): warm cream paper, deep
/// brown ink, burnt terracotta; no pure white, no pure black. Dark = « terres sombres + papier
/// d'or ». Only the colours: Sam, the same evening, « c'est surtout les couleurs… que je
/// voulais que tu reprennes », with panels and borders kept (`Panel`, `surface`).
///
/// The surfaces keep Bramy's three creams: `page` (canvas), `rail` (canvas-deep, the sidebar
/// and the wells), `card` (canvas-warm, every panel and the selected row).
///
/// WHY the fault colours are not Bramy's: Bramy has one accent and no notion of danger. A
/// repair tool needs three faults told apart and none mistaken for the terracotta, so they are
/// earth tones of the same family pushed apart: crimson (critical), burnt orange (hardware),
/// old gold (software). `ThemeTests` measures every pair.
enum Theme {
    // Surfaces
    static let page = ThemeToken(light: 0xF4EEE2, dark: 0x1F1A14)
    static let rail = ThemeToken(light: 0xEBE3D2, dark: 0x171310)
    static let card = ThemeToken(light: 0xFAF5E8, dark: 0x28221A)
    /// A recessed well inside a card or a page (bars, empty cells, the skeleton of a value).
    static let well = ThemeToken(light: 0xE6DDCA, dark: 0x332B21)
    /// The line between rows of a panel and between figures of a ribbon.
    static let rule = ThemeToken(light: 0xB5A48A, dark: 0x5A4F3D, alpha: 0.45)
    /// The border of every panel: the warm ink, faint enough to stay a line and not a frame.
    static let cardStroke = ThemeToken(light: 0x2A1F14, dark: 0xF0E8D5, alpha: 0.13)

    // Text
    static let ink = ThemeToken(light: 0x2A1F14, dark: 0xF0E8D5)
    static let inkSoft = ThemeToken(light: 0x5A4A38, dark: 0xC9BDA3)
    /// Bramy's "muted" sepia: labels, counts, dates.
    static let inkFaint = ThemeToken(light: 0x86755B, dark: 0x96866B)

    // Interaction
    /// Bramy's terracotta. WHY 0xB24F38 and not its 0xB8523A: by 3 % darker it reads at 4.5:1
    /// on the warm card, where links and the selection marker sit; the eye sees the same colour.
    static let accent = ThemeToken(light: 0xB24F38, dark: 0xD17856)
    static let accentSoft = ThemeToken(light: 0xB24F38, dark: 0xD17856, alpha: 0.10)
    /// The strong button (Bramy's `.plan-btn`): the ink on paper by day, the terracotta at night.
    static let action = ThemeToken(light: 0x2A1F14, dark: 0xD17856)
    static let onAction = ThemeToken(light: 0xF4EEE2, dark: 0x1F1A14)
    /// The stethoscope of the icon. The brand mark only — never a state.
    static let brand = ThemeToken(light: 0xE5782C, dark: 0xF2934A)

    // Meaning
    static let critical = ThemeToken(light: 0xA52A40, dark: 0xE26A78)
    static let hardware = ThemeToken(light: 0xBD6A14, dark: 0xE6974A)
    static let software = ThemeToken(light: 0x8F7724, dark: 0xD6BA62)
    static let informational = ThemeToken(light: 0x86755B, dark: 0x96866B)
    /// Bramy's moss.
    static let healthy = ThemeToken(light: 0x5F7045, dark: 0x8FA570)
    /// "Estimated" provenance: a dusty slate, the one cool note, never a fault colour.
    static let calm = ThemeToken(light: 0x4F6A82, dark: 0x9CB3C8)

    /// Tokens that must never be mistaken for one another (checked by `ThemeTests`).
    static let faultColours: [ThemeToken] = [critical, hardware, software]

    /// Colours that do not follow the appearance: the brand mark keeps the icon's own orange on
    /// its night-blue tile in both themes.
    enum ThemeLight {
        static let brand = Color(nsColor: ThemeToken.make(0xF08A3A))
    }
}

extension Color {
    static let page = Theme.page.color
    static let rail = Theme.rail.color
    static let card = Theme.card.color
    static let well = Theme.well.color
    static let rule = Theme.rule.color
    static let ink = Theme.ink.color
    static let inkSoft = Theme.inkSoft.color
    static let inkFaint = Theme.inkFaint.color
    static let accent = Theme.accent.color
    static let accentSoft = Theme.accentSoft.color
    static let brand = Theme.brand.color

    /// Kept for the views written before the theme: the raised card.
    static let surface = Theme.card.color
    static let surfaceStroke = Theme.cardStroke.color
}
