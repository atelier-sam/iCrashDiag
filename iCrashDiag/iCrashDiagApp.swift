import SwiftUI
import UserNotifications

@main
struct iCrashDiagApp: App {
    init() {
        // Must run before any bundle localization is resolved
        LocalizationShim.install()

        let code = UserDefaults.standard.string(forKey: "languageCode") ?? "auto"
        if code != "auto" {
            UserDefaults.standard.set([code], forKey: "AppleLanguages")
        } else {
            // "auto" = follow system. Remove any previously forced AppleLanguages so
            // Bundle.module falls back naturally to the OS locale (fr-FR, en-US, etc.).
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        }
    }

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var viewModel = AppViewModel()
    @State private var settings = AppSettings.shared
    @State private var showWhatsNew = false
    @State private var showPermissions = false
    @State private var usbMonitor = USBMonitor()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(viewModel)
                .preferredColorScheme(settings.colorScheme)
                .task { await onLaunch() }
                .sheet(isPresented: $showWhatsNew) {
                    if let entry = Changelog.current { WhatsNewView(entry: entry) }
                }
                .sheet(isPresented: $showPermissions) {
                    PermissionOnboardingView()
                }
                .onAppear {
                    // Finder / `open -a` items go to this window (see AppDelegate for why).
                    appDelegate.openHandler = { url in Task { await viewModel.open(url) } }
                }
        }
        .defaultSize(width: 1260, height: 780)
        // The rail and the pages reach the top edge; `WindowDragArea` moves the window.
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button {
                    viewModel.showsFolderPicker = true
                } label: {
                    Text("Import Folder…", bundle: .module)
                }
                .keyboardShortcut("o", modifiers: .command)
            }
        }
        // No scene claims opened items: AppDelegate hands them to the existing window. Without
        // this, SwiftUI still created a window per item even though the delegate handled it.
        .handlesExternalEvents(matching: [])

        // Native Settings window (Cmd+,)
        Settings {
            SettingsView()
                .environment(viewModel)
        }
    }

    // MARK: - Launch sequence

    private func onLaunch() async {
        // Validate license in background
        await viewModel.licenseService.validateOnLaunch()

        // Show in-app permission onboarding on first launch (never silently)
        if !settings.notificationPermissionAsked {
            let current = await UNUserNotificationCenter.current().notificationSettings()
            if current.authorizationStatus == .notDetermined {
                try? await Task.sleep(nanoseconds: 800_000_000) // let main window settle
                showPermissions = true
            } else {
                settings.notificationPermissionAsked = true
            }
        }

        // Knowledge base auto-update
        if settings.autoUpdateKB {
            let kbResult = await KnowledgeBaseManager().checkAndUpdate()
            if case .updated = kbResult {
                viewModel.reloadKnowledgeBase()
            }
        }

        // Real cases: the shops' cases, and own cases not yet accepted by the service.
        await viewModel.refreshCommunityCases()

        // What's New
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        if settings.lastSeenVersion != appVersion {
            settings.lastSeenVersion = appVersion
            // A build without notes (dev build between deliveries) shows nothing rather than the
            // notes of an older version.
            if Changelog.current != nil {
                try? await Task.sleep(nanoseconds: 600_000_000)
                showWhatsNew = true
            }
        }

        // USB polling
        if viewModel.usbAvailable && settings.usbPollingEnabled {
            await startUSBMonitor()
        }
    }

    private func startUSBMonitor() async {
        await usbMonitor.start(interval: 3.0)
        // The view model reads each iPhone (DeviceProbe) and owns the notification and the
        // automatic extraction. WHY no `listDevices` here any more: it ran a process on the
        // main actor at every unplug, and froze the window for up to its timeout.
        await usbMonitor.setCallbacks(
            onConnected: { @MainActor [self] udid in
                viewModel.usbAvailable = true
                viewModel.deviceEvent(.attached(udid))
            },
            onDisconnected: { @MainActor [self] udid in
                viewModel.deviceEvent(.detached(udid))
            }
        )
    }
}
