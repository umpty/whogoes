/// A socket as the system lists it, before anybody asked which program its process is.
package struct RawSocket: Sendable, Equatable {
  package struct End: Sendable, Equatable {
    package let address: Address?
    package let port: UInt16

    package init(address: Address?, port: UInt16) {
      self.address = address
      self.port = port
    }
  }

  package var id: String
  package var process: Int32
  package var name: String
  package var transport: Transport
  package var local: End
  package var remote: End
  package var isListening: Bool
  package var amount: Amount?
  package var isOlder: Bool
  /// The files of the process and of the one that started it, asked at once because a process can end at any moment.
  package var origin: Origin?

  package struct Origin: Sendable, Hashable {
    package let path: String?
    package let starter: String?

    package init(path: String?, starter: String?) {
      self.path = path
      self.starter = starter
    }
  }

  package init(
    id: String, process: Int32, name: String, transport: Transport, local: End, remote: End,
    isListening: Bool, amount: Amount?, isOlder: Bool, origin: Origin? = nil
  ) {
    self.id = id
    self.process = process
    self.name = name
    self.transport = transport
    self.local = local
    self.remote = remote
    self.isListening = isListening
    self.amount = amount
    self.isOlder = isOlder
    self.origin = origin
  }

  /// Whether there is something to tell: another side, or an amount that went to somebody unknown.
  package var isTalking: Bool {
    guard !isListening else { return false }
    if let address = remote.address { return Reach(address) != .thisMac }
    if let address = local.address, Reach(address) == .thisMac, local.port != 0,
      address.isLoopback
    {
      return false
    }
    return (amount?.total ?? 0) > 0
  }

  /// The other side. Somebody who comes in has a port that means nothing, so there it is ours.
  package func peer(isIncoming: Bool) -> Peer {
    Peer(
      address: remote.address, port: isIncoming ? local.port : remote.port, transport: transport)
  }
}

extension Address {
  package var isLoopback: Bool {
    family == .v4 ? high >> 56 == 127 : high == 0 && low == 1
  }
}
