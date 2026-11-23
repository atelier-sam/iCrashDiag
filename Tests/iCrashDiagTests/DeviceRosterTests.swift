import Foundation
import Testing
@testable import iCrashDiag

@Suite("DeviceRoster (réducteur pur)")
struct DeviceRosterTests {

    private func report(_ udid: String, name: String = "iPhone") -> DeviceReport {
        var r = DeviceReport.pending(udid: udid)
        r.pairing = .paired
        r.identity.name = .read(name)
        return r
    }

    @Test("an empty roster has no selection and no report")
    func empty() {
        let roster = DeviceRoster()
        #expect(roster.udids.isEmpty)
        #expect(roster.selectedUDID == nil)
        #expect(roster.selectedReport == nil)
    }

    @Test("the first device that appears becomes the selection and gets a probe ticket")
    func firstDeviceSelected() {
        var roster = DeviceRoster()
        let delta = roster.reduce(.scan(["A"]))
        #expect(delta.toProbe.count == 1 && delta.toProbe[0].udid == "A")
        #expect(delta.selectionChanged)
        #expect(roster.selectedUDID == "A")
        #expect(roster.udids == ["A"])
    }

    @Test("two iPhones in one scan: ordered by UDID, the first is selected, both are probed")
    func twoDevicesOneScan() {
        var roster = DeviceRoster()
        let delta = roster.reduce(.scan(["B", "A"]))
        #expect(roster.udids == ["A", "B"])
        #expect(delta.toProbe.map(\.udid) == ["A", "B"])
        #expect(roster.selectedUDID == "A")
    }

    @Test("a device that arrives later is appended and does not steal the selection")
    func laterDeviceKeepsSelection() {
        var roster = DeviceRoster()
        roster.reduce(.scan(["B"]))
        roster.reduce(.scan(["B", "A"]))
        #expect(roster.udids == ["B", "A"])          // order of arrival
        #expect(roster.selectedUDID == "B")
    }

    @Test("the technician's choice is kept while that device is plugged in")
    func selectionKept() {
        var roster = DeviceRoster()
        roster.reduce(.scan(["A", "B"]))
        let delta = roster.reduce(.select("B"))
        #expect(delta.selectionChanged && roster.selectedUDID == "B")
        roster.reduce(.scan(["A", "B", "C"]))
        #expect(roster.selectedUDID == "B")
    }

    @Test("selecting a device that is not plugged in, or the one already selected, changes nothing")
    func selectIgnored() {
        var roster = DeviceRoster()
        roster.reduce(.scan(["A"]))
        #expect(roster.reduce(.select("ZZ")).selectionChanged == false)
        #expect(roster.reduce(.select("A")).selectionChanged == false)
        #expect(roster.selectedUDID == "A")
    }

    @Test("unplugging the selected device falls back to the first remaining one, then to nothing")
    func detachSelected() {
        var roster = DeviceRoster()
        roster.reduce(.scan(["A", "B"]))
        roster.reduce(.select("B"))
        var delta = roster.reduce(.scan(["A"]))
        #expect(delta.detached == ["B"] && delta.selectionChanged)
        #expect(roster.selectedUDID == "A")
        delta = roster.reduce(.detached("A"))
        #expect(delta.detached == ["A"] && delta.selectionChanged)
        #expect(roster.selectedUDID == nil && roster.udids.isEmpty)
    }

    @Test("unplugging an unselected device leaves the selection alone")
    func detachOther() {
        var roster = DeviceRoster()
        roster.reduce(.scan(["A", "B"]))
        let delta = roster.reduce(.detached("B"))
        #expect(delta.detached == ["B"] && !delta.selectionChanged)
        #expect(roster.selectedUDID == "A")
    }

    @Test("detaching an unknown device, or attaching a known one, is a no-op")
    func idempotentEvents() {
        var roster = DeviceRoster()
        roster.reduce(.scan(["A"]))
        #expect(roster.reduce(.detached("ZZ")) == DeviceRoster.Delta())
        #expect(roster.reduce(.attached("A")) == DeviceRoster.Delta())
        #expect(roster.reduce(.scan(["A"])) == DeviceRoster.Delta())
        #expect(roster.reduce(.attached("")) == DeviceRoster.Delta())
    }

    @Test("an empty UDID in a scan is ignored")
    func emptyUDID() {
        var roster = DeviceRoster()
        roster.reduce(.scan(["", "A"]))
        #expect(roster.udids == ["A"])
    }

    // MARK: Generation tokens

