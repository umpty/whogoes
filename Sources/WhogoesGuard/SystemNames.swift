import Foundation
import SystemConfiguration
package import WhogoesCore

/// Makes macOS ask our resolver. The setting belongs to this process: macOS removes it when the process ends, however
/// it ends.
package final class SystemNames {
  private static var service: CFString {
    "State:/Network/Service/io.github.umpty.whogoes/DNS" as CFString
  }
  private static var general: CFString { "State:/Network/Global/DNS" as CFString }
  private let store: SCDynamicStore

  package struct Refused: Error, CustomStringConvertible {
    package let description = "macOS refused the settings for names"
  }

  package init() throws {
    let options = [kSCDynamicStoreUseSessionKeys as String: true] as CFDictionary
    guard
      let store = SCDynamicStoreCreateWithOptions(
        nil, "whogoes" as CFString, options, nil, nil)
    else { throw Refused() }
    self.store = store
  }

  /// The resolvers that the network gave.
  package var servers: [Address] {
    let facts = SCDynamicStoreCopyValue(store, Self.general) as? [String: Any]
    let texts = facts?[kSCPropNetDNSServerAddresses as String] as? [String] ?? []
    return texts.compactMap { Address($0.prefix { $0 != "%" }) }
  }

  /// Sends every question to `port` on this Mac, except those that a VPN has asked for by their domain.
  package func ask(at port: UInt16) throws {
    let settings: [String: Any] = [
      kSCPropNetDNSServerAddresses as String: ["127.0.0.1"],
      "ServerPort": Int(port),
      kSCPropNetDNSSupplementalMatchDomains as String: [""],
      "SupplementalMatchDomainsNoSearch": 1,
    ]
    guard
      SCDynamicStoreAddTemporaryValue(store, Self.service, settings as CFDictionary)
        || SCDynamicStoreSetValue(store, Self.service, settings as CFDictionary)
    else { throw Refused() }
  }

  package func leave() {
    SCDynamicStoreRemoveValue(store, Self.service)
    Self.forget()
  }

  /// Makes macOS forget the answers it has. Without it a name that was just blocked is still known, and one that was
  /// just allowed is still missing.
  package static func forget() {
    _ = try? Tool.run("/usr/bin/dscacheutil", ["-flushcache"])
    _ = try? Tool.run("/usr/bin/killall", ["-HUP", "mDNSResponder"])
  }

  package var isAsking: Bool { SCDynamicStoreCopyValue(store, Self.service) != nil }

  /// Asks as any program does. Only our resolver knows the name. A setting that was just made takes a moment.
  package static func effect() -> GuardStatus.Effect {
    for round in 0..<4 {
      if round > 0 { Thread.sleep(forTimeInterval: 0.5) }
      if knowsCanary() { return .works }
    }
    return .fails
  }

  private static func knowsCanary() -> Bool {
    var hints = unsafe addrinfo()
    unsafe hints.ai_family = AF_INET
    var found: UnsafeMutablePointer<addrinfo>?
    // SAFETY: the list is freed at once, and only its being there counts.
    let code = unsafe getaddrinfo(Resolver.freshCanary, nil, &hints, &found)
    if let first = unsafe found { unsafe freeaddrinfo(first) }
    return code == 0
  }
}
