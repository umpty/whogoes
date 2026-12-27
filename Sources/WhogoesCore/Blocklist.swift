/// A list of others with what they want blocked. Anything in it can be wrong, so it is read with suspicion.
package struct Blocklist: Sendable, Equatable {
  package private(set) var domains: Set<Domain> = []
  package private(set) var networks: Set<Network> = []
  /// Lines that say nothing we understand, or something that a list may not decide.
  package private(set) var skipped = 0

  /// What a list can never block, because a Mac without it has no network at all. A rule of the user can.
  private static let kept: [Network] = [
    "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12",
    "192.168.0.0/16", "224.0.0.0/3", "::/8", "fc00::/7", "fe80::/10", "ff00::/8",
  ].compactMap { Network($0) }
  private static let widest = (v4: 8, v6: 19)

  package init() {}

  /// Reads names, addresses and networks, one per line, lines of a hosts file, and lines such as `||example.com^`.
  package init(_ text: String) {
    for line in text.utf8.split(whereSeparator: { $0 == 10 || $0 == 13 }) {
      read(Substring(line))
    }
  }

  private mutating func read(_ line: Substring) {
    var line = line
    if let mark = line.utf8.firstIndex(where: { $0 == UInt8(ascii: "#") }) { line = line[..<mark] }
    let words = line.split { $0 == " " || $0 == "\t" }
    guard let first = words.first, first.first != "!", first.first != "[" else { return }
    if words.count > 1, let address = Address(first) {
      // A hosts file sends names to this Mac or nowhere. Anything else is an entry that means something.
      guard Reach(address) == .thisMac else {
        skipped += 1
        return
      }
      for name in words.dropFirst() where !Self.isLocal(name) { add(domain: name) }
      return
    }
    guard words.count == 1 else {
      skipped += 1
      return
    }
    var name = first
    if name.hasPrefix("||") {
      name = name.dropFirst(2)
      guard name.last == "^" else {
        skipped += 1
        return
      }
      name = name.dropLast()
    }
    if name.hasPrefix("*.") { name = name.dropFirst(2) }
    if let network = Network(name) {
      add(network)
    } else if !Self.isLocal(name) {
      add(domain: name)
    }
  }

  private static func isLocal(_ name: Substring) -> Bool {
    let name = name.lowercased()
    return ["localhost", "localhost.localdomain", "local", "broadcasthost"].contains(name)
      || name.hasPrefix("ip6-")
  }

  private mutating func add(domain name: Substring) {
    // A name of one part is a whole country or `com`.
    guard let domain = Domain(name), domain.depth > 1 else {
      skipped += 1
      return
    }
    domains.insert(domain)
  }

  private mutating func add(_ network: Network) {
    let least = network.address.family == .v4 ? Self.widest.v4 : Self.widest.v6
    let isKept = Self.kept.contains { $0.contains(network) || network.contains($0) }
    guard network.length >= least, !isKept else {
      skipped += 1
      return
    }
    networks.insert(network)
  }

  package mutating func merge(_ other: Blocklist) {
    domains.formUnion(other.domains)
    networks.formUnion(other.networks)
    skipped += other.skipped
  }

  package var isEmpty: Bool { domains.isEmpty && networks.isEmpty }
}
