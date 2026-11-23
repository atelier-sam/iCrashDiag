import AVFoundation
import AppKit
import CoreMediaIO
import SwiftUI

// The iPhone's screen, live, over USB: the road QuickTime takes ("New Movie Recording").
//   1. CoreMediaIO property `kCMIOHardwarePropertyAllowScreenCaptureDevices = 1`, once, on the
//      system object: iOS devices then show up as capture devices;
//   2. the iPhone is an `AVCaptureDevice` of type `.external`, media type `.muxed` (audio+video),
//      usually 1-3 s after (1) or after the cable is plugged: we LISTEN for it, we never poll;
//   3. an `AVCaptureSession` with that device as input, shown by an `AVCaptureVideoPreviewLayer`.
// It needs neither Developer Mode nor a developer disk image, unlike `idevicescreenshot` (broken
// since iOS 17). Nothing here is documented by Apple for iOS screens (community sources only) and
// NONE of it is proven on a real iPhone: the state machine is tested with a fake backend.
//
// Alternatives rejected: ScreenCaptureKit (captures Mac windows/displays, not an iPhone);
// `idevicescreenshot` (needs a mounted developer image: unusable on iOS 17+).
//
// Layout of this file, from pure to impure:
//   MirrorState / MirrorMachine   pure state machine (tested)
//   CaptureBackend                what the machine asks of the outside world (faked in tests)
//   ScreenMirror                  the pump between the two, owned by the view model
//   AVFoundationCaptureBackend    the real thing (never touched by tests)
//   MirrorPreview                 the SwiftUI view

// MARK: - States

enum MirrorState: Sendable, Equatable {
    case idle
    /// Authorized (or about to be), listening for the iPhone to appear as a capture device.
    case waitingForDevice
    /// The system camera dialog is up (first use).
    case needsPermission
    /// Camera access refused or restricted: only System Settings can change it.
    case denied
    case live
    case failed(String)
}

enum CaptureAuthorization: Sendable, Equatable {
    case notDetermined, authorized, denied
}

struct CaptureDeviceInfo: Sendable, Equatable {
    let uniqueID: String
    let localizedName: String
}

/// Comparing a lockdown UDID ("00008110-001A2B3C4D5E801E", what `idevice_id -l` prints) with a
/// capture device's `uniqueID`, which may drop the dash or change the case.
enum CaptureDeviceMatching {
    static func normalize(_ udid: String) -> String {
        udid.uppercased().filter { $0 != "-" && !$0.isWhitespace }
    }

    /// Equality of normalized forms, NEVER a fuzzy or name match: with two "iPhone" plugged in,
    /// guessing would show a customer's screen on another customer's page (review HIGH 3).
    static func matches(uniqueID: String, udid: String) -> Bool {
        let wanted = normalize(udid)
        return !wanted.isEmpty && normalize(uniqueID) == wanted
    }
}

// MARK: - Pure machine

/// The mirror's decisions, with no I/O: events in, commands out.
struct MirrorMachine: Sendable, Equatable {

    enum Event: Sendable, Equatable {
        case start(udid: String)
        case authorization(CaptureAuthorization)
        case accessResult(granted: Bool)
        /// The capture devices (`.muxed`) visible now; sent at discovery start and on every
        /// connect / disconnect.
        case devices([CaptureDeviceInfo])
        /// The backend could not do its job (CoreMediaIO refused, missing Info.plist key…).
        case failure(String)
        case sessionStarted(deviceID: String)
        case sessionFailed(String)
        case stop
    }

    enum Command: Sendable, Equatable {
        case queryAuthorization
        case requestAccess
        case beginDiscovery
        case startSession(deviceID: String)
        case stopSession
        case endDiscovery
    }

    private(set) var state: MirrorState = .idle
    /// The UDID being mirrored (as given, not normalized).
    private(set) var targetUDID: String?
    /// The `uniqueID` of the capture device the session is starting on / running on.
    private(set) var sessionDeviceID: String?

