import Foundation
import Testing
@testable import iCrashDiag

/// The theme keeps its promises: text readable on every surface, and a fault colour that can
/// never be confused with the accent (a selected row) or the brand mark.
@Suite("Theme")
struct ThemeTests {

    enum Mode: CaseIterable, Sendable { case light, dark }

    private func hex(_ t: ThemeToken, _ m: Mode) -> UInt32 { m == .light ? t.light : t.dark }

    private func channels(_ h: UInt32) -> (Double, Double, Double) {
        (Double((h >> 16) & 0xFF) / 255, Double((h >> 8) & 0xFF) / 255, Double(h & 0xFF) / 255)
    }

    /// WCAG relative luminance.
    private func luminance(_ h: UInt32) -> Double {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let (r, g, b) = channels(h)
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Hue in degrees, to tell an indigo from an orange whatever their lightness.
    private func hue(_ h: UInt32) -> Double {
        let (r, g, b) = channels(h)
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        guard d > 0 else { return 0 }
        var hue: Double
        if mx == r { hue = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
        else if mx == g { hue = (b - r) / d + 2 }
        else { hue = (r - g) / d + 4 }
        hue *= 60
        return hue < 0 ? hue + 360 : hue
    }

    private func hueDistance(_ a: UInt32, _ b: UInt32) -> Double {
        let d = abs(hue(a) - hue(b))
        return min(d, 360 - d)
    }

    @Test("Body text reads at 7:1 on the page, the rail and the card", arguments: Mode.allCases)
    func inkContrast(_ m: Mode) {
        for surface in [Theme.page, Theme.rail, Theme.card] {
            #expect(contrast(hex(Theme.ink, m), hex(surface, m)) >= 7)
        }
    }

    @Test("Secondary text keeps 4.5:1 on every surface", arguments: Mode.allCases)
    func inkSoftContrast(_ m: Mode) {
        for surface in [Theme.page, Theme.rail, Theme.card, Theme.well] {
            #expect(contrast(hex(Theme.inkSoft, m), hex(surface, m)) >= 4.5)
        }
    }

    @Test("Faint text and the accent stay legible (3:1) on the card", arguments: Mode.allCases)
    func faintContrast(_ m: Mode) {
        #expect(contrast(hex(Theme.inkFaint, m), hex(Theme.card, m)) >= 3)
        #expect(contrast(hex(Theme.accent, m), hex(Theme.card, m)) >= 4.5)
    }

    /// CIE L*a*b* (D65) of an sRGB colour.
    private func lab(_ h: UInt32) -> (Double, Double, Double) {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let (r, g, b) = channels(h)
        let (lr, lg, lb) = (lin(r), lin(g), lin(b))
        let x = (0.4124 * lr + 0.3576 * lg + 0.1805 * lb) / 0.95047
        let y = 0.2126 * lr + 0.7152 * lg + 0.0722 * lb
        let z = (0.0193 * lr + 0.1192 * lg + 0.9505 * lb) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116 }
        return (116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z)))
    }

    /// CIE76 colour difference: about 2 is the smallest the eye sees, 20 reads as another colour.
    private func deltaE(_ a: UInt32, _ b: UInt32) -> Double {
        let (l1, a1, b1) = lab(a), (l2, a2, b2) = lab(b)
        return ((l1 - l2) * (l1 - l2) + (a1 - a2) * (a1 - a2) + (b1 - b2) * (b1 - b2)).squareRoot()
    }

    /// WHY a perceived distance and no longer a hue gap of 90°: the accent is Sam's terracotta
    /// (Bramy), an earth red like the faults. What must hold is that a link or the selection
    /// marker is never READ as a fault: another colour at a glance, not another hue family.
    @Test("A fault colour is never taken for the accent", arguments: Mode.allCases)
    func faultsAwayFromAccent(_ m: Mode) {
        for fault in Theme.faultColours {
            #expect(deltaE(hex(fault, m), hex(Theme.accent, m)) >= 20)
        }
    }

    @Test("The three fault colours are told apart", arguments: Mode.allCases)
    func faultsDistinct(_ m: Mode) {
        let h = Theme.faultColours.map { hex($0, m) }
        #expect(hueDistance(h[0], h[1]) >= 15)
        #expect(hueDistance(h[1], h[2]) >= 15)
        #expect(hueDistance(h[0], h[2]) >= 30)
    }

    @Test("Fault colours read on the card (3:1, icons and titles)", arguments: Mode.allCases)
    func faultsOnCard(_ m: Mode) {
        for fault in Theme.faultColours + [Theme.healthy, Theme.calm] {
            #expect(contrast(hex(fault, m), hex(Theme.card, m)) >= 3)
        }
    }

    @Test("Severities map onto the fault tokens")
    func severityTokens() {
        #expect(Severity.critical.token == Theme.critical)
        #expect(Severity.hardware.token == Theme.hardware)
        #expect(Severity.software.token == Theme.software)
        #expect(Severity.informational.token == Theme.informational)
    }
}
