import SwiftUI

/// Everything the cable reads of the plugged iPhone, one panel per group (battery, storage,
/// security, identity, parts), and the panels that stand in for its logs' verdict until they
/// are read (`PairingPanel`, `ReadingPanel`, `LogsPanel`). The page that holds them is
/// `PhonePage`, the same page as the synthesis of its logs.
///
/// WHY device-first (Sam, 2026-11-23): « sur un iPhone il y a une seule chose… je trouve
/// dommage qu'on n'analyse que les logs et pas l'appareil en lui-même… afficher tous les
/// détails liés à ses composants, absolument tout ».
///
/// WHY panels (the same evening): « il faut quand même avoir pas mal de panneaux et des
/// bordures pour bien voir les choses ». Built of the synthesis' own panels (`PageGrammar.swift`).
///
/// WHY provenance is said only when it is not "read": every value of the page comes from the
/// iPhone unless marked; a "lu" tag on thirty rows would be noise, an "estimé" or a
/// "non lisible depuis iOS 17.4" on the three that need it is information.
struct DevicePanels: View {
    let report: DeviceReport

    // MARK: - Header texts

    /// Where an iPhone not yet trusted stands, for the page's chip. Nil once trusted: the chip
    /// then tells about its logs (`PhonePage`).
    static func pairingState(_ pairing: PairingState) -> (text: Text, colour: Color)? {
        switch pairing {
        case .paired: return nil
        case .checking: return (Text("Being read…", bundle: .module), Color.inkFaint)
        case .needsTrust: return (Text("Waiting for Trust", bundle: .module), Color.accent)
        case .locked: return (Text("Locked", bundle: .module), Color.accent)
        case .failed: return (Text("Not answering", bundle: .module), Theme.critical.color)
        }
    }

    /// "iPhone SE (2nd generation), iOS 26.3.1 (23D8133)".
    static func subtitle(_ report: DeviceReport) -> Text? {
        let parts = [report.name != nil ? report.modelName : nil,
                     report.osVersion.map { v in report.buildVersion.map { "iOS \(v) (\($0))" } ?? "iOS \(v)" }]
            .compactMap { $0 }
        return parts.isEmpty ? nil : Text(verbatim: parts.joined(separator: ", "))
    }

    // MARK: - Panels

