import Foundation

/// SwiftPM puts .strings files in Bundle.module (iCrashDiag_iCrashDiag.bundle), not Bundle.main.
/// SwiftUI's Text("literal", bundle: .module) resolves via Bundle.main, so it misses our translations.
/// This shim intercepts Bundle.main's localizedString lookup and falls through to Bundle.module.
final class LocalizationBundleShim: Bundle {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        // Try module bundle first (where SwiftPM puts our Localizable.strings)
        let result = Bundle.module.localizedString(forKey: key, value: nil, table: tableName)
        if result != key { return result }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}

/// A UI string for APIs that want a `String` (chart legends, help tags, section titles), resolved
/// the way `Text(…, bundle: .module)` resolves it.
///
/// WHY not `String(localized:bundle:)`: it chooses the language of the process's MAIN bundle on
/// its own, past this shim — the window title said "Synthesis" in a French interface on the
/// capture bench, whose main bundle is English-only.
func uiString(_ key: String) -> String {
    NSLocalizedString(key, bundle: .main, comment: "")
}

/// A localized format (`%@`, `%lld`) filled with its arguments, e.g.
/// `uiString("Not given since iOS %@", "17.4")`.
func uiString(_ key: String, _ arguments: any CVarArg...) -> String {
    String(format: uiString(key), locale: Locale.current, arguments: arguments)
}

enum LocalizationShim {
    /// Call once at process start, before any SwiftUI view renders.
    static func install() {
        guard object_getClass(Bundle.main) === Bundle.self else { return }
        object_setClass(Bundle.main, LocalizationBundleShim.self)
    }
}
