/// Writes an `Enforcement` in the language of `pf`, the packet filter of macOS.
package enum PacketFilter {
  /// The kernel takes 200,000 entries for all tables together, and while a list is replaced the old one and the new
  /// one are both there. More is refused before anything is loaded.
  package static let most = 90_000
  /// An address that nobody has. It is always blocked, so that a try to reach it shows whether the filter works.
  package static let canary = (address: Address(v4: 0xc000_0201), port: UInt16(9))

  package struct TooMany: Error, CustomStringConvertible {
    package let count: Int
    package var description: String {
      "\(count) networks are more than the \(most) that the packet filter takes"
    }
  }

  /// What stays inside this Mac is left out of every line. Nothing here passes a packet, so another firewall keeps
  /// what it has closed. A connection that is refused ends at once, and does not wait for an answer.
  package static func text(_ enforcement: Enforcement) throws -> String {
    let count = enforcement.blocks.reduce(0) { $0 + $1.networks.count + $1.holes.count }
    guard count <= most else { throw TooMany(count: count) }
    var tables = ""
    var lines =
      "block return out quick on ! lo0 proto tcp from any to \(canary.address) port \(canary.port)\n"
    for (number, block) in enforcement.blocks.enumerated() {
      let name = "whogoes\(number)"
      let entries =
        block.networks.subtracting(block.holes).map(\.description).sorted()
        + block.holes.map { "! \($0)" }.sorted()
      tables += "table <\(name)> { \(entries.joined(separator: " ")) }\n"
      for transport in block.transport.map({ [$0] }) ?? protocols(for: block.ports) {
        lines += line(name, transport, block.ports)
      }
      if block.transport == nil, block.ports == .all { lines += line(name, nil, block.ports) }
    }
    return tables + lines
  }

  private static func protocols(for ports: Ports) -> [Transport] {
    ports == .all ? [] : Transport.allCases
  }

  private static func line(_ table: String, _ transport: Transport?, _ ports: Ports) -> String {
    let what = transport.map { " proto \($0.rawValue)" } ?? ""
    let range =
      ports == .all
      ? ""
      : ports.first == ports.last ? " port \(ports.first)" : " port \(ports.first):\(ports.last)"
    return "block return out quick on ! lo0\(what) from any to <\(table)>\(range)\n"
  }
}