    @Test("an accepted report is stored and readable through selectedReport")
    func acceptedReport() throws {
        var roster = DeviceRoster()
        let ticket = try #require(roster.reduce(.scan(["A"])).toProbe.first)
        let delta = roster.reduce(.report(report("A", name: "Atelier"), ticket))
        #expect(!delta.reportRejected)
        #expect(roster.selectedReport?.name == "Atelier")
        #expect(roster.report(for: "A")?.name == "Atelier")
    }

    @Test("a later report for the same ticket replaces the earlier one (the probe streams several)")
    func streamedReports() throws {
        var roster = DeviceRoster()
        let ticket = try #require(roster.reduce(.scan(["A"])).toProbe.first)
        roster.reduce(.report(report("A", name: "first"), ticket))
        roster.reduce(.report(report("A", name: "second"), ticket))
        #expect(roster.selectedReport?.name == "second")
    }

    @Test("a late report from an unplugged device is refused and does not resurrect it")
    func lateReportAfterDetach() throws {
        var roster = DeviceRoster()
        let ticket = try #require(roster.reduce(.scan(["A"])).toProbe.first)
        roster.reduce(.scan([]))
        let delta = roster.reduce(.report(report("A"), ticket))
        #expect(delta.reportRejected)
        #expect(roster.udids.isEmpty && roster.selectedReport == nil)
    }

    @Test("unplug then replug: the new connection has a NEW generation, the old report is refused")
    func replugGetsNewGeneration() throws {
        var roster = DeviceRoster()
        let first = try #require(roster.reduce(.scan(["A"])).toProbe.first)
        roster.reduce(.scan([]))
        let second = try #require(roster.reduce(.scan(["A"])).toProbe.first)
        #expect(second.generation > first.generation)

        #expect(roster.reduce(.report(report("A", name: "old session"), first)).reportRejected)
        #expect(roster.selectedReport == nil)
        #expect(!roster.reduce(.report(report("A", name: "new session"), second)).reportRejected)
        #expect(roster.selectedReport?.name == "new session")
    }

    @Test("a report whose own UDID differs from its ticket's is refused")
    func udidMismatch() throws {
        var roster = DeviceRoster()
        let ticket = try #require(roster.reduce(.scan(["A", "B"])).toProbe.first)
        #expect(roster.reduce(.report(report("B"), ticket)).reportRejected)
        #expect(roster.report(for: "B") == nil)
    }

    @Test("reprobe issues a fresh ticket and the previous probe's reports stop being accepted")
    func reprobe() throws {
        var roster = DeviceRoster()
        let first = try #require(roster.reduce(.scan(["A"])).toProbe.first)
        roster.reduce(.report(report("A", name: "before trust"), first))

        let delta = roster.reduce(.reprobe("A"))
        let second = try #require(delta.toProbe.first)
        #expect(second.udid == "A" && second.generation > first.generation)
        #expect(roster.accepts(second) && !roster.accepts(first))
        #expect(roster.currentTicket(for: "A") == second)
        #expect(roster.reduce(.report(report("A", name: "stale"), first)).reportRejected)
        #expect(roster.selectedReport?.name == "before trust")   // the stale one did not overwrite
        #expect(roster.selectedUDID == "A")
    }

    @Test("reprobe of an unplugged device does nothing")
    func reprobeUnknown() {
        var roster = DeviceRoster()
        #expect(roster.reduce(.reprobe("A")) == DeviceRoster.Delta())
    }

    @Test("generations are never reused across devices either")
    func generationsAreUnique() {
        var roster = DeviceRoster()
        var seen = Set<Int>()
        for round in 0..<5 {
            for udid in ["A", "B"] {
                let ticket = roster.reduce(.scan(round % 2 == 0 ? ["A", "B"] : [])).toProbe.first { $0.udid == udid }
                if let ticket { #expect(seen.insert(ticket.generation).inserted) }
            }
        }
        #expect(!seen.isEmpty)
    }

    @Test("reports of two devices stay separate")
    func separateReports() throws {
        var roster = DeviceRoster()
        let tickets = roster.reduce(.scan(["A", "B"])).toProbe
        for ticket in tickets { roster.reduce(.report(report(ticket.udid, name: "phone-\(ticket.udid)"), ticket)) }
        #expect(roster.report(for: "A")?.name == "phone-A")
        #expect(roster.report(for: "B")?.name == "phone-B")
        roster.reduce(.select("B"))
        #expect(roster.selectedReport?.name == "phone-B")
    }
}
