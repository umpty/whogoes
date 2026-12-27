/// How far away an address is.
package enum Reach: String, Sendable, CaseIterable {
  case internet, localNetwork, thisMac

  private static let near: [Network] = [
    "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "100.64.0.0/10",
    "224.0.0.0/4", "255.255.255.255", "fe80::/10", "fc00::/7", "ff00::/8",
  ].compactMap { Network($0) }
  private static let own: [Network] = ["127.0.0.0/8", "::1", "0.0.0.0", "::"].compactMap {
    Network($0)
  }

  package init(_ address: Address) {
    if Self.own.contains(where: { $0.contains(address) }) {
      self = .thisMac
    } else if Self.near.contains(where: { $0.contains(address) }) {
      self = .localNetwork
    } else {
      self = .internet
    }
  }
}
