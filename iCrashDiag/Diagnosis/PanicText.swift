import Foundation

/// Splits a kernel panic string into the part that describes THIS panic and the fixed report
/// header iOS appends to every panic.
///
/// WHY: the knowledge base matches keywords by substring. Searched over the whole panic string,
/// header lines present in every panic ("secure boot?: YES", "iBoot version: …") made the
/// "Secure Boot failure" pattern (confidence 90) win on every kernel panic — 81/81 SMC battery
/// panics of a customer iPhone 16 were reported as a boot-chain failure (Nov 2026).
///
/// Measured on 341 real panics (iPhone 16 and iPhone SE 2, iOS 26-27): every panic string
/// contains "Debugger message:", and the "Missing sensor(s)" lines always come before it.
enum PanicText {

    /// First line of the fixed header. Everything before it is the panic's own description.
    static let headerMarker = "Debugger message:"

    /// The panic's own description: from "panic(cpu …)" up to the fixed header.
    /// Falls back to the whole string when the marker is absent (unknown format: better to
    /// over-match than to lose the panic).
    static func reason(of panic: String) -> Substring {
        guard let r = panic.range(of: headerMarker) else { return panic[...] }
        return panic[..<r.lowerBound]
    }

    /// Bundle ids listed under "Kernel Extensions in backtrace:" — the drivers on the panicking
    /// stack, a specific signal (unlike "loaded kexts:", which lists every driver of the system).
    static func backtraceKexts(of panic: String) -> [Substring] {
        guard let start = panic.range(of: "Kernel Extensions in backtrace:") else { return [] }
        var kexts: [Substring] = []
        for line in panic[start.upperBound...].split(separator: "\n", omittingEmptySubsequences: false).dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { break }
            // "com.apple.driver.AppleSMC(1.0)[UUID]@0x…->0x…" → "com.apple.driver.AppleSMC"
            let id = trimmed.prefix { $0 != "(" && $0 != "[" && $0 != "@" }
            if id.contains(".") { kexts.append(id) }
            if kexts.count >= 32 { break }
        }
        return kexts
    }

    /// Text the knowledge base is matched against for a kernel panic.
    static func searchable(_ panic: String) -> String {
        var text = String(reason(of: panic))
        let kexts = backtraceKexts(of: panic)
        if !kexts.isEmpty {
            text += "\nKernel Extensions in backtrace: " + kexts.joined(separator: " ")
        }
        return text
    }
}
