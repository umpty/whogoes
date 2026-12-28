import Darwin
import Foundation
package import WhogoesCore

/// Asks the resolver of this Mac for the name that belongs to an address. That is a question over the network.
package enum NameLookup {
  /// The call waits for as long as the resolver wants, so it has a thread of its own.
  package static func name(of address: Address) async -> String? {
    await withCheckedContinuation { continuation in
      Thread.detachNewThread { continuation.resume(returning: ask(address)) }
    }
  }

  private static func ask(_ address: Address) -> String? {
    // SAFETY: a structure of zeros is what the call expects, with one flag.
    var hints = unsafe addrinfo()
    unsafe hints.ai_flags = AI_NUMERICHOST
    var found: UnsafeMutablePointer<addrinfo>?
    // SAFETY: the list is freed below, and the text has the size that is given.
    guard unsafe getaddrinfo(address.description, nil, &hints, &found) == 0,
      let first = unsafe found
    else { return nil }
    defer { unsafe freeaddrinfo(first) }
    var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    let code = unsafe getnameinfo(
      unsafe first.pointee.ai_addr, unsafe first.pointee.ai_addrlen, &text, socklen_t(text.count),
      nil, 0,
      NI_NAMEREQD)
    guard code == 0 else { return nil }
    let name = String(decoding: text.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    // Whoever owns the address writes what he likes, so only what is a name is one.
    return Domain(name)?.description
  }
}
