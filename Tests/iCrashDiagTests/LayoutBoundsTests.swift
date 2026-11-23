import AppKit
import SwiftUI
import Testing
@testable import iCrashDiag

/// Guards the "Unlock Pro" regression (Nov 2026): the purchase overlay made the main window
/// taller than a 1440-pt screen, hiding the buy button — nobody could purchase.
///
/// WHY a zero proposal: on macOS a WindowGroup derives the window's MINIMUM size from its
/// content by proposing a zero size. A `Text` with `.fixedSize(horizontal: false, vertical: true)`
/// then wraps one glyph per line and reports a height of thousands of points, which the window
/// enforces as its minimum height. Measuring with the same proposal reproduces it headlessly.
@MainActor
@Suite("LayoutBounds")
struct LayoutBoundsTests {

    /// Height an overlay may claim under a zero proposal. 700 pt fits a 13" MacBook Air
    /// (smallest supported screen, 800 pt usable minus menu bar and title bar).
    static let maxOverlayHeight: CGFloat = 700

    private func minimumSize<V: View>(_ view: V) -> CGSize {
        let host = NSHostingController(rootView: view.environment(AppViewModel()))
        return host.sizeThatFits(in: .zero)
    }

    @Test("license gate never claims more than a small screen's height")
    func licenseGateFitsSmallScreen() {
        let size = minimumSize(LicenseGateView())
        #expect(size.height <= Self.maxOverlayHeight, "gate minimum height = \(size.height) pt")
    }

    @Test("the window with nothing loaded never claims more than a small screen")
    func emptyWindowFitsSmallScreen() {
        // WHY: the welcome page wraps its texts with fixedSize, the trap described above; the
        // window's minimum must stay ContentView.minimumSize, not what the texts claim.
        let size = minimumSize(ContentView())
        #expect(size.height <= Self.maxOverlayHeight, "window minimum height = \(size.height) pt")
        #expect(size.width <= 1100, "window minimum width = \(size.width) pt")
    }

    @Test("activate-license sheet never claims more than a small screen's height")
    func activateSheetFitsSmallScreen() {
        let size = minimumSize(ActivateLicenseView())
        #expect(size.height <= Self.maxOverlayHeight, "activate minimum height = \(size.height) pt")
    }
}
