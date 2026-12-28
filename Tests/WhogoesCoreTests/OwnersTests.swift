import Foundation
import Testing
import WhogoesCore

struct OwnersTests {
  private static let file = URL(filePath: #filePath).deletingLastPathComponent()
    .appending(path: "../../data/owners.xz")

  private func number(_ value: UInt64) -> [UInt8] {
    var (value, bytes) = (value, [UInt8]())
    while value > 127 {
      bytes.append(UInt8(value & 127) | 128)
      value >>= 7
    }
    return bytes + [UInt8(value)]
  }

  private func table(_ v4: [(String, Int)]) -> [UInt8] {
    let names = Array("\t\nUS\tExample Works\nNL\tVoorbeeld".utf8)
    var (starts, owners, before) = ([UInt8](), [UInt8](), UInt64(0))
    for (text, owner) in v4 {
      let start = (Address(text)?.high ?? 0) >> 32
      let step = start - before
      starts += number(step % 256 == 0 ? (step / 256) << 1 : (step << 1) | 1)
      owners += number(UInt64(owner))
      before = start
    }
    let none = number(0) + number(0)
    return Array("whogoes owners 1 2026-12-27\n".utf8) + number(UInt64(names.count)) + names
      + number(UInt64(v4.count)) + number(UInt64(starts.count)) + starts
      + number(UInt64(v4.count)) + number(UInt64(owners.count)) + owners + none + none
  }

  @Test func finds_the_network_around_an_address() throws {
    let owners = try Owners(
      table([("0.0.0.0", 0), ("203.0.112.0", 1), ("203.0.113.0", 2), ("203.0.113.9", 0)]))
    func name(_ text: String) -> String? { Address(text).flatMap(owners.owner)?.name }
    #expect(owners.date == "2026-12-27")
    #expect(name("203.0.112.255") == "Example Works")
    #expect(name("203.0.113.0") == "Voorbeeld")
    #expect(name("203.0.113.8") == "Voorbeeld")
    #expect(name("203.0.113.9") == nil)
    #expect(name("198.51.100.1") == nil)
    #expect(name("192.168.1.1") == nil)
    #expect(name("2001:db8::1") == nil)
  }

  /// Well known networks, looked up in the table that ships.
  @Test func the_table_that_ships_is_whole() throws {
    let owners = try Owners(packed: Data(contentsOf: Self.file))
    for (address, name) in [
      ("1.1.1.1", "Cloudflare"), ("8.8.8.8", "Google"), ("17.0.0.1", "Apple"),
      ("2606:4700:4700::1111", "Cloudflare"), ("2620:149::1", "Apple"), ("9.9.9.9", "Quad9"),
    ] {
      let owner = Address(address).flatMap(owners.owner)
      #expect(
        owner?.name.localizedCaseInsensitiveContains(name) == true,
        "\(address) \(String(describing: owner))")
    }
  }

  @Test func a_damaged_table_is_refused() throws {
    let whole = table([("0.0.0.0", 0), ("203.0.113.0", 2)])
    for count in 0..<whole.count - 1 {
      #expect(throws: Owners.Damaged.self) { try Owners(Array(whole.prefix(count))) }
    }
    var random = SplitMix(seed: 11)
    for _ in 0..<20_000 {
      var bytes = whole
      bytes[Int.random(in: 17..<bytes.count, using: &random)] = UInt8.random(
        in: 0...255, using: &random)
      guard let owners = try? Owners(bytes) else { continue }
      _ = Address("203.0.113.1").flatMap(owners.owner)
    }
    #expect(throws: Owners.Damaged.self) { try Owners(packed: Data("nothing".utf8)) }
  }
}
