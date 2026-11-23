import Foundation

/// The iPhones currently plugged in, as a PURE reducer: no timer, no process, no global state.
/// `USBMonitor` feeds it what it sees; the view model applies the `Delta` it returns (start a
/// probe for each new ticket, stop mirroring a detached device) and routes every probe report
/// back through `.report`, where a stale one is refused.
///
/// WHY a generation per device (review of 2026-11-23, HIGH 2): a probe takes seconds. If the
/// iPhone is unplugged meanwhile, or unplugged and plugged again, the late report would
/// otherwise overwrite the page with a device that is gone (or with the previous session's
/// data, on someone else's phone). Every (re)connection gets a fresh, never-reused generation;
/// a report is accepted only if its ticket is still the current one for that UDID.
struct DeviceRoster: Sendable, Equatable {

    /// Identifies one probe of one connection of one device.
    struct Ticket: Sendable, Hashable {
        let udid: String
        let generation: Int
    }

    enum Event: Sendable, Equatable {
        /// The full set of UDIDs seen by the last `idevice_id -l`.
        case scan(Set<String>)
        /// Incremental forms, for a caller that only knows the difference.
        case attached(String)
        case detached(String)
        /// The technician picks a device (ignored if it is not plugged in).
        case select(String)
        /// Start over for a device that stays plugged in (after "Trust this computer"): older
        /// tickets of that device stop being accepted.
        case reprobe(String)
        /// A report produced by the probe that was started with `ticket`.
        case report(DeviceReport, Ticket)
    }

    /// What the caller must do after an event.
    struct Delta: Sendable, Equatable {
        /// New connections (and `reprobe`s): start a probe for each.
        var toProbe: [Ticket] = []
        /// Gone devices: cancel their probe, stop mirroring them.
        var detached: [String] = []
        var selectionChanged = false
        /// `.report` only: true when the report was stale and has been dropped.
        var reportRejected = false
    }

    struct Entry: Sendable, Equatable {
        let udid: String
        var generation: Int
        var report: DeviceReport?
    }

    /// Plugged-in devices in order of arrival (several devices in one scan: sorted by UDID, so
    /// the order never depends on set iteration).
    private(set) var entries: [Entry] = []
    private(set) var selectedUDID: String?
    /// Strictly increasing and never reused, even for a UDID that comes back.
    private var nextGeneration = 1

    var udids: [String] { entries.map(\.udid) }

    /// The report of the selected device, if any has been accepted yet.
    var selectedReport: DeviceReport? {
        guard let selectedUDID else { return nil }
        return report(for: selectedUDID)
    }

    func report(for udid: String) -> DeviceReport? {
        entries.first { $0.udid == udid }?.report
    }

    /// The ticket a probe started now would carry (nil when the device is not plugged in).
    func currentTicket(for udid: String) -> Ticket? {
        entries.first { $0.udid == udid }.map { Ticket(udid: $0.udid, generation: $0.generation) }
    }

    /// True when `ticket` is still the current connection of its device.
    func accepts(_ ticket: Ticket) -> Bool {
        entries.contains { $0.udid == ticket.udid && $0.generation == ticket.generation }
    }

    @discardableResult
    mutating func reduce(_ event: Event) -> Delta {
        var delta = Delta()
        switch event {
        case .scan(let seen):
            let seen = Set(seen.filter { !$0.isEmpty })
            for entry in entries where !seen.contains(entry.udid) { delta.detached.append(entry.udid) }
            entries.removeAll { !seen.contains($0.udid) }
            for udid in seen.subtracting(udids).sorted() {
                delta.toProbe.append(attach(udid))
            }

        case .attached(let udid):
            guard !udid.isEmpty, !udids.contains(udid) else { break }
            delta.toProbe.append(attach(udid))

        case .detached(let udid):
            guard udids.contains(udid) else { break }
            entries.removeAll { $0.udid == udid }
            delta.detached.append(udid)

        case .select(let udid):
            guard udids.contains(udid), selectedUDID != udid else { break }
            selectedUDID = udid
            delta.selectionChanged = true
            return delta

        case .reprobe(let udid):
            guard let index = entries.firstIndex(where: { $0.udid == udid }) else { break }
            entries[index].generation = takeGeneration()
            delta.toProbe.append(Ticket(udid: udid, generation: entries[index].generation))

        case .report(let report, let ticket):
            guard accepts(ticket), report.udid == ticket.udid,
                  let index = entries.firstIndex(where: { $0.udid == ticket.udid }) else {
                delta.reportRejected = true
                return delta
            }
            entries[index].report = report
            return delta
        }

        delta.selectionChanged = settleSelection()
        return delta
    }

    // MARK: Private

    private mutating func takeGeneration() -> Int {
        defer { nextGeneration += 1 }
        return nextGeneration
    }

    private mutating func attach(_ udid: String) -> Ticket {
        let generation = takeGeneration()
        entries.append(Entry(udid: udid, generation: generation, report: nil))
        return Ticket(udid: udid, generation: generation)
    }

    /// Keeps the selection while its device is plugged in, else the first device, else nothing.
    /// Returns whether it changed.
    private mutating func settleSelection() -> Bool {
        let before = selectedUDID
        if let current = selectedUDID, udids.contains(current) { return false }
        selectedUDID = entries.first?.udid
        return selectedUDID != before
    }
}
