package enum Transport: String, Sendable, Hashable, CaseIterable { case tcp, udp, quic }

/// The other side of a connection.
package struct Peer: Hashable, Sendable {
  /// Missing for a socket that has no fixed other side, where macOS does not tell who it was.
  package let address: Address?
  package let port: UInt16
  package let transport: Transport

  package init(address: Address?, port: UInt16, transport: Transport) {
    self.address = address
    self.port = port
    self.transport = transport
  }
}

package struct Amount: Hashable, Sendable {
  package var received: UInt64
  package var sent: UInt64

  package static let zero = Amount(received: 0, sent: 0)

  package init(received: UInt64, sent: UInt64) {
    self.received = received
    self.sent = sent
  }

  package var total: UInt64 { received &+ sent }

  package static func + (first: Amount, second: Amount) -> Amount {
    Amount(
      received: first.received.addingClamped(second.received),
      sent: first.sent.addingClamped(second.sent))
  }

  package static func += (first: inout Amount, second: Amount) { first = first + second }
}

extension UInt64 {
  fileprivate func addingClamped(_ other: UInt64) -> UInt64 {
    let (sum, overflow) = addingReportingOverflow(other)
    return overflow ? .max : sum
  }
}

/// One socket at one moment, as the system tells it.
package struct Sighting: Sendable {
  /// The same for as long as the socket lives.
  package let socket: String
  package let program: Program
  /// The other program that has a part in it: the one that started a command, or the service that works for an application.
  package let via: String?
  package let peer: Peer
  /// What the socket carried since it was made. Missing when the system did not say.
  package let amount: Amount?
  /// Whether the socket was there before anybody looked, so that its amount is from an earlier time.
  package let isOlder: Bool
  package let isIncoming: Bool

  package init(
    socket: String, program: Program, via: String? = nil, peer: Peer, amount: Amount?,
    isOlder: Bool = false, isIncoming: Bool = false
  ) {
    self.socket = socket
    self.program = program
    self.via = via
    self.peer = peer
    self.amount = amount
    self.isOlder = isOlder
    self.isIncoming = isIncoming
  }
}
