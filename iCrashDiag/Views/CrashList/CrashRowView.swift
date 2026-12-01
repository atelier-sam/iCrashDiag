import SwiftUI

/// One log in the list: the time, what it is, what it carries.
///
/// WHY no file name and no coloured stripe: 276 rows started with "panic-full-2026-04-…" and
/// differed only by a stripe; the technician could not tell two rows apart. The file name is in
/// the detail; the severity is a dot of the same colour as everywhere else.
struct CrashRowView: View {
    let crash: CrashLog
    /// Line 1 names the cause. In a cause's own list it names the kind of log instead
    /// (the cause is already the list's title).
    var showsCause: Bool = true
    var isLocked: Bool = false
    /// Outside a day's section (a group's logs span days): the day before the time.
    var showsDate: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if showsDate {
                    Text(crash.timestamp, format: .dateTime.day().month(.abbreviated).hour().minute())
                } else {
                    Text(crash.timestamp, format: .dateTime.hour().minute())
                }
            }
            .font(.system(size: 12))
            .monospacedDigit()
            .foregroundStyle(Color.inkFaint)
            .lineLimit(1)
            .frame(width: showsDate ? 92 : 40, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let severity = dotSeverity {
                        SeverityDot(severity: severity, size: 7)
                    }
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                }
                if !isLocked, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.inkFaint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 4)

            if isLocked {
                Image(systemName: "lock")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.inkFaint)
                    .accessibilityLabel(Text("Locked: Pro", bundle: .module))
            } else if crash.isRebootEvent {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.inkFaint)
                    .help(Text("The iPhone restarted", bundle: .module))
                    .accessibilityLabel(Text("The iPhone restarted", bundle: .module))
            }
        }
        .opacity(isLocked ? 0.55 : 1)
        .accessibilityElement(children: .combine)
    }

    /// A fault with a known cause shows it; anything else shows its kind of log.
    private var title: String {
        if showsCause, crash.countsAsFault, let diagnosis = crash.diagnosis { return diagnosis.shortTitle }
        return crash.category.label
    }

    private var dotSeverity: Severity? {
        guard showsCause, crash.countsAsFault else { return nil }
        return crash.diagnosis?.severity
    }

    /// The decoded line when there is one ("SMC S.sensor array [1] = 0x200000"): it is what
    /// tells two logs apart, where the panic's first words were the same on all 250 rows
    /// (capture of 2026-12-01). Else the log's own summary.
    private var detail: String {
        if let evidence = crash.diagnosis?.evidence, !evidence.isEmpty { return evidence.joined(separator: ", ") }
        return LogSummary.detail(for: crash)
    }
}
