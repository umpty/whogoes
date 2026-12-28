package import Foundation

/// Two sources tell about the same connections, and neither of them about all. This finds what both of them tell, so
/// that it is counted once.
///
/// The framework is exact and says nothing about connections that a program makes with a network stack of its own, as
/// everything does that uses URLSession. It does not say that there are any. So a connection is only left out when
/// that connection is known, and never because its program is.
package struct Overlap: Sendable {
  /// What both sources call the same, apart from the local address, which can be missing in one of them.
  private struct Line: Hashable {
    let isTCP: Bool
    let port: UInt16
    let remote: RawSocket.End
    /// Several programs can wait on one port. Without another side only the process tells them apart.
    let process: Int32?

    init(_ socket: RawSocket) {
      // One source calls QUIC what the other calls UDP.
      isTCP = socket.transport == .tcp
      port = socket.local.port
      remote = socket.remote
      process = socket.remote.address == nil ? socket.process : nil
    }
  }

  private var exact: [String: RawSocket] = [:]
  private var closed: [(socket: RawSocket, date: Date)] = []
  /// The rows of the last look that were counted.
  private var rows: [Line: [RawSocket]] = [:]

  package init() {}

  private static func isSame(_ first: RawSocket, _ second: RawSocket) -> Bool {
    guard let one = first.local.address, let other = second.local.address else { return true }
    return one == other
  }

  /// A socket of the exact source. Gives the row that was counted for it until now, which has to be taken over.
  package mutating func add(_ socket: RawSocket) -> String? {
    let isNew = exact.updateValue(socket, forKey: socket.id) == nil
    let line = Line(socket)
    guard isNew, let place = rows[line]?.firstIndex(where: { Self.isSame($0, socket) }) else {
      return nil
    }
    return rows[line]?.remove(at: place).id
  }

  /// A look that began before the end still shows the socket.
  package mutating func close(_ socket: RawSocket, at date: Date) {
    exact[socket.id] = nil
    closed.append((socket, date))
  }

  /// What only the look has seen, which began at `start`.
  package mutating func rest(of look: [RawSocket], since start: Date) -> [RawSocket] {
    closed.removeAll { $0.date < start }
    let known = Dictionary(
      grouping: Array(exact.values) + closed.map(\.socket), by: { Line($0) })
    let rest = look.filter { row in
      !(known[Line(row)]?.contains { Self.isSame($0, row) } ?? false)
    }
    rows = Dictionary(grouping: rest) { Line($0) }
    return rest
  }
}
