import Foundation
import Testing
@testable import PrintBarCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func make(_ serial: String = "A", online: Bool = true) -> Printer {
    Printer(info: PrinterInfo(serial: serial, name: serial, model: "P1S", online: online))
}

private func status(_ state: String, _ extra: String = "") -> Data {
    Data("{\"print\":{\"command\":\"push_status\",\"gcode_state\":\"\(state)\"\(extra)}}".utf8)
}

@Suite struct PrinterTests {
    @Test func startingUpAfterAPrintEndedIsNotNews() {
        for state in ["FINISH", "FAILED", "PAUSE"] {
            var p = make()
            let event = p.receive(status(state), now: t0)
            #expect(event == nil)
        }
    }

    @Test func transitionsNotifyOnce() {
        var p = make()
        let events = ["RUNNING", "PAUSE", "PAUSE", "RUNNING", "FINISH", "FINISH", "IDLE", "PREPARE", "FAILED"]
            .map { p.receive(status($0), now: t0) }
        #expect(events == [nil, .paused, nil, nil, .finished, nil, nil, nil, .failed])
    }

    @Test func cancellingIsNotAnnouncedAsAFailure() {
        var p = make()
        _ = p.receive(status("RUNNING"), now: t0)
        let event = p.receive(status("FAILED", ",\"print_error\":50348044"), now: t0)
        #expect(event == nil)
        #expect(!p.needsAttention(now: t0))
    }

    @Test func silentOrOfflinePrintersAreNeverShownAsLive() {
        var p = make()
        #expect(p.link(now: t0) == .waiting)
        _ = p.receive(status("RUNNING", ",\"mc_percent\":62,\"mc_remaining_time\":74"), now: t0)
        #expect(MenuBarSummary(printers: [p], now: t0).text == "62% · 1h 14m")
        let later = t0 + 200
        #expect(p.link(now: later) == .stale(since: t0))
        #expect(MenuBarSummary(printers: [p], now: later).text == nil)
        p.update(info: PrinterInfo(serial: "A", name: "A", model: "", online: false), now: later)
        #expect(p.link(now: later) == .offline)
        _ = p.receive(status("RUNNING"), now: later)
        #expect(p.link(now: later) == .live)
    }

    @Test func summaryPicksTheSoonestAndFlagsAttention() {
        var a = make("A"), b = make("B"), c = make("C")
        _ = a.receive(status("RUNNING", ",\"mc_percent\":10,\"mc_remaining_time\":300"), now: t0)
        _ = b.receive(status("RUNNING", ",\"mc_percent\":90,\"mc_remaining_time\":5"), now: t0)
        #expect(MenuBarSummary(printers: [a, b], now: t0) == MenuBarSummary(printers: [b], now: t0))
        #expect(!MenuBarSummary(printers: [a, b], now: t0).needsAttention)
        _ = c.receive(status("FAILED"), now: t0)
        #expect(MenuBarSummary(printers: [a, b, c], now: t0).needsAttention)
        c.markFailureSeen()
        #expect(!MenuBarSummary(printers: [a, b, c], now: t0).needsAttention)
    }

    @Test func quietPrintersAreAskedSparingly() {
        var p = make()
        let asks = stride(from: 0, through: 900, by: 15).filter { p.shouldRequestStatus(now: t0 + Double($0)) }
        #expect(asks == [0, 300, 600, 900])
        var off = make(online: false)
        let ask = off.shouldRequestStatus(now: t0)
        #expect(!ask)
    }
}
