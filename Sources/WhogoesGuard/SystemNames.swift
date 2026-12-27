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

  package func leave() { SCDynamicStoreRemoveValue(store, Self.service) }

  package var isAsking: Bool { SCDynamicStoreCopyValue(store, Self.service) != nil }

  /// Asks as any program does. Only our resolver knows the name.
  package static func effect() -> GuardStatus.Effect {
    var hints = unsafe addrinfo()
    unsafe hints.ai_family = AF_INET
    var found: UnsafeMutablePointer<addrinfo>?
    // SAFETY: the list is freed at once, and only its being there counts.
    let code = unsafe getaddrinfo(Resolver.canary, nil, &hints, &found)
    if let first = unsafe found { unsafe freeaddrinfo(first) }
    return code == 0 ? .works : .fails
  }
}
