import Foundation
import QuartzCore
import Testing
@testable import iCrashDiag

/// The mirror's decisions are tested on `MirrorMachine` (pure) and through `ScreenMirror` with
/// a FAKE backend. Nothing here touches `AVFoundationCaptureBackend`: `requestAccess` without
/// `NSCameraUsageDescription` in the host's Info.plist kills the process, and a test run has
/// no such key. What stays unproven without an iPhone is listed in the delivery report.

@MainActor
final class FakeCaptureBackend: CaptureBackend {
    var eventHandler: (@MainActor (MirrorMachine.Event) -> Void)?
    var authorization: CaptureAuthorization = .authorized
    /// What `beginDiscovery` reports immediately (the real one does the same).
    var devicesAtDiscovery: [CaptureDeviceInfo] = []
    private(set) var calls: [String] = []

    func authorizationStatus() -> CaptureAuthorization { calls.append("authorizationStatus"); return authorization }
    func requestAccess() { calls.append("requestAccess") }
    func beginDiscovery() {
        calls.append("beginDiscovery")
        eventHandler?(.devices(devicesAtDiscovery))
    }
    func startSession(deviceID: String) { calls.append("startSession(\(deviceID))") }
    func stopSession() { calls.append("stopSession") }
    func endDiscovery() { calls.append("endDiscovery") }
    func makePreviewLayer() -> CALayer? { nil }

    /// What the system would push later: access answer, connect/disconnect, session outcome.
    func deliver(_ event: MirrorMachine.Event) { eventHandler?(event) }

    func count(_ call: String) -> Int { calls.filter { $0 == call }.count }
}

private let phoneA = "00008110-001A2B3C4D5E801E"
private let phoneB = "00008120-00AABBCCDDEEFF00"

private func capture(_ udid: String, name: String = "iPhone") -> CaptureDeviceInfo {
    CaptureDeviceInfo(uniqueID: udid, localizedName: name)
}

// MARK: - Matching

@Suite("ScreenMirror: appariement par UDID normalisé")
struct CaptureDeviceMatchingTests {

    @Test("dashes, case and spaces do not matter")
    func normalization() {
        #expect(CaptureDeviceMatching.normalize("00008110-001a2b3c4d5e801e") == "00008110001A2B3C4D5E801E")
        #expect(CaptureDeviceMatching.matches(uniqueID: "00008110001A2B3C4D5E801E", udid: phoneA))
        #expect(CaptureDeviceMatching.matches(uniqueID: "00008110-001a2b3c4d5e801e", udid: phoneA))
        #expect(CaptureDeviceMatching.matches(uniqueID: " 00008110-001A2B3C4D5E801E ", udid: phoneA))
    }

    @Test("another iPhone, a prefix, a name or an empty string never match")
    func neverFuzzy() {
        #expect(!CaptureDeviceMatching.matches(uniqueID: phoneB, udid: phoneA))
        #expect(!CaptureDeviceMatching.matches(uniqueID: "00008110", udid: phoneA))
        #expect(!CaptureDeviceMatching.matches(uniqueID: "iPhone d'essai", udid: phoneA))
        #expect(!CaptureDeviceMatching.matches(uniqueID: "", udid: ""))
        #expect(!CaptureDeviceMatching.matches(uniqueID: phoneA, udid: "  "))
    }
}

// MARK: - Observer bag (the real backend's way to not leak observers)

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() { lock.withLock { value += 1 } }
    var count: Int { lock.withLock { value } }
}

@Suite("ScreenMirror: les observateurs ne survivent pas")
struct ObserverBagTests {

