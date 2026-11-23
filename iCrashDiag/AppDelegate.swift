import AppKit

/// Receives the folders and .ips files opened from Finder, `open -a` or the Dock icon.
///
/// WHY a delegate and not `.onOpenURL`: with `.onOpenURL`, SwiftUI opened a SECOND window for
/// every item opened at launch (measured 2026-11-23: launch → 1 window, launch with a folder →
/// 2 windows, even with `handlesExternalEvents`). Implementing `application(_:open:)` takes the
/// event away from SwiftUI's window machinery; the existing window then imports the item.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Items that arrived before the window installed `openHandler` (the launch event comes
    /// first). Delivered, in order, as soon as the handler is set.
    private var pending: [URL] = []

    var openHandler: ((URL) -> Void)? {
        didSet {
            guard let openHandler else { return }
            let queued = pending
            pending.removeAll()
            queued.forEach(openHandler)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let openHandler { openHandler(url) } else { pending.append(url) }
        }
    }
}
