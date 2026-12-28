import Testing
import WhogoesCore

struct NettopReaderTests {
  private let header = ",interface,state,bytes_in,bytes_out,"

  private func sample(_ lines: [String], header: String? = nil) throws -> NettopReader.Sample {
    var reader = NettopReader()
    for line in [header ?? self.header] + lines { reader.read(line) }
    let sample = reader.finish()
    return try #require(sample)
  }

  @Test func a_look_that_wrote_nothing_is_not_an_empty_one() {
    var reader = NettopReader()
    let nothing = reader.finish()
    #expect(nothing == nil)
    reader.read("nettop: unrecognized option")
    let refused = reader.finish()
    #expect(refused == nil)
    reader.read(header)
    let empty = reader.finish()
    #expect(empty == NettopReader.Sample())
  }

  @Test func reads_programs_with_their_sockets() throws {
    let sample = try sample([
      "mail.v2.321,,,500,60,",
      "tcp4 192.0.2.10:50000<->198.51.100.7:443,en0,Established,480,55,",
      "tcp6 2001:db8::5.50001<->2001:db8::1.993,en0,Established,20,5,",
      "udp6 *.546<->*.*,en0,,0,7,",
      "tcp6 fe80::1%en0.50002<->fe80::2%en0.22,en0,Established,1,2,",
      "nameserver.99,,,,,",
      "tcp4 *:53<->*:*,,Listen,,,",
    ])
    #expect(sample.unread == 0)
    #expect(sample.sockets.map(\.name) == Array(repeating: "mail.v2", count: 4) + ["nameserver"])
    #expect(sample.sockets.map(\.process) == [321, 321, 321, 321, 99])
    #expect(sample.sockets[0].amount == Amount(received: 480, sent: 55))
    #expect(sample.sockets[0].remote.address == Address("198.51.100.7"))
    #expect(sample.sockets[1].remote.address == Address("2001:db8::1"))
    #expect(sample.sockets[1].remote.port == 993)
    #expect(sample.sockets[2].remote.address == nil)
    #expect(sample.sockets[2].isTalking)
    #expect(sample.sockets[3].remote.port == 22)
    #expect(sample.sockets[4].isListening)
    #expect(sample.sockets[4].amount == nil)
    #expect(sample.sockets.map(\.isOlder) == Array(repeating: true, count: 5))
  }

  @Test func a_missing_amount_is_unknown_and_not_zero() throws {
    let sample = try sample([
      "a.1,,,,,", "tcp4 192.0.2.10:1<->198.51.100.7:443,en0,Established,many,few,",
    ])
    #expect(sample.sockets.map(\.amount) == [nil])
  }

  @Test func columns_are_found_by_their_name() throws {
    let sample = try sample(
      ["a.1,,,", "udp4 192.0.2.10:1<->198.51.100.7:443,7,9,"], header: ",bytes_out,bytes_in,")
    #expect(sample.sockets.map(\.amount) == [Amount(received: 9, sent: 7)])
  }

  @Test func a_name_can_have_commas_and_look_like_a_socket() throws {
    let sample = try sample([
      "one, two.7,,,1,1,", "tcp4 192.0.2.1:1<->198.51.100.7:2,en0,Established,1,1,",
    ])
    #expect(sample.sockets.map(\.name) == ["one, two"])
  }

  @Test func what_cannot_be_read_is_counted() throws {
    let sample = try sample([
      "tcp4 192.0.2.1:1<->198.51.100.7:2,en0,Established,1,1,", "a.1,,,1,1,", "nonsense",
      "tcp4 192.0.2.1:1<->198.51.100:2,en0,Established,1,1,",
    ])
    #expect(sample.sockets.isEmpty)
    #expect(sample.unread == 3)
  }

  @Test func quic_is_read_and_a_line_of_another_kind_leaves_the_rest() throws {
    let sample = try sample([
      "mail.1,,,1,1,", "tcp4 192.0.2.1:1<->198.51.100.7:443,en0,Established,1,1,",
      "quic4 192.0.2.1:2<->198.51.100.7:443,en0,,2,2,",
      "quic6 2001:db8::5.3<->2001:db8::1.443,en0,,3,3,",
      "sctp4 192.0.2.1:4<->198.51.100.7:443,en0,,4,4,",
      "udp4 192.0.2.1:5<->198.51.100.7:443,en0,,5,5,",
    ])
    #expect(sample.sockets.map(\.local.port) == [1, 2, 3, 5])
    #expect(sample.sockets.map(\.transport.rawValue) == ["tcp", "quic", "quic", "udp"])
    #expect(sample.sockets.map(\.name) == ["mail", "mail", "mail", "mail"])
    #expect(sample.unread == 1)
  }

  /// A program chooses its own name, so it can look like a socket. What follows must not count for the one before.
  @Test(arguments: [
    "tcp6 ::1.5<->::2.77", "quic7 a<->b.77", "udp4 *:5<->1.1.1.1:5.77", "tcp6 *.5<->*.77",
  ])
  func a_name_that_looks_like_a_socket_hides_nobody(_ name: String) throws {
    let sample = try sample([
      "mail.1,,,1,1,", "\(name),,,9,9,",
      "tcp4 192.0.2.1:1<->198.51.100.7:443,en0,Established,9,9,",
    ])
    #expect(sample.sockets.isEmpty)
    #expect(sample.unread == 2)
  }

  @Test func only_the_first_look_is_older() throws {
    var reader = NettopReader()
    let socket = "tcp4 192.0.2.1:1<->198.51.100.7:2,en0,Established,1,1,"
    for line in [header, "a.1,,,1,1,", socket] { reader.read(line) }
    let one = reader.finish()
    let first = try #require(one)
    for line in [
      header, "a.1,,,1,1,", socket, socket.replacing("100.7:2", with: "100.8:2"), socket,
    ] {
      reader.read(line)
    }
    let two = reader.finish()
    let second = try #require(two)
    #expect(first.sockets.map(\.isOlder) == [true])
    #expect(second.sockets.map(\.isOlder) == [false, false, false])
    #expect(Set(second.sockets.map(\.id)).count == 3)
    #expect(second.sockets.contains { $0.id == first.sockets[0].id })
  }

  @Test func survives_any_line() {
    var random = SplitMix(seed: 7)
    let parts = [
      "tcp4 ", "udp6 ", "<->", ",", ".", ":", "*", "%", "1", "999999999999999999999", "\u{0}", "é",
      "bytes_in", "bytes_out", "state", ",,,", "::", "\r",
    ]
    var reader = NettopReader()
    for _ in 0..<20_000 {
      let line = (0..<Int.random(in: 0...12, using: &random)).map { _ in
        parts.randomElement(using: &random) ?? ""
      }
      reader.read(line.joined())
    }
    _ = reader.finish()
  }

  @Test func sockets_inside_this_mac_are_not_shown() {
    func socket(_ local: String?, _ remote: String?, _ amount: UInt64?) -> RawSocket {
      RawSocket(
        id: "a", process: 1, name: "a", transport: .udp,
        local: .init(address: local.flatMap { Address($0) }, port: 5),
        remote: .init(address: remote.flatMap { Address($0) }, port: 6), isListening: false,
        amount: amount.map { Amount(received: $0, sent: 0) }, isOlder: false)
    }
    #expect(!socket("127.0.0.1", "127.0.0.1", 5).isTalking)
    #expect(!socket("127.0.0.1", nil, 5).isTalking)
    #expect(!socket(nil, nil, 0).isTalking)
    #expect(socket(nil, nil, 5).isTalking)
    #expect(socket("192.0.2.1", "198.51.100.2", nil).isTalking)
  }
}