    private func observe(_ name: Notification.Name, _ counter: Counter, in bag: ObserverBag) {
        bag.add(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in counter.increment() })
    }

    @Test("removeAll stops every observer, and can be called twice")
    func removeAll() {
        let name = Notification.Name("icrashdiag.test.observerbag.\(UUID().uuidString)")
        let counter = Counter()
        let bag = ObserverBag()
        observe(name, counter, in: bag)
        observe(name, counter, in: bag)
        NotificationCenter.default.post(name: name, object: nil)
        #expect(counter.count == 2)
        bag.removeAll()
        bag.removeAll()
        NotificationCenter.default.post(name: name, object: nil)
        #expect(counter.count == 2)
    }

    @Test("a bag that is dropped takes its observers with it")
    func deinitRemoves() {
        let name = Notification.Name("icrashdiag.test.observerbag.\(UUID().uuidString)")
        let counter = Counter()
        do {
            let bag = ObserverBag()
            observe(name, counter, in: bag)
            NotificationCenter.default.post(name: name, object: nil)
        }
        NotificationCenter.default.post(name: name, object: nil)
        #expect(counter.count == 1)
    }
}

// MARK: - Pure machine

@Suite("ScreenMirror: machine d'états pure")
struct MirrorMachineTests {

    private func started(authorization: CaptureAuthorization = .authorized) -> MirrorMachine {
        var m = MirrorMachine()
        _ = m.handle(.start(udid: phoneA))
        _ = m.handle(.authorization(authorization))
        return m
    }

    @Test("start asks for the authorization first and waits")
    func startQueriesAuthorization() {
        var m = MirrorMachine()
        #expect(m.handle(.start(udid: phoneA)) == [.queryAuthorization])
        #expect(m.state == .waitingForDevice && m.targetUDID == phoneA)
    }

    @Test("authorized: discovery begins, still waiting for the iPhone")
    func authorized() {
        var m = MirrorMachine()
        _ = m.handle(.start(udid: phoneA))
        #expect(m.handle(.authorization(.authorized)) == [.beginDiscovery])
        #expect(m.state == .waitingForDevice)
    }

    @Test("not determined: ask the system, state says so; granted resumes, refused is denied")
    func firstUse() {
        var granted = started(authorization: .notDetermined)
        #expect(granted.state == .needsPermission)
        #expect(granted.handle(.accessResult(granted: true)) == [.beginDiscovery])
        #expect(granted.state == .waitingForDevice)

        var refused = started(authorization: .notDetermined)
        #expect(refused.handle(.accessResult(granted: false)).isEmpty)
        #expect(refused.state == .denied)
    }

    @Test("denied or restricted at start: denied, no discovery")
    func deniedAtStart() {
        var m = MirrorMachine()
        _ = m.handle(.start(udid: phoneA))
        #expect(m.handle(.authorization(.denied)).isEmpty)
        #expect(m.state == .denied)
    }

    @Test("the matching device starts a session; the session answer makes it live")
    func deviceThenLive() {
        var m = started()
        #expect(m.handle(.devices([capture(phoneA)])) == [.startSession(deviceID: phoneA)])
        #expect(m.state == .waitingForDevice)
        #expect(m.handle(.sessionStarted(deviceID: phoneA)).isEmpty)
        #expect(m.state == .live)
    }

    @Test("no device yet: keep waiting, nothing started")
    func deviceNeverArrives() {
        var m = started()
        #expect(m.handle(.devices([])).isEmpty)
        #expect(m.state == .waitingForDevice)
    }

    @Test("ONLY another iPhone is visible: it is ignored, never mirrored")
    func otherDeviceIgnored() {
        var m = started()
        #expect(m.handle(.devices([capture(phoneB, name: "iPhone")])).isEmpty)
        #expect(m.state == .waitingForDevice && m.sessionDeviceID == nil)
    }

    @Test("two iPhones visible: the one with OUR udid is picked, whatever the order or the name")
    func rightOneAmongTwo() {
        var m = started()
        let commands = m.handle(.devices([capture(phoneB, name: "iPhone"), capture(phoneA.replacingOccurrences(of: "-", with: "").lowercased(), name: "iPhone")]))
        #expect(commands == [.startSession(deviceID: phoneA.replacingOccurrences(of: "-", with: "").lowercased())])
    }

    @Test("a second device list while the session runs does not start it again")
    func noDoubleSession() {
        var m = started()
        _ = m.handle(.devices([capture(phoneA)]))
        _ = m.handle(.sessionStarted(deviceID: phoneA))
        #expect(m.handle(.devices([capture(phoneA), capture(phoneB)])).isEmpty)
        #expect(m.state == .live)
    }

