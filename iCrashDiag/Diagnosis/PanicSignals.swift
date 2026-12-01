import Foundation

/// A fact read from a panic, typed: what a repair technician decodes by eye before naming a part.
///
/// WHY typed signals and not keywords: on 2026-12-01 a customer iPhone 15 rebooted 250 times with
/// `SMC BSC failure … S.sensor array 0 - 4 is 0x0, 0x200000, …` — the wireless charge coil. The
/// keyword engine said "proximity sensor" (1.3.1: `prox` hit the kext `AppleProxDriver`) and then
/// "software, 77 %" (1.4.0: `panic(` outranked the SMC pattern). The code that names the part was
/// in the log the whole time; nothing read it. A signal is that code, with where it sits.
enum PanicSignal: Hashable, Sendable {
    /// A non-zero word of the SMC "S.sensor array": `slot` is its position (0-based), `value` the
    /// word as printed (hex `0x200000` or decimal `2097152`, both seen in real logs).
    case smcSensorWord(slot: Int, value: UInt64)
    /// The 4-character SMC key printed after "SMC BSC failure," (TB0T, TB0V, SBAP…).
    case smcKey(String)
    /// A sensor named by "Missing sensor(s): …" (mic1, prox, TG0B…).
    case missingSensor(String)

    /// The line a technician would quote to justify the verdict.
    var evidence: String {
        switch self {
        case let .smcSensorWord(slot, value):
            return "SMC S.sensor array [\(slot)] = \(Self.hex(value))"
        case let .smcKey(key):
            return "SMC BSC failure, \(key)"
        case let .missingSensor(name):
            return "Missing sensor(s): \(name)"
        }
    }

    static func hex(_ value: UInt64) -> String { "0x" + String(value, radix: 16) }
}

/// Reads `PanicSignal`s from a panic string. Pure and total: an unknown format yields no signal,
/// never a guess.
enum PanicSignalReader {

    static func signals(in panic: String) -> [PanicSignal] {
        var out: [PanicSignal] = []
        out += smcKeys(in: panic).map(PanicSignal.smcKey)
        out += smcSensorWords(in: panic).map { PanicSignal.smcSensorWord(slot: $0.slot, value: $0.value) }
        out += CrashParserEngine.extractMissingSensors(from: panic).map(PanicSignal.missingSensor)
        // The SMC block is printed twice in a panic: keep each signal once, in reading order.
        var seen = Set<PanicSignal>()
        return out.filter { seen.insert($0).inserted }
    }

    /// Non-zero words of the FIRST "S.sensor array a - b is w0, w1, …" line.
    /// WHY the first only: iOS prints the assert twice, identically; the "F.sensor array" line
    /// that follows is a different table (fault flags) with no published part mapping.
    static func smcSensorWords(in panic: String) -> [(slot: Int, value: UInt64)] {
        guard let start = panic.range(of: "S.sensor array") else { return [] }
        let line = panic[start.upperBound...].prefix { $0 != "\n" }
        guard let isRange = line.range(of: " is ") else { return [] }
        let list = line[isRange.upperBound...]
        var words: [(Int, UInt64)] = []
        for (slot, token) in list.split(separator: ",").enumerated() {
            let t = token.trimmingCharacters(in: .whitespaces)
            guard let value = parseWord(t) else { break }  // end of the list (prose follows)
            if value != 0 { words.append((slot, value)) }
        }
        return words
    }

    /// `0x200000` or `2097152` → 2097152; anything else → nil.
    static func parseWord(_ token: String) -> UInt64? {
        if token.hasPrefix("0x") || token.hasPrefix("0X") { return UInt64(token.dropFirst(2), radix: 16) }
        return UInt64(token)
    }

    /// The SMC keys after "SMC BSC failure,": 4 characters, upper-case letters and digits
    /// (TB0T, SBAP). "spreadsheet ver…" — the iPhone 15 form — carries no key.
    static func smcKeys(in panic: String) -> [String] {
        var keys: [String] = []
        var rest = panic[...]
        while let r = rest.range(of: "SMC BSC failure,") {
            let after = rest[r.upperBound...].drop { $0 == " " }
            let token = String(after.prefix { $0.isLetter || $0.isNumber })
            if token.count == 4, token.allSatisfy({ $0.isUppercase || $0.isNumber }) { keys.append(token) }
            rest = rest[r.upperBound...]
        }
        return keys
    }
}