    /// Two columns when the page is wide enough, one otherwise (a 1000-pt window).
    /// WHY ideal widths of 290 and 310: `ViewThatFits` compares IDEAL sizes, and the right side
    /// of a 1280-pt window is about 700 pt wide; without them the identity rows' unwrapped
    /// width made two columns "not fit" and the page fell back to one long column.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: PageMetrics.gap) {
                VStack(spacing: PageMetrics.gap) { batteryPanel; storagePanel; securityPanel }
                    .frame(minWidth: 280, idealWidth: 290, maxWidth: .infinity)
                VStack(spacing: PageMetrics.gap) { identityPanel; partsPanel }
                    .frame(minWidth: 300, idealWidth: 310, maxWidth: .infinity)
            }
            VStack(spacing: PageMetrics.gap) { batteryPanel; storagePanel; identityPanel; securityPanel; partsPanel }
        }
    }

    private var batteryPanel: some View {
        let b = report.battery
        return DevicePanel(title: Text("Battery", bundle: .module), systemImage: "battery.75percent",
                           isLoading: !report.loaded.contains(.battery)) {
            if let health = b.healthPercent.value {
                Gauge(value: "\(health) %",
                      caption: Text("health", bundle: .module),
                      isEstimated: b.healthPercent.provenance == .estimated,
                      fraction: Double(health) / 100,
                      colour: health >= 80 ? Theme.healthy.color : Theme.hardware.color)
                    .help(Text("Computed from the capacities the battery reports: Settings may differ by a point or two.", bundle: .module))
            } else {
                ValueRow(label: Text("Health", bundle: .module), value: b.healthPercent) { "\($0) %" }
            }
            ValueRow(label: Text("Charge cycles", bundle: .module), value: b.cycleCount) { "\($0)" }
            ValueRow(label: Text("Charge level", bundle: .module), value: b.level) { level in
                b.isCharging.value == true ? uiString("%lld %%, charging", Int64(level)) : "\(level) %"
            }
            ValueRow(label: Text("Design capacity", bundle: .module), value: b.designCapacity) { "\($0) mAh" }
            ValueRow(label: Text("Full charge capacity", bundle: .module),
                     value: b.healthBasis == .fullChargeCapacity ? b.fullChargeCapacity : b.nominalChargeCapacity) { "\($0) mAh" }
            ValueRow(label: Text("Temperature", bundle: .module), value: b.temperatureCelsius) {
                $0.formatted(.number.precision(.fractionLength(1))) + " °C"
            }
            ValueRow(label: Text("Voltage", bundle: .module), value: b.voltageMillivolts) {
                (Double($0) / 1000).formatted(.number.precision(.fractionLength(2))) + " V"
            }
        }
    }

    private var storagePanel: some View {
        let s = report.storage
        return DevicePanel(title: Text("Storage", bundle: .module), systemImage: "internaldrive",
                           isLoading: !report.loaded.contains(.storage)) {
            if let total = s.total.value, let used = s.used.value, total > 0 {
                Gauge(value: Self.bytes(used),
                      caption: Text(verbatim: uiString("used of %@", Self.bytes(total))),
                      isEstimated: s.used.provenance == .estimated,
                      fraction: Double(used) / Double(total),
                      colour: Color.accent)
                    .help(Text("The capacity on the box minus the free space: iOS counts its own system apart.", bundle: .module))
                ValueRow(label: Text("Free", bundle: .module), value: s.free) { Self.bytes($0) }
            } else {
                ValueRow(label: Text("Capacity", bundle: .module), value: s.total) { Self.bytes($0) }
                ValueRow(label: Text("Used", bundle: .module), value: s.used) { Self.bytes($0) }
                ValueRow(label: Text("Free", bundle: .module), value: s.free) { Self.bytes($0) }
            }
        }
    }

    private var securityPanel: some View {
        let s = report.security
        return DevicePanel(title: Text("Security", bundle: .module), systemImage: "lock.shield",
                           isLoading: !report.loaded.contains(.security)) {
            ValueRow(label: Text("Activation", bundle: .module), value: s.activationState) { Self.activation($0) }
            ValueRow(label: Text("Find My", bundle: .module), value: s.findMy) { uiString($0 ? "On" : "Off") }
            ValueRow(label: Text("Passcode", bundle: .module), value: s.passcodeProtected) {
                uiString($0 ? "Asked" : "Not asked")
            }
            ValueRow(label: Text("Supervised (MDM)", bundle: .module), value: s.supervised) { uiString($0 ? "Yes" : "No") }
        }
    }

    private var identityPanel: some View {
        let i = report.identity
        let n = report.network
        return DevicePanel(title: Text("Identity", bundle: .module), systemImage: "iphone",
                           isLoading: !report.loaded.contains(.identity)) {
            ValueRow(label: Text("Model", bundle: .module), value: i.marketingName) { $0 }
            ValueRow(label: Text("Model number", bundle: .module), text: i.modelNumberWithRegion, fallback: i.modelNumber)
            ValueRow(label: Text("Regulatory model", bundle: .module), value: i.regulatoryModelNumber) { $0 }
            ValueRow(label: Text("Identifier", bundle: .module), value: i.productType) { pt in
                i.hardwareModel.value.map { "\(pt), \($0)" } ?? pt
            }
            ValueRow(label: Text("Colour", bundle: .module), value: i.color) { $0 }
            ValueRow(label: Text("Serial number", bundle: .module), value: i.serialNumber, monospaced: true) { $0 }
            ValueRow(label: Text("IMEI", bundle: .module), value: i.imei, monospaced: true) { $0 }
            if i.imei2.isAvailable {
                ValueRow(label: Text("IMEI 2", bundle: .module), value: i.imei2, monospaced: true) { $0 }
            }
            ValueRow(label: Text("Modem firmware", bundle: .module), value: i.baseband) { $0 }
            ValueRow(label: Text("Wi-Fi address", bundle: .module), value: n.wifiMAC, monospaced: true) { $0 }
            ValueRow(label: Text("Bluetooth address", bundle: .module), value: n.bluetoothMAC, monospaced: true) { $0 }
        }
    }

    private var partsPanel: some View {
        let p = report.parts
        let rows: [(Text, DeviceValue<String>)] = [
            (Text("Screen", bundle: .module), p.display), (Text("Camera", bundle: .module), p.camera),
            (Text("Face ID / Touch ID", bundle: .module), p.faceID), (Text("Battery", bundle: .module), p.battery),
            (Text("Logic board", bundle: .module), p.logicBoard),
        ]
        let noneReadable = rows.allSatisfy { !$0.1.isAvailable }
        return DevicePanel(title: Text("Parts", bundle: .module), systemImage: "cpu",
                           isLoading: !report.loaded.contains(.parts)) {
            if noneReadable, case .unavailable(.notExposed(let since)) = p.display.provenance {
                // One sentence instead of five "unreadable" rows, and where to look instead.
                VStack(alignment: .leading, spacing: 6) {
                    Text(since.map { uiString("Apple no longer gives the serial numbers of the parts over the cable since iOS %@.", $0) }
                         ?? uiString("This iPhone does not give the serial numbers of its parts over the cable."))
                        .font(.system(size: 13))
                        .foregroundStyle(Color.ink)
                    Text("On the iPhone: Settings › General › About › Parts and Service History.", bundle: .module)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.inkSoft)
                }
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
                // WHY an IDEAL width: unwrapped, the sentence's ideal width made the two-column
                // layout "not fit" in `ViewThatFits` (which measures ideal sizes), and the page
                // fell back to one long column. A max width alone does not bound an ideal size.
                .frame(idealWidth: 260, maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    ValueRow(label: row.0, value: row.1, monospaced: true) { $0 }
                }
            }
        }
    }

    // MARK: - Formatting

    private static func bytes(_ count: Int64) -> String { DeviceFormat.bytes(count) }

    static func activation(_ state: String) -> String {
        switch state {
        case "Activated", "FactoryActivated": return uiString("Activated")
        case "Unactivated": return uiString("Not activated")
        default: return state
        }
    }

    /// Height / width of the screen, so the frame matches the iPhone before the first video
    /// frame: 16:9 for the Home-button iPhones (SE, 8 and older), 19.5:9 for the others.
    static func screenAspect(productType: String?) -> CGFloat {
        let homeButton: Set<String> = ["iPhone12,8", "iPhone14,6", "iPhone10,1", "iPhone10,4",
                                       "iPhone10,2", "iPhone10,5", "iPhone9,1", "iPhone9,3",
                                       "iPhone9,2", "iPhone9,4", "iPhone8,1", "iPhone8,2", "iPhone8,4"]
        guard let productType else { return 19.5 / 9 }
        return homeButton.contains(productType) ? 16.0 / 9 : 19.5 / 9
    }
}