    @Test("the iPhone disappears while live: session stopped, back to waiting; it returns and starts again")
    func removedWhileLive() {
        var m = started()
        _ = m.handle(.devices([capture(phoneA)]))
        _ = m.handle(.sessionStarted(deviceID: phoneA))
        #expect(m.handle(.devices([])) == [.stopSession])
        #expect(m.state == .waitingForDevice)
        #expect(m.handle(.devices([capture(phoneA)])) == [.startSession(deviceID: phoneA)])
    }

    @Test("a late sessionStarted of a replaced or stopped session is dropped")
    func staleSessionStarted() {
        var m = started()
        _ = m.handle(.devices([capture(phoneA)]))
        _ = m.handle(.devices([]))                                     // phone gone before the answer
        #expect(m.handle(.sessionStarted(deviceID: phoneA)).isEmpty)
        #expect(m.state == .waitingForDevice)

        var stopped = started()
        _ = stopped.handle(.devices([capture(phoneA)]))
        _ = stopped.handle(.stop)
        #expect(stopped.handle(.sessionStarted(deviceID: phoneA)).isEmpty)
        #expect(stopped.state == .idle)
    }

    @Test("a session that fails ends the session and the discovery, state carries the message")
    func sessionFailure() {
        var m = started()
        _ = m.handle(.devices([capture(phoneA)]))
        #expect(m.handle(.sessionFailed("boom")) == [.stopSession, .endDiscovery])
        #expect(m.state == .failed("boom"))
    }

    @Test("a backend failure (no CoreMediaIO, missing key) is failed, from any working state")
    func backendFailure() {
        var m = MirrorMachine()
        #expect(m.handle(.failure("x")).isEmpty && m.state == .idle)   // nothing running: ignored
        _ = m.handle(.start(udid: phoneA))
        #expect(m.handle(.failure("camera usage description missing")) == [.stopSession, .endDiscovery])
        #expect(m.state == .failed("camera usage description missing"))
    }

    @Test("stop from any state returns to idle and releases everything; stop when idle does nothing")
    func stop() {
        var m = started()
        _ = m.handle(.devices([capture(phoneA)]))
        _ = m.handle(.sessionStarted(deviceID: phoneA))
        #expect(m.handle(.stop) == [.stopSession, .endDiscovery])
        #expect(m.state == .idle && m.targetUDID == nil && m.sessionDeviceID == nil)
        #expect(m.handle(.stop).isEmpty)
    }

    @Test("start for the SAME device (any spelling) while working is idempotent")
    func startIdempotent() {
        var m = started()
        #expect(m.handle(.start(udid: phoneA)).isEmpty)
        #expect(m.handle(.start(udid: phoneA.lowercased())).isEmpty)
        #expect(m.state == .waitingForDevice)
    }

    @Test("start for ANOTHER device tears the first down before waiting for the second")
    func restartOnOtherDevice() {
        var m = started()
        _ = m.handle(.devices([capture(phoneA)]))
        _ = m.handle(.sessionStarted(deviceID: phoneA))
        #expect(m.handle(.start(udid: phoneB)) == [.stopSession, .endDiscovery, .queryAuthorization])
        #expect(m.state == .waitingForDevice && m.targetUDID == phoneB && m.sessionDeviceID == nil)
        // The first phone is still in the list: it must not be picked for the second page.
        _ = m.handle(.authorization(.authorized))
        #expect(m.handle(.devices([capture(phoneA)])).isEmpty)
    }

    @Test("retry after a failure or a refusal is possible with the same UDID")
    func retryAfterFailure() {
        var m = started()
        _ = m.handle(.failure("x"))
        #expect(m.handle(.start(udid: phoneA)) == [.stopSession, .endDiscovery, .queryAuthorization])
        #expect(m.state == .waitingForDevice)

        var denied = MirrorMachine()
        _ = denied.handle(.start(udid: phoneA))
        _ = denied.handle(.authorization(.denied))
        #expect(denied.handle(.start(udid: phoneA)).contains(.queryAuthorization))
    }

