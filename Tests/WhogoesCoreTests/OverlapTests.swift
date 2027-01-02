import Foundation
import Testing
import WhogoesCore

struct OverlapTests {
  private let start = Date(timeIntervalSince1970: 1_000_000)

  private func socket(
    _ id: String, _ transport: Transport = .tcp, local: String? = "192.0.2.1",
    port: UInt16 = 50_000, remote: String? = "203.0.113.5", process: Int32 = 7
  ) -> RawSocket {
    RawSocket(
      id: id, process: process, name: "mail", transport: transport,
      local: .init(address: local.flatMap { Address($0) }, port: port),
      remote: .init(address: remote.flatMap { Address($0) }, port: remote == nil ? 0 : 443),
      isListening: false, amount: Amount(received: 1, sent: 1), isOlder: false)
  }

  @Test func only_the_same_connection_is_left_out() {
    var overlap = Overlap()
    #expect(overlap.add(socket("a")) == nil)
    let rest = overlap.rest(
      of: [
        socket("same"), socket("other port", port: 50_001),
        socket("other side", remote: "203.0.113.6"),
        socket("other kind", .udp), socket("other address", local: "192.0.2.9"),
      ], since: start)
    #expect(rest.map(\.id) == ["other port", "other side", "other kind", "other address"])
  }

  @Test func quic_is_udp_to_the_other_source() {
    var overlap = Overlap()
    _ = overlap.add(socket("a", .udp))
    #expect(overlap.rest(of: [socket("b", .quic)], since: start).isEmpty)
  }

  @Test func a_local_address_that_is_missing_is_no_difference() {
    var overlap = Overlap()
    _ = overlap.add(socket("a", local: nil))
    #expect(overlap.rest(of: [socket("b")], since: start).isEmpty)
  }

  @Test func without_another_side_the_process_tells_them_apart() {
    var overlap = Overlap()
    _ = overlap.add(socket("a", .udp, local: nil, port: 5353, remote: nil, process: 7))
    let look = [
      socket("b", .udp, local: nil, port: 5353, remote: nil, process: 7),
      socket("c", .udp, local: nil, port: 5353, remote: nil, process: 8),
    ]
    #expect(overlap.rest(of: look, since: start).map(\.id) == ["c"])
  }

  @Test func what_ended_during_the_look_is_still_known() {
    var overlap = Overlap()
    _ = overlap.add(socket("a"))
    overlap.close(socket("a"), at: start + 1)
    #expect(overlap.rest(of: [socket("b")], since: start).isEmpty)
    // The next look begins after the end, so this is another connection from the same port.
    #expect(overlap.rest(of: [socket("b")], since: start + 2).map(\.id) == ["b"])
  }

  @Test func what_the_look_saw_first_is_handed_over_once() {
    var (overlap, ledger) = (Overlap(), Ledger())
    let program = Program(name: "mail", path: "/opt/mail", signer: .nobody, identifier: nil)
    func see(_ id: String, _ received: UInt64) {
      ledger.see(
        Sighting(
          socket: id, program: program, peer: socket(id).peer(isIncoming: false),
          amount: Amount(received: received, sent: 0)), at: start)
    }
    #expect(overlap.rest(of: [socket("row")], since: start).map(\.id) == ["row"])
    see("row", 1000)
    let before = overlap.add(socket("exact"))
    #expect(before == "row")
    ledger.move(before ?? "", to: "exact")
    #expect(overlap.add(socket("exact")) == nil)
    see("exact", 1200)
    let entries = ledger.take()
    #expect(entries.map(\.amount.received) == [1200])
    #expect(entries.map(\.connections) == [1])
  }
}