    mutating func handle(_ event: Event) -> [Command] {
        switch event {
        case .start(let udid):
            guard !CaptureDeviceMatching.normalize(udid).isEmpty else {
                state = .failed("empty UDID")
                return []
            }
            // Same device, already working or waiting for the user: nothing to redo.
            if CaptureDeviceMatching.normalize(targetUDID ?? "") == CaptureDeviceMatching.normalize(udid),
               [.waitingForDevice, .needsPermission, .live].contains(state) { return [] }
            var commands: [Command] = state == .idle ? [] : [.stopSession, .endDiscovery]
            targetUDID = udid
            sessionDeviceID = nil
            state = .waitingForDevice
            commands.append(.queryAuthorization)
            return commands

        case .authorization(let status):
            guard targetUDID != nil, state == .waitingForDevice else { return [] }
            switch status {
            case .authorized:
                return [.beginDiscovery]
            case .notDetermined:
                state = .needsPermission
                return [.requestAccess]
            case .denied:
                state = .denied
                return []
            }

        case .accessResult(let granted):
            guard state == .needsPermission else { return [] }
            if granted {
                state = .waitingForDevice
                return [.beginDiscovery]
            }
            state = .denied
            return []

        case .devices(let devices):
            guard let target = targetUDID, state == .waitingForDevice || state == .live else { return [] }
            let match = devices.first { CaptureDeviceMatching.matches(uniqueID: $0.uniqueID, udid: target) }
            if let match {
                guard sessionDeviceID == nil else { return [] }
                sessionDeviceID = match.uniqueID
                return [.startSession(deviceID: match.uniqueID)]
            }
            // Nothing matches (yet, or any more: the phone was unplugged under a running session).
            guard sessionDeviceID != nil else { return [] }
            sessionDeviceID = nil
            state = .waitingForDevice
            return [.stopSession]

        case .failure(let message):
            guard state != .idle else { return [] }
            state = .failed(message)
            sessionDeviceID = nil
            return [.stopSession, .endDiscovery]

        case .sessionStarted(let deviceID):
            // A late answer for a session that was replaced or stopped is dropped.
            guard state == .waitingForDevice, sessionDeviceID == deviceID else { return [] }
            state = .live
            return []

        case .sessionFailed(let message):
            guard sessionDeviceID != nil else { return [] }
            state = .failed(message)
            sessionDeviceID = nil
            return [.stopSession, .endDiscovery]

        case .stop:
            guard state != .idle else { return [] }
            state = .idle
            targetUDID = nil
            sessionDeviceID = nil
            return [.stopSession, .endDiscovery]
        }
    }
}

// MARK: - Backend contract

/// What the machine needs from the system. Everything runs on the main actor; the real backend
/// moves blocking AVFoundation calls to its own serial queue and answers through
/// `eventHandler`. Tests use a fake: they NEVER touch the real one (`requestAccess` without
/// `NSCameraUsageDescription` kills the process, the test host included).
@MainActor
protocol CaptureBackend: AnyObject {
    /// Where events (access result, devices, session outcome) are delivered.
    var eventHandler: (@MainActor (MirrorMachine.Event) -> Void)? { get set }

    func authorizationStatus() -> CaptureAuthorization
    /// Shows the system camera dialog; the answer comes back as `.accessResult`.
    func requestAccess()
    /// Enables screen-capture devices, starts listening, and immediately sends `.devices` with
    /// the current list.
    func beginDiscovery()
    func startSession(deviceID: String)
    func stopSession()
    /// Stops listening (removes every observer).
    func endDiscovery()
    /// A layer showing the running session (nil when the backend has nothing to show).
    func makePreviewLayer() -> CALayer?
}

// MARK: - Controller

/// Pumps events through `MirrorMachine` and executes its commands on a `CaptureBackend`.
///
/// Deliberately NOT `@Observable`: `AppViewModel` is the only observable state holder (project
/// invariant). It owns one `ScreenMirror` and copies `state` through `onStateChange`.
/// Call `stop()` when the page disappears or the device is unplugged: the iPhone shows its
/// recording indicator as long as a session runs.
@MainActor
final class ScreenMirror {
    private(set) var state: MirrorState = .idle {
        didSet { if state != oldValue { onStateChange?(state) } }
    }
    /// The capture devices seen at the last discovery event. For diagnosing "waiting forever":
    /// the `uniqueID` format of an iPhone is not documented.
    private(set) var visibleDevices: [CaptureDeviceInfo] = []
    var onStateChange: (@MainActor (MirrorState) -> Void)?

    private var machine = MirrorMachine()
    private let backend: any CaptureBackend

    init(backend: any CaptureBackend = AVFoundationCaptureBackend()) {
        self.backend = backend
        backend.eventHandler = { [weak self] event in self?.dispatch(event) }
    }

