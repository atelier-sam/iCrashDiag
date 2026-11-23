import SwiftUI

/// The single face of a verdict level: title, icon and colour used by the overview, the
/// sidebar and the exports. WHY one place: the overview used to say "No Hardware Issue" with
/// a green check while its own tiles counted 81 hardware events — two surfaces, two truths.
extension VerdictLevel {

    /// Colour derived from the severity palette, so a hardware verdict and a hardware badge match.
    var color: Color {
        switch self {
        case .hardware:         return Theme.hardware.color
        case .isolatedHardware: return Theme.software.color
        case .software:         return Theme.calm.color
        case .clear:            return Theme.healthy.color
        }
    }

    var icon: String {
        switch self {
        case .hardware:         return "wrench.and.screwdriver.fill"
        case .isolatedHardware: return "exclamationmark.triangle.fill"
        case .software:         return "ant.fill"
        case .clear:            return "checkmark.circle.fill"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .hardware:         return "Hardware fault"
        case .isolatedHardware: return "Isolated hardware event"
        case .software:         return "Software crashes only"
        case .clear:            return "No crash found"
        }
    }

    /// What the technician should do next, in one line.
    var advice: LocalizedStringKey {
        switch self {
        case .hardware:         return "Recurring hardware fault: check the part named above before any software fix."
        case .isolatedHardware: return "A single hardware event: monitor, it may not be a fault yet."
        case .software:         return "No hardware cause found: update or restore iOS, then re-test."
        case .clear:            return "These files describe usage only, not a fault."
        }
    }

    /// Plain English label for text exports (Markdown, clipboard), which are not localised.
    var exportLabel: String {
        switch self {
        case .hardware:         return "HARDWARE FAULT"
        case .isolatedHardware: return "ISOLATED HARDWARE EVENT"
        case .software:         return "SOFTWARE CRASHES ONLY"
        case .clear:            return "NO CRASH FOUND"
        }
    }
}
