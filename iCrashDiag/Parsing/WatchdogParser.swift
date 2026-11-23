import Foundation

/// Watchdog reports (bug type 409). Two shapes exist:
/// - the classic one carries `panicString` and `product`;
/// - the "stackshot" variant (iOS 17+, e.g. `thermalmonitord-*.ips`) has neither: the reason is in
///   `termination.details`, the model in `modelCode`, the build in `osVersion.build`, and the rest
///   of the body is a stackshot of every process.
///
/// WHY not fall back to the whole body: the stackshot names hundreds of processes, so the panic
/// line read as "{", the device as "Unknown", and keyword matching ran against every process name.
struct WatchdogParser: CrashParser {
    func canParse(bugType: Int) -> Bool { bugType == 409 }

    func parse(fileName: String, fallbackDate: Date, bugType: Int, metadata: [String: Any], metadataRaw: String, body: String, knowledgeBase: KnowledgeBase) -> CrashLog? {
        let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]

        let product = json["product"] as? String ?? json["modelCode"] as? String ?? "Unknown"
        let build = json["build"] as? String ?? (json["osVersion"] as? [String: Any])?["build"] as? String
        let panicString = json["panicString"] as? String ?? Self.terminationText(json) ?? body
        let timestamp = CrashParserEngine.parseTimestamp(metadata["timestamp"] as? String)
        let service = CrashParserEngine.extractFaultingService(from: panicString)
            ?? Self.checkinService(in: panicString)

        return CrashLog(
            id: UUID(), fileName: fileName, bugType: bugType,
            category: .watchdog, timestamp: timestamp ?? fallbackDate,
            osVersion: metadata["os_version"] as? String ?? "Unknown",
            buildVersion: build,
            deviceModel: product, deviceName: knowledgeBase.modelName(for: product),
            panicString: panicString,
            missingSensors: CrashParserEngine.extractMissingSensors(from: panicString),
            faultingService: service,
            cpuCaller: CrashParserEngine.extractCPUCaller(from: panicString),
            processName: nil, bundleID: nil, exceptionType: nil, terminationReason: nil, faultingThread: nil,
            gpuRestartReason: nil, gpuSignature: nil,
            largestProcess: nil, freePages: nil, activePages: nil,
            restoreError: nil,
            rawMetadata: metadataRaw, rawBody: body, diagnosis: nil
        )
    }

    /// `termination.details` joined by lines, or the indicator alone; nil when absent.
    static func terminationText(_ json: [String: Any]) -> String? {
        guard let termination = json["termination"] as? [String: Any] else { return nil }
        if let details = termination["details"] as? [String], !details.isEmpty {
            return details.joined(separator: "\n")
        }
        return termination["indicator"] as? String
    }

    /// "checkin with service: thermalmonitord (1 induced crashes)" → "thermalmonitord".
    static func checkinService(in text: String) -> String? {
        guard let range = text.range(of: #"checkin with service: [^\s(]+"#, options: .regularExpression) else { return nil }
        return text[range].split(separator: " ").last.map(String.init)
    }
}