    @Test("an empty UDID cannot be mirrored")
    func emptyUDID() {
        var m = MirrorMachine()
        #expect(m.handle(.start(udid: " ")).isEmpty)
        #expect(m.state == .failed("empty UDID"))
    }

    @Test("events that make no sense in the current state are ignored")
    func strayEvents() {
        var m = MirrorMachine()
        #expect(m.handle(.authorization(.authorized)).isEmpty)
        #expect(m.handle(.accessResult(granted: true)).isEmpty)
        #expect(m.handle(.devices([capture(phoneA)])).isEmpty)
        #expect(m.handle(.sessionFailed("x")).isEmpty)
        #expect(m.state == .idle)
    }
}

// MARK: - Controller with a fake backend

@MainActor
@Suite("ScreenMirror: contrôleur sur faux backend")
struct ScreenMirrorControllerTests {

    private func makeMirror(authorization: CaptureAuthorization = .authorized,
                            devices: [CaptureDeviceInfo] = []) -> (ScreenMirror, FakeCaptureBackend) {
        let backend = FakeCaptureBackend()
        backend.authorization = authorization
        backend.devicesAtDiscovery = devices
        return (ScreenMirror(backend: backend), backend)
    }

    @Test("authorized, the iPhone already visible: session started on exactly that device")
    func happyPath() {
        let (mirror, backend) = makeMirror(devices: [capture(phoneA)])
        mirror.start(udid: phoneA)
        #expect(backend.calls == ["authorizationStatus", "beginDiscovery", "startSession(\(phoneA))"])
        #expect(mirror.state == .waitingForDevice)
        backend.deliver(.sessionStarted(deviceID: phoneA))
        #expect(mirror.state == .live)
    }

    @Test("camera access refused: denied, discovery never begins, no session")
    func denied() {
        let (mirror, backend) = makeMirror(authorization: .denied, devices: [capture(phoneA)])
        mirror.start(udid: phoneA)
        #expect(mirror.state == .denied)
        #expect(backend.count("beginDiscovery") == 0 && backend.count("startSession(\(phoneA))") == 0)
    }

    @Test("first use: the dialog is requested once, a grant begins discovery and finds the phone")
    func firstUseGranted() {
        let (mirror, backend) = makeMirror(authorization: .notDetermined, devices: [capture(phoneA)])
        mirror.start(udid: phoneA)
        #expect(mirror.state == .needsPermission)
        #expect(backend.count("requestAccess") == 1 && backend.count("beginDiscovery") == 0)
        backend.deliver(.accessResult(granted: true))
        #expect(backend.count("beginDiscovery") == 1)
        #expect(backend.calls.last == "startSession(\(phoneA))")
        backend.deliver(.sessionStarted(deviceID: phoneA))
        #expect(mirror.state == .live)
    }

    @Test("first use refused in the dialog: denied")
    func firstUseRefused() {
        let (mirror, backend) = makeMirror(authorization: .notDetermined)
        mirror.start(udid: phoneA)
        backend.deliver(.accessResult(granted: false))
        #expect(mirror.state == .denied)
        #expect(backend.count("beginDiscovery") == 0)
    }

    @Test("the iPhone never shows up as a capture device: stays waiting, no session, devices exposed for diagnosis")
    func neverArrives() {
        let (mirror, backend) = makeMirror(devices: [capture(phoneB, name: "Autre iPhone")])
        mirror.start(udid: phoneA)
        #expect(mirror.state == .waitingForDevice)
        #expect(backend.calls.allSatisfy { !$0.hasPrefix("startSession") })
        #expect(mirror.visibleDevices == [capture(phoneB, name: "Autre iPhone")])
    }

    @Test("the iPhone arrives after a while: the session starts then")
    func arrivesLater() {
        let (mirror, backend) = makeMirror()
        mirror.start(udid: phoneA)
        #expect(backend.count("startSession(\(phoneA))") == 0)
        backend.deliver(.devices([capture(phoneA.lowercased().replacingOccurrences(of: "-", with: ""))]))
        #expect(backend.calls.last == "startSession(\(phoneA.lowercased().replacingOccurrences(of: "-", with: "")))")
    }