// MARK: - Logs

/// In place of the verdict while the trusted iPhone's logs are not read: automatic reading off
/// (Settings), a failed extraction, or another folder opened since.
struct LogsPanel: View {
    @Environment(AppViewModel.self) private var viewModel
    let udid: String

    /// The button beside the text when the panel is wide enough, under it otherwise.
    /// WHY `ViewThatFits` (capture of 2026-11-23, 1000-pt window): in one row the sentence
    /// wrapped on four lines and the button was cut.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                summary
                Spacer(minLength: 8)
                action
            }
            VStack(alignment: .leading, spacing: 12) {
                summary
                action.padding(.leading, 46)
            }
        }
        .surface(padding: 16)
        .accessibilityElement(children: .contain)
    }

    private var summary: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(Color.inkSoft)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Crash logs not read yet", bundle: .module)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.ink)
                Text("Read them to explain the restarts and faults of this iPhone.", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var action: some View {
        Button {
            Task { await viewModel.pullFromUSB(udid: udid) }
        } label: {
            Text("Read its logs", bundle: .module)
        }
        .buttonStyle(PrimaryButtonStyle())
        .fixedSize()
        .disabled(viewModel.isLoading)
    }
}

/// In place of the verdict while the iPhone's logs are copied and analysed: what is being done
/// and how far, so plugging an iPhone never hides the window behind a loading curtain.
struct ReadingPanel: View {
    @Environment(AppViewModel.self) private var viewModel

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ProgressView()
                .controlSize(.regular)
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 8) {
                Text("Reading its crash logs…", bundle: .module)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                detail
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                if case .parsing = viewModel.loadingStage {
                    ProgressView(value: viewModel.loadingProgress)
                        .progressViewStyle(.linear)
                        .tint(Color.accent)
                        .frame(maxWidth: 320)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .surface(padding: 22)
        .accessibilityElement(children: .combine)
    }

    /// What the reading is at: copying from the iPhone, reading the files, the verdict.
    private var detail: Text {
        switch viewModel.loadingStage {
        case .parsing(let index, let total, _):
            return Text("Logs read: \(index) / \(total)", bundle: .module)
        case .analyzing, .done:
            return Text("Building the verdict…", bundle: .module)
        case .idle, .scanning:
            return Text("Copying the logs from the iPhone. They stay on it.", bundle: .module)
        }
    }
}

