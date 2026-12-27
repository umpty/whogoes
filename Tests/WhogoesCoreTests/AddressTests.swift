import Darwin
import Testing
import WhogoesCore

struct AddressTests {
  /// What the system makes of the same text.
  private func system(_ text: String) -> [UInt8]? {
    var bytes = [UInt8](repeating: 0, count: 16)
    let isV6 = text.contains(":")
    // SAFETY: both families fit into 16 bytes.
    guard unsafe inet_pton(isV6 ? AF_INET6 : AF_INET, text, &bytes) == 1 else { return nil }
    if isV6, bytes[..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xff, bytes[11] == 0xff {
      return Array(bytes[12...])
    }
    return isV6 ? bytes : Array(bytes[..<4])
  }

  private func bytes(_ address: Address) -> [UInt8] {
    let halves = [address.high, address.low]
    return (0..<address.bitCount / 8).map {
      UInt8(truncatingIfNeeded: halves[$0 / 8] >> (56 - 8 * UInt64($0 % 8)))
    }
  }

  @Test(arguments: [
    "192.0.2.1", "0.0.0.0", "255.255.255.255", "256.1.1.1", "1.2.3", "1.2.3.4.5", "1..2.3", "", ".",
    "2001:db8::1", "::", "::1", "1::", "fe80::1", "1:2:3:4:5:6:7:8", "1:2:3:4:5:6:7", "1::2::3",
    ":1", "1:", ":::", "12345::", "g::", "::ffff:192.0.2.1", "::192.0.2.1", "1:2:3:4:5:6:1.2.3.4",
    "1:2:3:4:5:6:7:1.2.3.4", "::1.2.3", "1:2:3:4:5:6:7::", "::2:3:4:5:6:7:8", "1:2:3:4::5:6:7:8",
    "1.2.3.4 ", " 1.2.3.4", "+1.2.3.4", "1.2.3.\u{0661}",
  ])
  func reads_like_the_system(_ text: String) {
    #expect(Address(text).map(bytes) == system(text))
  }

  @Test func writes_like_the_system_and_reads_it_back() throws {
    var random = SplitMix(seed: 1)
    for _ in 0..<5000 {
      // Zeros in random places, because the short forms are about them.
      let mask = random.next() & random.next()
      func half() -> UInt64 {
        (0..<4).reduce(0) { part, _ in
          part << 16 | (random.next() & 1 == 0 ? 0 : random.next() & 0xffff & mask)
        }
      }
      let address = Address(high: half(), low: half())
      let text = address.description
      #expect(Address(text) == address)
      #expect(system(text) == bytes(address))
      var raw = bytes(address)
      guard address.family == .v6 else { continue }
      var buffer = [CChar](repeating: 0, count: 64)
      // SAFETY: the buffer is larger than the longest address.
      unsafe _ = inet_ntop(AF_INET6, &raw, &buffer, 64)
      let written = String(
        decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
      // The system writes the last part of some addresses with dots.
      if !written.contains(".") { #expect(text == written) }
    }
  }

  @Test func a_leading_zero_is_refused() { #expect(Address("192.0.2.010") == nil) }

  @Test func networks_hold_their_addresses_and_no_others() throws {
    let network = try #require(Network("192.0.2.77/25"))
    #expect(network.description == "192.0.2.0/25")
    #expect(network.contains(try #require(Address("192.0.2.127"))))
    #expect(!network.contains(try #require(Address("192.0.2.128"))))
    #expect(!network.contains(try #require(Address("::1"))))
    let wide = try #require(Network("2001:db8::/65"))
    #expect(wide.contains(try #require(Address("2001:db8::7fff:0:0:1"))))
    #expect(!wide.contains(try #require(Address("2001:db8::8000:0:0:1"))))
    #expect(try #require(Network("0.0.0.0/0")).contains(try #require(Address("203.0.113.9"))))
    #expect(try #require(Network("::/0")).contains(wide))
    #expect(!wide.contains(try #require(Network("2001:db8::/64"))))
  }

  @Test(arguments: [
    "1.2.3.4/33", "::/129", "1.2.3.4/", "1.2.3.4/+8", "1.2.3.4/-1", "/8", "1.2.3.4/8/8",
  ])
  func refuses_networks_that_are_none(_ text: String) { #expect(Network(text) == nil) }

  @Test func tells_how_far_away_an_address_is() throws {
    for (text, reach) in [
      ("127.0.0.1", Reach.thisMac), ("::1", .thisMac), ("192.168.1.1", .localNetwork),
      ("172.31.0.1", .localNetwork), ("172.32.0.1", .internet), ("fe80::1", .localNetwork),
      ("fd00::1", .localNetwork), ("2001:db8::1", .internet), ("100.64.0.1", .localNetwork),
      ("224.0.0.251", .localNetwork), ("::ffff:10.0.0.1", .localNetwork),
    ] {
      #expect(Reach(try #require(Address(text))) == reach, "\(text)")
    }
  }
}

struct SplitMix: RandomNumberGenerator {
  private var state: UInt64
  init(seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9e37_79b9_7f4a_7c15
    var value = state
    value = (value ^ value >> 30) &* 0xbf58_476d_1ce4_e5b9
    value = (value ^ value >> 27) &* 0x94d0_49bb_1331_11eb
    return value ^ value >> 31
  }
}
