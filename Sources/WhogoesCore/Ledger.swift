package import Foundation

/// What was added to the history of one program with one peer.
package struct Entry: Sendable, Equatable {
  package let program: Program
  package let peer: Peer
  package var via: String?
  package var isIncoming: Bool
  package var connections: Int
  package var amount: Amount
  /// Whether an amount could not be read, so that the real one may be larger.
  package var isPartial: Bool
  package var first: Date
  package var last: Date

  package init(
    program: Program, peer: Peer, via: String? = nil, isIncoming: Bool = false,
    connections: Int, amount: Amount, isPartial: Bool = false, first: Date, last: Date
  ) {
    self.program = program
    self.peer = peer
    self.via = via
    self.isIncoming = isIncoming
    self.connections = connections
    self.amount = amount
    self.isPartial = isPartial
    self.first = first
    self.last = last
  }
}

/// Turns the counters of sockets, which only grow, into what was added since the last time.
package struct Ledger: Sendable {
  package struct Key: Hashable, Sendable {
    package let program: String
    package let peer: Peer

    package init(program: String, peer: Peer) {
      self.program = program
      self.peer = peer
    }
  }

  private struct Socket {
    var key: Key
    var amount: Amount?
  }

  private var sockets: [String: Socket] = [:]
  private var entries: [Key: Entry] = [:]

  package init() {}

  package mutating func see(_ sighting: Sighting, at date: Date) {
    let key = Key(program: sighting.program.id, peer: sighting.peer)
    let known = sockets[sighting.socket]
    var added = Amount.zero
    if let amount = sighting.amount {
      if let before = known?.amount {
        // A counter that went back is that of a new socket in the same place.
        let isNew = amount.received < before.received || amount.sent < before.sent
        added =
          isNew
          ? amount
          : Amount(received: amount.received - before.received, sent: amount.sent - before.sent)
      } else if !sighting.isOlder {
        added = amount
      }
    }
    sockets[sighting.socket] = Socket(key: key, amount: sighting.amount ?? known?.amount)

    let isNew = known.map { $0.key != key } ?? true
    let isPartial = sighting.amount == nil
    // Before a socket has a peer it may have asked for names, and that belongs to nobody we know.
    guard isNew || added.total > 0 || entries[key] != nil else { return }
    var entry =
      entries[key]
      ?? Entry(
        program: sighting.program, peer: sighting.peer, connections: 0, amount: .zero, first: date,
        last: date)
    entry.via = sighting.via ?? entry.via
    entry.isIncoming = sighting.isIncoming
    entry.connections += isNew ? 1 : 0
    entry.amount += added
    entry.isPartial = entry.isPartial || isPartial
    if isNew || added.total > 0 { entry.last = date }
    entries[key] = entry
  }

  /// The same socket, told by another source from now on.
  package mutating func move(_ socket: String, to other: String) {
    guard sockets[other] == nil, let known = sockets.removeValue(forKey: socket) else { return }
    sockets[other] = known
  }

  package mutating func forget(_ socket: String) { sockets[socket] = nil }

  /// Forgets every socket of a source that is not in `open`.
  package mutating func keep(only open: Set<String>, of prefix: String) {
    sockets = sockets.filter { !$0.key.hasPrefix(prefix) || open.contains($0.key) }
  }

  /// The peers that have an open socket now, with their number.
  package var open: [Key: Int] {
    sockets.values.reduce(into: [:]) { $0[$1.key, default: 0] += 1 }
  }

  /// Hands over what was added and starts again from zero.
  package mutating func take() -> [Entry] {
    defer { entries = [:] }
    return Array(entries.values)
  }
}