    /// Mirrors the iPhone with this lockdown UDID (restarts if another one was mirrored).
    func start(udid: String) { dispatch(.start(udid: udid)) }

    func stop() { dispatch(.stop) }

    /// A new preview layer on the running session, for `MirrorPreview`.
    func makePreviewLayer() -> CALayer? { backend.makePreviewLayer() }

    private func dispatch(_ event: MirrorMachine.Event) {
        if case .devices(let devices) = event { visibleDevices = devices }
        let commands = machine.handle(event)
        state = machine.state
        for command in commands { perform(command) }
    }

    private func perform(_ command: MirrorMachine.Command) {
        switch command {
        case .queryAuthorization: dispatch(.authorization(backend.authorizationStatus()))
        case .requestAccess: backend.requestAccess()
        case .beginDiscovery: backend.beginDiscovery()
        case .startSession(let deviceID): backend.startSession(deviceID: deviceID)
        case .stopSession: backend.stopSession()
        case .endDiscovery:
            visibleDevices = []
            backend.endDiscovery()
        }
    }
}

// MARK: - Real backend (AVFoundation + CoreMediaIO)

/// Constructing it does nothing: no CoreMediaIO call, no authorization request, until the
/// machine asks. Not covered by tests (needs hardware and the camera permission).
@MainActor
final class AVFoundationCaptureBackend: CaptureBackend {
    var eventHandler: (@MainActor (MirrorMachine.Event) -> Void)?

    /// Every blocking AVCaptureSession call (`startRunning`/`stopRunning` can take seconds) goes
    /// through this serial queue; the session is owned by it.
    private let queue = DispatchQueue(label: "com.ateliersam.icrashdiag.screenmirror", qos: .userInitiated)
    private let box = CaptureSessionBox()
    private let discoveryObservers = ObserverBag()
    private let sessionObservers = ObserverBag()
    private var screenCaptureEnabled = false
    /// Bumped at every start/stop so an answer from a session that was replaced is dropped.
    private var sessionToken = 0

    func authorizationStatus() -> CaptureAuthorization {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .authorized
        case .notDetermined: return .notDetermined
        default: return .denied   // .denied, .restricted
        }
    }

    func requestAccess() {
        // WHY the guard: `requestAccess` without NSCameraUsageDescription in the Info.plist
        // TERMINATES the process (SIGABRT). A bundle built without the key, a `swift run`, a test
        // host: an error state is better than a dead app.
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else {
            eventHandler?(.failure("NSCameraUsageDescription is missing from Info.plist"))
            return
        }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            Task { @MainActor in self?.eventHandler?(.accessResult(granted: granted)) }
        }
    }

    func beginDiscovery() {
        if !screenCaptureEnabled {
            let status = Self.allowScreenCaptureDevices()
            guard status == noErr else {
                eventHandler?(.failure("CoreMediaIO refused screen capture devices (OSStatus \(status))"))
                return
            }
            screenCaptureEnabled = true
        }
        discoveryObservers.removeAll()
        // The iPhone appears with a delay after the switch or the cable: listen, never poll.
        // `queue: .main` + `assumeIsolated` (same pattern as AppViewModel's license observers).
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            discoveryObservers.add(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.publishDevices() }
            })
        }
        publishDevices()
    }

    func endDiscovery() {
        discoveryObservers.removeAll()
    }

    func startSession(deviceID: String) {
        sessionToken += 1
        let token = sessionToken
        sessionObservers.removeAll()
        let box = box
        sessionObservers.add(NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: box.session, queue: .main
        ) { [weak self] note in
            let message = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription ?? "capture session error"
            MainActor.assumeIsolated { self?.deliver(.sessionFailed(message), token: token) }
        })
        queue.async { [weak self] in
            do {
                guard let device = AVCaptureDevice(uniqueID: deviceID) else {
                    throw MirrorError.deviceNotFound
                }
                let input = try AVCaptureDeviceInput(device: device)
                try box.replaceInput(with: input)
                box.session.startRunning()
                guard box.session.isRunning else { throw MirrorError.sessionDidNotStart }
                Task { @MainActor in self?.deliver(.sessionStarted(deviceID: deviceID), token: token) }
            } catch {
                let message = error.localizedDescription
                Task { @MainActor in self?.deliver(.sessionFailed(message), token: token) }
            }
        }
    }

    func stopSession() {
        sessionToken += 1
        sessionObservers.removeAll()
        let box = box
        queue.async { box.tearDown() }
    }

    func makePreviewLayer() -> CALayer? {
        let layer = AVCaptureVideoPreviewLayer(session: box.session)
        layer.videoGravity = .resizeAspect
        return layer
    }

    // MARK: Private

    private func deliver(_ event: MirrorMachine.Event, token: Int) {
        guard token == sessionToken else { return }
        eventHandler?(event)
    }

    private func publishDevices() {
        let devices = Self.muxedDevices().map {
            CaptureDeviceInfo(uniqueID: $0.uniqueID, localizedName: $0.localizedName)
        }
        eventHandler?(.devices(devices))
    }

    /// `.external` + `.muxed` through a discovery session; the old `devices(for: .muxed)` as a
    /// fallback (deprecated, but it is what QuickTime-era sample code uses and it sometimes
    /// sees what the session does not). Only `.muxed` devices: a Continuity Camera iPhone is a
    /// video-only device and must not be taken for a screen.
    private static func muxedDevices() -> [AVCaptureDevice] {
        let session = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .muxed, position: .unspecified)
        let found = session.devices.filter { $0.hasMediaType(.muxed) }
        if !found.isEmpty { return found }
        return AVCaptureDevice.devices(for: .muxed)
    }

    /// `kCMIOHardwarePropertyAllowScreenCaptureDevices = 1` on the system object (global scope,
    /// main element). A process-wide switch; harmless to repeat, so done once per backend.
    private static func allowScreenCaptureDevices() -> OSStatus {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyAllowScreenCaptureDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var allow: UInt32 = 1
        return CMIOObjectSetPropertyData(
            CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &allow
        )
    }

    private enum MirrorError: LocalizedError {
        case deviceNotFound, sessionDidNotStart
        var errorDescription: String? {
            switch self {
            case .deviceNotFound: return "the iPhone is no longer available as a capture device"
            case .sessionDidNotStart: return "the capture session did not start (unlock the iPhone?)"
            }
        }
    }
}

