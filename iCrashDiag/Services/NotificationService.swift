import UserNotifications

enum NotificationService {
    @MainActor
    /// `readsLogs`: its logs are being read on their own (Settings, on by default), so the
    /// notification says so instead of asking for a tap that would start nothing.
    static func deviceConnected(name: String, readsLogs: Bool) {
        guard AppSettings.shared.notifyOnDeviceConnect else { return }
        let body = readsLogs
            ? String(format: NSLocalizedString("%@ is connected. Reading its crash logs…", bundle: .main,
                                               comment: "Plug notification while its logs are read on their own"), name)
            : name + NSLocalizedString(" is ready. Tap to pull crash logs.", bundle: .main, comment: "")
        send(
            title: NSLocalizedString("iPhone Connected", bundle: .main, comment: ""),
            body: body,
            id: "device-connected"
        )
    }

    @MainActor
    static func analysisComplete(count: Int, verdict: String) {
        guard AppSettings.shared.notifyOnAnalysisComplete else { return }
        let fmt = NSLocalizedString("Analysis Complete — %lld logs", bundle: .main, comment: "")
        send(
            title: String(format: fmt, count),
            body: verdict,
            id: "analysis-complete"
        )
    }

    private static func send(title: String, body: String, id: String) {
        // WHY: `UNUserNotificationCenter.current()` RAISES (uncaught NSException, process killed)
        // outside an app bundle — the test runner, `swift run`. Found by `DevicePlugTests`.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