// MARK: - Pairing

/// The page's first panel while the Mac is not trusted: what to do on the iPhone.
struct PairingPanel: View {
    @Environment(AppViewModel.self) private var viewModel
    let udid: String
    let state: PairingState
    @State private var isAsking = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if state == .checking {
                ProgressView().controlSize(.regular).frame(width: 40, height: 40)
            } else {
                IconTile(systemName: icon, color: state.isFailure ? Theme.critical.color : Color.accent, size: 40)
            }
            VStack(alignment: .leading, spacing: 8) {
                title
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.ink)
                detail
                    .font(.system(size: 13))
                    .foregroundStyle(Color.inkSoft)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                action
                    .padding(.top, 6)
            }
        }
        .surface(padding: 22)
    }

    private var icon: String {
        switch state {
        case .needsTrust: return "hand.raised"
        case .locked: return "lock"
        case .failed: return "exclamationmark.triangle"
        case .checking, .paired: return "iphone"
        }
    }

    /// WHY a button and no automatic request: the probe never pairs by itself, so a customer's
    /// iPhone only shows "Trust this computer?" when the technician asks for it here.
    @ViewBuilder
    private var action: some View {
        switch state {
        case .needsTrust, .locked:
            Button {
                isAsking = true
                Task {
                    await viewModel.askToTrust(udid: udid)
                    isAsking = false
                }
            } label: {
                Text("Ask the iPhone", bundle: .module)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(isAsking)
        case .failed:
            Button {
                viewModel.deviceEvent(.reprobe(udid))
            } label: {
                Text("Read it again", bundle: .module)
            }
            .buttonStyle(HeaderButtonStyle())
        case .checking, .paired:
            EmptyView()
        }
    }

    private var title: Text {
        switch state {
        case .checking: return Text("Reading the iPhone…", bundle: .module)
        case .needsTrust: return Text("This Mac is not trusted yet", bundle: .module)
        case .locked: return Text("Unlock the iPhone", bundle: .module)
        case .failed: return Text("The iPhone does not answer", bundle: .module)
        case .paired: return Text(verbatim: "")
        }
    }

    private var detail: Text {
        switch state {
        case .checking: return Text("Identity, battery, storage and security appear in a few seconds.", bundle: .module)
        case .needsTrust: return Text("Ask the iPhone, then tap Trust on it and enter its passcode. Its details appear here on their own.", bundle: .module)
        case .locked: return Text("Enter its passcode, then tap Trust if it asks. Its details appear here on their own.", bundle: .module)
        case .failed(let message): return Text(verbatim: uiString("Unplug it and plug it in again. Detail: %@", message))
        case .paired: return Text(verbatim: "")
        }
    }
}

private extension PairingState {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

// MARK: - Building blocks

/// A panel of the device page. Not read yet, it shows bars of the well's cream where its values
/// will be.
private struct DevicePanel<Content: View>: View {
    let title: Text
    let systemImage: String
    var isLoading = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        Panel(title: title, systemImage: systemImage) {
            if isLoading {
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(0..<3, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.well)
                            .frame(width: [170, 130, 150][i], height: 10)
                    }
                }
                .accessibilityLabel(Text("Reading…", bundle: .module))
            } else {
                VStack(alignment: .leading, spacing: 8) { content() }
            }
        }
    }
}

/// "83 %  health  estimated" over a bar: the figure a technician checks first in a panel.
private struct Gauge: View {
    let value: String
    let caption: Text
    var isEstimated = false
    let fraction: Double
    let colour: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(verbatim: value)
                    .font(.system(size: 24, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.ink)
                caption
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.inkSoft)
                if isEstimated { ProvenanceTag(text: Text("estimated", bundle: .module)) }
            }
            Bar(fraction: fraction, colour: colour)
        }
        .padding(.bottom, 6)
        .accessibilityElement(children: .combine)
    }
}