/// `AVCaptureSession` is not `Sendable`. It lives in this box and is only configured, started
/// and stopped from the backend's serial queue; the main actor only reads `session` to attach a
/// preview layer (what Apple's sample code does).
private final class CaptureSessionBox: @unchecked Sendable {
    let session = AVCaptureSession()

    func replaceInput(with input: AVCaptureDeviceInput) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for old in session.inputs { session.removeInput(old) }
        guard session.canAddInput(input) else { throw NSError(domain: "ScreenMirror", code: 1, userInfo: [NSLocalizedDescriptionKey: "the capture session refused the iPhone as input"]) }
        session.addInput(input)
    }

    func tearDown() {
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        for old in session.inputs { session.removeInput(old) }
        session.commitConfiguration()
    }
}

/// Holds NotificationCenter tokens and removes them when emptied OR when it dies, so the
/// observers cannot outlive the backend (a `deinit` of a main-actor class cannot touch its
/// isolated state). Internal (not private) only so a test can prove the removal.
final class ObserverBag: @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [NSObjectProtocol] = []

    func add(_ token: NSObjectProtocol) { lock.withLock { tokens.append(token) } }

    func removeAll() {
        let old = lock.withLock { () -> [NSObjectProtocol] in
            defer { tokens.removeAll() }
            return tokens
        }
        for token in old { NotificationCenter.default.removeObserver(token) }
    }

    deinit { removeAll() }
}

// MARK: - View

/// The mirror's picture. The caller passes the state so SwiftUI re-runs `updateNSView` when it
/// changes: the layer is attached while `.live`, removed otherwise.
struct MirrorPreview: NSViewRepresentable {
    let mirror: ScreenMirror
    let state: MirrorState

    func makeNSView(context: Context) -> PreviewHostView { PreviewHostView() }

    func updateNSView(_ view: PreviewHostView, context: Context) {
        if state == .live {
            if !view.hasPreview { view.setPreview(mirror.makePreviewLayer()) }
        } else {
            view.setPreview(nil)
        }
    }

    static func dismantleNSView(_ view: PreviewHostView, coordinator: ()) {
        view.setPreview(nil)
    }
}

final class PreviewHostView: NSView {
    private var preview: CALayer?

    var hasPreview: Bool { preview != nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    func setPreview(_ layer: CALayer?) {
        preview?.removeFromSuperlayer()
        preview = layer
        if let layer {
            self.layer?.addSublayer(layer)
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview?.frame = bounds
        CATransaction.commit()
    }
}