    @Test("the iPhone is unplugged while live: session stopped, back to waiting, not failed")
    func removedWhileLive() {
        let (mirror, backend) = makeMirror(devices: [capture(phoneA)])
        mirror.start(udid: phoneA)
        backend.deliver(.sessionStarted(deviceID: phoneA))
        backend.deliver(.devices([]))
        #expect(mirror.state == .waitingForDevice)
        #expect(backend.calls.last == "stopSession")
        #expect(backend.count("endDiscovery") == 0)       // still listening: it may come back
    }

    @Test("a stale sessionStarted after stop() does not bring the mirror back to life")
    func staleAfterStop() {
        let (mirror, backend) = makeMirror(devices: [capture(phoneA)])
        mirror.start(udid: phoneA)
        mirror.stop()
        backend.deliver(.sessionStarted(deviceID: phoneA))
        #expect(mirror.state == .idle)
    }

    @Test("stop() stops the session AND the discovery (no observer left behind), and forgets the device list")
    func cleanStop() {
        let (mirror, backend) = makeMirror(devices: [capture(phoneA)])
        mirror.start(udid: phoneA)
        backend.deliver(.sessionStarted(deviceID: phoneA))
        mirror.stop()
        #expect(mirror.state == .idle)
        #expect(backend.calls.suffix(2) == ["stopSession", "endDiscovery"])
        #expect(mirror.visibleDevices.isEmpty)
        mirror.stop()                                      // idempotent
        #expect(backend.count("endDiscovery") == 1)
    }

    @Test("a failure reported by the backend stops everything and says why")
    func backendFailure() {
        let (mirror, backend) = makeMirror(devices: [capture(phoneA)])
        mirror.start(udid: phoneA)
        backend.deliver(.sessionFailed("the capture session did not start"))
        #expect(mirror.state == .failed("the capture session did not start"))
        #expect(backend.calls.suffix(2) == ["stopSession", "endDiscovery"])
    }

    @Test("switching to another iPhone releases the first before listening for the second")
    func switchDevice() {
        let (mirror, backend) = makeMirror(devices: [capture(phoneA)])
        mirror.start(udid: phoneA)
        backend.deliver(.sessionStarted(deviceID: phoneA))
        let before = backend.calls.count
        mirror.start(udid: phoneB)
        let after = Array(backend.calls[before...])
        #expect(after.starts(with: ["stopSession", "endDiscovery", "authorizationStatus", "beginDiscovery"]))
        #expect(!after.contains("startSession(\(phoneA))"))     // phone A is listed but is not the target
        #expect(mirror.state == .waitingForDevice)
    }

    @Test("onStateChange reports each real change once, in order")
    func stateChanges() {
        let (mirror, backend) = makeMirror(devices: [capture(phoneA)])
        var seen: [MirrorState] = []
        mirror.onStateChange = { seen.append($0) }
        mirror.start(udid: phoneA)
        backend.deliver(.sessionStarted(deviceID: phoneA))
        backend.deliver(.devices([capture(phoneA), capture(phoneB)]))   // no change
        mirror.stop()
        #expect(seen == [.waitingForDevice, .live, .idle])
    }

    @Test("starting twice on the same device does not open a second discovery")
    func startTwice() {
        let (mirror, backend) = makeMirror(devices: [capture(phoneA)])
        mirror.start(udid: phoneA)
        mirror.start(udid: phoneA)
        #expect(backend.count("beginDiscovery") == 1)
    }

    @Test("a controller without a backend event handler leak: dropping it does not keep the backend calling back")
    func noRetainCycle() {
        let backend = FakeCaptureBackend()
        weak var weakMirror: ScreenMirror?
        do {
            let mirror = ScreenMirror(backend: backend)
            weakMirror = mirror
            mirror.start(udid: phoneA)
        }
        #expect(weakMirror == nil)
        backend.deliver(.devices([capture(phoneA)]))      // must not crash nor call a dead mirror
    }
}
