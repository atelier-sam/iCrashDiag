import Foundation
@testable import iCrashDiag

/// Synthetic .ips files. No customer data: panic reasons are public fault signatures and the
/// header is the generic block iOS appends to every panic.
enum Fixtures {

    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static var bundledKnowledge: URL { repoRoot.appendingPathComponent("iCrashDiag/Resources/knowledge", isDirectory: true) }

    static let knowledgeBase = KnowledgeBase(directory: bundledKnowledge)

    /// Fixed header present in every kernel panic (iOS 26-27). Contains "secure boot?" and
    /// "iBoot version" — the lines that used to make every panic a "Secure Boot failure".
    static let panicHeader = """
    Debugger message: panic
    Memory ID: 0x6
    OS release type: User
    OS version: 23A341
    Kernel version: Darwin Kernel Version 25.0.0: Mon Aug 25 21:16:00 PDT 2025; root:xnu-12377.1.9~3/RELEASE_ARM64_T8140
    Fileset Kernelcache UUID: 00000000000000000000000000000000
    Kernel UUID: 00000000-0000-0000-0000-000000000000
    iBoot version: iBoot-13822.0.0
    iBoot Stage 2 version: iBoot-13822.0.0
    secure boot?: YES
    roots installed: 0
    Paniclog version: 15
    Kernel slide:      0x0000000000000000
    Epoch Time:        sec       usec
    Zone info:
    CORE 0 PVH locks held: None
    Panicked task 0xffffffe000000000: 0 pages, 400 threads: pid 0: kernel_task
    Kernel Extensions in backtrace:
             com.apple.driver.AppleSMC(1.0)[00000000-0000-0000-0000-000000000000]@0xfffffff000000000->0xfffffff000001000

    last started kext at 1234: com.apple.driver.AppleSEPKeyStore 2 (addr 0xfffffff000000000, size 1000)
    loaded kexts:
    com.apple.driver.AppleSEPKeyStore\t2
    com.apple.iokit.IOSecureBootFamily\t1
    """

    /// iPhone 16 SMC battery-path panic (public signature, also seen on iFixit for iPhone 16 Plus).
    static let smcBatteryReason = """
    panic(cpu 0 caller 0xfffffff000000000): SMC PANIC - ASSERT: target/d47a/target.cpp:249: 0, SMC BSC failure, TB0T SBAP
    spreadsheet ver(*10) 110
    S.sensor array 0 - 7 is 169, 0, 0, 0, 0, 0, 0
    F.sensor array 0 - 1 is 0

    """

    /// Witness — customer iPhone 15 (iPhone15,4, iOS 18.6.2), 250 identical panics in 3 days,
    /// 2026-11-29 → 12-01. Reason lines only (no CrashReporter key, incident or device name: the
    /// repository is public). The wireless charge coil (iFixit iPhone 15 table). 1.3.1 said
    /// "proximity sensor", 1.4.0 before the reference table said "software, 77 %".
    static let smcCoilIPhone15Reason = """
    panic(cpu 1 caller 0xfffffff035b70b1c): SMC PANIC - ASSERT: target/d37/target.cpp:258: 0, SMC BSC failure, spreadsheet ver(*10) 40
    S.sensor array 0 - 4 is 0x0, 0x200000, 0x0, 0x0, 0x0
    F.sensor array 0 is 0x0

     - Misc(2) OUTBOX1 not ready
    ASSERT: target/d37/target.cpp:258: 0, SMC BSC failure, spreadsheet ver(*10) 40
    S.sensor array 0 - 4 is 0x0, 0x200000, 0x0, 0x0, 0x0
    F.sensor array 0 is 0x0

    RTKit: RTKit-2784.140.9.release - Client: AppleSMCFirmware_H15-5204.140.29.d37.REL

    """

    /// The classic "3-minute" panic of a missing battery temperature sensor.
    static let thermalmonitordTG0BReason = """
    panic(cpu 1 caller 0xfffffff000000000): userspace watchdog timeout: no successful checkins from thermalmonitord in 180 seconds
    service: thermalmonitord, total successful checkins since load (180 seconds ago): 18, last successful checkin: 180 seconds ago
    Missing sensor(s): TG0B

    """

    /// A panic whose reason the knowledge base cannot explain.
    static let unexplainedReason = "panic(cpu 0 caller 0xfffffff000000000): zxq unexplained condition 42\n"