/// "Label ........ value", the value selectable, and its provenance when it is not "read".
private struct ValueRow: View {
    let label: Text
    let shown: String?
    let provenance: Provenance
    var monospaced = false

    init<V>(label: Text, value: DeviceValue<V>, monospaced: Bool = false, format: (V) -> String) {
        self.label = label
        self.shown = value.value.map(format)
        self.provenance = value.provenance
        self.monospaced = monospaced
    }

    /// A value assembled from several readings (model number + region): shown when known, else
    /// the provenance of the main reading.
    init(label: Text, text: String?, fallback: DeviceValue<String>) {
        self.label = label
        self.shown = text
        self.provenance = text == nil ? fallback.provenance : .read
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            label
                .font(.system(size: 12.5))
                .foregroundStyle(Color.inkSoft)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 8)
            if let shown {
                HStack(spacing: 6) {
                    if provenance == .estimated { ProvenanceTag(text: Text("estimated", bundle: .module)) }
                    Text(verbatim: shown)
                        .font(.system(size: 13, weight: .medium, design: monospaced ? .monospaced : .default))
                        .foregroundStyle(Color.ink)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } else {
                Text(verbatim: Self.reason(provenance))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.inkFaint)
                    .lineLimit(1)
                    .help(Text(verbatim: Self.detail(provenance) ?? ""))
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func reason(_ provenance: Provenance) -> String {
        guard case .unavailable(let reason) = provenance else { return "" }
        switch reason {
        case .notPaired: return uiString("Mac not trusted")
        case .lockedDevice: return uiString("iPhone locked")
        case .notExposed(let since?): return uiString("Not given since iOS %@", since)
        // WHY not "Not on this iPhone": the probe cannot tell a value the phone lacks (IMEI of a
        // Wi-Fi iPad) from one it does not hand over (supervision): it only knows it got none.
        case .notExposed(nil): return uiString("Not given")
        case .failed: return uiString("Unreadable")
        }
    }

    static func detail(_ provenance: Provenance) -> String? {
        if case .unavailable(.failed(let message)) = provenance { return message }
        return nil
    }
}

/// "estimé": a value we computed from readings, never Apple's own figure.
struct ProvenanceTag: View {
    let text: Text

    var body: some View {
        text
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(Theme.calm.color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Theme.calm.color.opacity(0.12), in: Capsule())
    }
}

/// A 4-pt progress line: the well's cream, the part filled in colour.
private struct Bar: View {
    let fraction: Double
    let colour: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.well)
                Capsule().fill(colour)
                    .frame(width: max(4, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 4)
    }
}

enum DeviceFormat {
    /// "128 GB" as the box says it: decimal units, as Apple counts capacity.
    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}

// MARK: - Phone frame

/// A phone drawn around the live screen: a dark body in both themes, as the real object; wide
/// bezels above and below the screen for the Home-button iPhones (16:9), thin ones otherwise.
/// WHY a warm near-black and not the former blue-black: on the cream a cold body read as a
/// pasted picture.
struct PhoneFrame<Content: View>: View {
    let width: CGFloat
    /// Screen height / width.
    let aspectRatio: CGFloat
    @ViewBuilder var content: () -> Content

    private var hasHomeButton: Bool { aspectRatio < 2 }

    var body: some View {
        let side: CGFloat = hasHomeButton ? 12 : 9
        let screenWidth = width - side * 2
        let vertical: CGFloat = hasHomeButton ? width * 0.2 : side
        content()
            .frame(width: screenWidth, height: screenWidth * aspectRatio)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: hasHomeButton ? 3 : screenWidth * 0.12, style: .continuous))
            .padding(.horizontal, side)
            .padding(.vertical, vertical)
            .background {
                RoundedRectangle(cornerRadius: hasHomeButton ? width * 0.17 : width * 0.15, style: .continuous)
                    .fill(Color(nsColor: ThemeToken.make(0x221C16)))
                    .shadow(color: Color(nsColor: ThemeToken.make(0x2A1F14)).opacity(0.22), radius: 22, y: 12)
            }
            .overlay(alignment: .bottom) {
                if hasHomeButton {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1.5)
                        .frame(width: width * 0.15, height: width * 0.15)
                        .padding(.bottom, (vertical - width * 0.15) / 2)
                }
            }
            .accessibilityElement(children: .contain)
    }
}
