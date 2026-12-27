import Foundation
import Testing
import WhogoesCore

struct LedgerTests {
  private let program = Program(
    name: "Letters", path: "/Applications/Letters.app",
    signer: .developer(team: "ABCDE12345", name: "Example Works"),
    identifier: "example.letters")
  private let date = Date(timeIntervalSince1970: 1_000_000)

  private func sighting(
    _ received: UInt64?, _ sent: UInt64 = 0, of socket: String = "a",
    with address: String? = "203.0.113.5", isOlder: Bool = false
  ) -> Sighting {
    Sighting(
      socket: socket, program: program,
      peer: Peer(address: address.flatMap { Address($0) }, port: 443, transport: .tcp),
      amount: received.map { Amount(received: $0, sent: sent) }, isOlder: isOlder)
  }

  @Test func counts_only_what_was_added() {
    var ledger = Ledger()
    ledger.see(sighting(100, 10), at: date)
    ledger.see(sighting(150, 10), at: date)
    #expect(ledger.take().map(\.amount) == [Amount(received: 150, sent: 10)])
    ledger.see(sighting(170, 11), at: date)
    let next = ledger.take()
    #expect(next.map(\.amount) == [Amount(received: 20, sent: 1)])
    #expect(next.map(\.connections) == [0])
    #expect(ledger.take().isEmpty)
  }

  @Test func an_older_socket_counts_from_the_first_amount_on() {
    var ledger = Ledger()
    ledger.see(sighting(nil, isOlder: true), at: date)
    ledger.see(sighting(5_000_000, isOlder: true), at: date)
    ledger.see(sighting(5_000_100, isOlder: true), at: date)
    #expect(ledger.take().map(\.amount.received) == [100])
  }

  @Test func a_counter_that_went_back_is_a_new_socket() {
    var ledger = Ledger()
    ledger.see(sighting(1000), at: date)
    ledger.see(sighting(30), at: date)
    #expect(ledger.take().map(\.amount.received) == [1030])
  }

  @Test func an_amount_that_was_never_told_is_marked() {
    var ledger = Ledger()
    ledger.see(sighting(nil), at: date)
    #expect(ledger.take().map(\.isPartial) == [true])
  }

  @Test func a_socket_that_changes_its_peer_counts_for_each() {
    var ledger = Ledger()
    ledger.see(sighting(10, with: nil), at: date)
    ledger.see(sighting(25, with: "198.51.100.1"), at: date)
    let entries = ledger.take().sorted { $0.amount.received < $1.amount.received }
    #expect(entries.map(\.amount.received) == [10, 15])
    #expect(entries.map(\.connections) == [1, 1])
  }

  @Test func open_sockets_are_known_until_they_close() {
    var ledger = Ledger()
    ledger.see(sighting(1, of: "x 1"), at: date)
    ledger.see(sighting(1, of: "x 2"), at: date)
    ledger.see(sighting(1, of: "y 1"), at: date)
    #expect(Array(ledger.open.values) == [3])
    ledger.keep(only: ["x 2"], of: "x")
    #expect(Array(ledger.open.values) == [2])
    ledger.forget("y 1")
    #expect(Array(ledger.open.values) == [1])
  }

  @Test func the_same_name_with_another_signature_is_another_program() {
    let copy = Program(
      name: "Letters", path: "/tmp/Letters.app", signer: .nobody, identifier: "example.letters")
    #expect(copy.id != program.id)
    #expect(
      Program(name: "a\u{202e}b\nc", path: nil, signer: .unknown, identifier: nil).name == "a?b?c")
  }
}