    static func kernelPanic(reason: String, product: String = "iPhone17,3", date: String = "2026-11-22 02:25:12.00 +0100") -> String {
        let meta = #"{"bug_type":"210","timestamp":"\#(date)","os_version":"iPhone OS 27.0.1 (25A100)","incident_id":"00000000-0000-0000-0000-000000000000"}"#
        let body: [String: Any] = ["product": product, "build": "iPhone OS 27.0.1 (25A100)", "panicString": reason + panicHeader]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        return meta + "\n" + (String(data: data, encoding: .utf8) ?? "{}")
    }

    /// A watchdog report in its "stackshot" shape (iOS 17+): no `panicString`, no `product`; the
    /// reason is in `termination.details` and the body goes on with a stackshot of every process.
    static func stackshotWatchdog(sensor: String = "mic1", date: String = "2026-04-10 11:43:51.00 +0200") -> String {
        let meta = #"{"name":"thermalmonitord","timestamp":"\#(date)","os_version":"iPhone OS 26.3.1 (23D771330a)","bug_type":"409","app_name":"thermalmonitord"}"#
        let body: [String: Any] = [
            "variant": "stackshot",
            "modelCode": "iPhone12,8",
            "osVersion": ["train": "iPhone OS 26.3.1", "build": "23D771330a"],
            "procName": "thermalmonitord",
            "termination": [
                "indicator": "monitoring timed out for service",
                "namespace": "WATCHDOG",
                "details": [
                    "(1 monitored services unresponsive): checkin with service: thermalmonitord (1 induced crashes) returned not alive with context:",
                    "is_alive_func returned unhealthy : current 6fffffffffff, mask 1fffffffffff. Missing sensor(s): \(sensor)",
                    "no successful checkins since 140 seconds ago,",
                ],
            ],
            "stackshot": ["processByPid": ["35": ["procname": "SpringBoard"], "88": ["procname": "Secure Boot helper"]]],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return meta + "\n" + (String(data: data, encoding: .utf8) ?? "{}")
    }

    /// An app crash report; `simulated` writes the `is_simulated` flag of ExcUserFault reports.
    /// `os` is the header's `os_version`: "Watch OS …" is how the paired watch's logs read.
    static func appCrash(process: String, simulated: Bool = false, date: String = "2026-11-20 00:00:15.00 +0100",
                         os: String = "iPhone OS 27.0.1 (25A100)") -> String {
        let flag = simulated ? #""is_simulated":1,"# : ""
        let meta = #"{\#(flag)"app_name":"\#(process)","timestamp":"\#(date)","bug_type":"308","os_version":"\#(os)","incident_id":"00000000-0000-0000-0000-000000000000"}"#
        let body = #"{"procName":"\#(process)","exception":{"type":"EXC_GUARD"},"termination":{"namespace":"SPRINGBOARD","indicator":"user fault"}}"#
        return meta + "\n" + body
    }

    /// An analytics file: header line + arbitrary JSON body.
    static func telemetry(bugType: Int, date: String = "2026-11-22 03:00:00.00 +0100") -> String {
        #"{"bug_type":"\#(bugType)","timestamp":"\#(date)","os_version":"iPhone OS 27.0.1 (25A100)","incident_id":"00000000-0000-0000-0000-000000000000"}"#
            + "\n" + #"{"session_start":1775000903,"agent":"parsecd/1"}"#
    }

    /// An OTA update log as iOS 26 writes it: NO `timestamp` in the header (the date is only in
    /// the file name, `OTAUpdate-yyyy-MM-dd-HH-mm-ss.ips`) and a plain-text body.
    static func otaUpdate(restoreError: Int, message: String) -> String {
        #"{"restore_payload_version":"Unknown","restore_type":"OTAUpdate","os_version":"23D8133","itunes_version":"23D8133","bug_type":"183","restore_error":"\#(restoreError)","name":"iPhoneRestore"}"#
            + "\n16bcb7000 : \(message)\n"
    }

    /// Writes `contents` as .ips files in a fresh temporary folder and parses them.
    static func parse(_ contents: [String]) throws -> [CrashLog] {
        try parse(named: contents.enumerated().map { (name: "log-\($0.offset).ips", contents: $0.element) })
    }

    /// Same, with the file names given (the parser reads dates from them).
    static func parse(named files: [(name: String, contents: String)]) throws -> [CrashLog] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("icd-fixtures-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let parser = CrashParserEngine(knowledgeBase: knowledgeBase)
        return try files.compactMap { file in
            let url = dir.appendingPathComponent(file.name)
            try Data(file.contents.utf8).write(to: url)
            return try parser.parseFile(url: url)
        }
    }
}
