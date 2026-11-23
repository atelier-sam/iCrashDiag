import SwiftUI
@testable import iCrashDiag

/// A made-up iPhone for the capture bench and the page tests: every value is invented (serial,
/// IMEI, MAC), none comes from a customer. Shaped like an iPhone 15 on iOS 26 — component
/// serials not exposed, battery health estimated — so the page shows its three provenances.
enum WitnessDevice {

    static var report: DeviceReport {
        var r = DeviceReport.pending(udid: "00008120-000000000000TEST")
        r.pairing = .paired
        r.loaded = Set(DeviceReport.Group.allCases)
        r.identity = .init(
            name: .read("iPhone d'essai"), productType: .read("iPhone15,4"),
            marketingName: .read("iPhone 15"), modelNumber: .read("MTP03"), regionInfo: .read("ZD/A"),
            regulatoryModelNumber: .read("A3090"), hardwareModel: .read("D37AP"), color: .read("Noir"),
            serialNumber: .read("F00TEST0WITN"), imei: .read("350000000000006"),
            imei2: .read("350000000000014"), osVersion: .read("26.3.1"), buildVersion: .read("23D771330a"),
            baseband: .read("2.40.01"))
        r.battery = .init(
            level: .read(64), isCharging: .read(true), cycleCount: .read(412),
            designCapacity: .read(3349), nominalChargeCapacity: .read(2780), fullChargeCapacity: .read(2741),
            healthPercent: .estimated(83), healthBasis: .nominalChargeCapacity,
            temperatureCelsius: .read(29.4), voltageMillivolts: .read(4021),
            serialNumber: .unavailable(.notExposed(sinceIOS: "17.4")))
        r.storage = .init(total: .read(128_000_000_000), used: .estimated(91_400_000_000),
                          free: .read(36_600_000_000))
        r.security = .init(activationState: .read("Activated"), findMy: .read(true),
                           passcodeProtected: .read(true), supervised: .unavailable(.notExposed(sinceIOS: nil)))
        r.network = .init(wifiMAC: .read("f0:00:00:00:7e:57"), bluetoothMAC: .read("f0:00:00:00:7e:58"))
        r.parts = .notExposedSince174
        return r
    }

    /// Plugged, but the "Trust this computer?" alert is waiting on the iPhone.
    static var untrusted: DeviceReport {
        var r = DeviceReport.pending(udid: "00008120-000000000000TEST")
        r.pairing = .needsTrust
        return r
    }

    /// Trusted, identity read, the rest still on its way.
    static var reading: DeviceReport {
        var r = report
        r.loaded = [.identity]
        return r
    }

    /// Stands in for the live video in the bench: a lock screen's colours and clock.
    struct Screen: View {
        var body: some View {
            ZStack {
                LinearGradient(colors: [Color(red: 0.16, green: 0.20, blue: 0.38),
                                        Color(red: 0.46, green: 0.30, blue: 0.48),
                                        Color(red: 0.93, green: 0.55, blue: 0.42)],
                               startPoint: .top, endPoint: .bottom)
                VStack(spacing: 2) {
                    Text(verbatim: "lundi 23 novembre")
                        .font(.system(size: 11, weight: .semibold))
                    Text(verbatim: "9:41")
                        .font(.system(size: 50, weight: .semibold, design: .rounded))
                    Spacer()
                }
                .foregroundStyle(.white.opacity(0.92))
                .padding(.top, 46)
            }
        }
    }
}
