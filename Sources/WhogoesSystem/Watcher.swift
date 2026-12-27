import Darwin
package import Foundation
package import WhogoesCore

/// Sees every connection of this Mac without any special right.
package actor Watcher: Watching {
  private enum Event: Sendable {
    case statistics(Statistics.Event)
    case nettop(NettopReader.Sample?)
  }

  private static let patience: TimeInterval = 3 * Double(Nettop.interval) + 5

  private let resolver = Resolver()
  private var ledger = Ledger()
  private var statistics: Statistics?
  private var nettop: Nettop?
  private var listening: [Transport: [String: Set<UInt16>]] = [:]
  private var processes: [String: Set<Int32>] = [:]
  private var lastSample: Date?
  private var lastStart: Date?
  private var hasStatistics = false
  private var task: Task<Void, Never>?
  private var feed: AsyncStream<Event>.Continuation?

  package init() {}

  package func start() {
    guard task == nil else { return }
    let (events, feed) = AsyncStream.makeStream(of: Event.self)
    self.feed = feed
    statistics = Statistics { feed.yield(.statistics($0)) }
    statistics?.refresh()
    startNettop()
    task = Task { [weak self] in
      for await event in events { await self?.handle(event) }
    }
  }

  package func stop() {
    task?.cancel()
    task = nil
    feed?.finish()
    feed = nil
    nettop?.stop()
    nettop = nil
    statistics = nil
  }

  private func startNettop() {
    guard let feed else { return }
    lastStart = Date()
    nettop?.stop()
    nettop = try? Nettop { feed.yield(.nettop($0)) }
  }

  private func handle(_ event: Event) {
    let date = Date()
    switch event {
    case .statistics(.sockets(let sockets)):
      hasStatistics = true
      see(sockets, from: "statistics", isAll: sockets.count != 1, at: date)
    case .statistics(.closed(let socket)):
      see([socket], from: "statistics", isAll: false, at: date)
      ledger.forget(socket.id)
    case .nettop(let sample?):
      lastSample = date
      let user = getuid()
      let sockets = sample.sockets.filter { socket in
        guard hasStatistics else { return true }
        // Our own programs are told at once and to the last byte by the other source.
        return Processes.user(of: socket.process).map { $0 != user } ?? false
      }
      see(sockets, from: "nettop", isAll: true, at: date)
      ledger.keep(only: Set(sockets.map(\.id)), of: "nettop")
    case .nettop(nil):
      nettop = nil
    }
  }

  private func see(_ sockets: [RawSocket], from source: String, isAll: Bool, at date: Date) {
    if isAll {
      for transport in Transport.allCases {
        listening[transport, default: [:]][source] = Set(
          sockets.filter { $0.transport == transport && $0.isListening }.map(\.local.port))
      }
      processes[source] = Set(sockets.map(\.process))
      resolver.keep(only: processes.values.reduce(into: []) { $0.formUnion($1) })
    }
    for socket in sockets where socket.isTalking {
      let found = resolver.find(socket)
      let isIncoming =
        socket.remote.address != nil
        && listening[socket.transport, default: [:]].values.contains {
          $0.contains(socket.local.port)
        }
      ledger.see(
        Sighting(
          socket: socket.id, program: found.program, via: found.via,
          peer: socket.peer(isIncoming: isIncoming), amount: socket.amount,
          isOlder: socket.isOlder, isIncoming: isIncoming), at: date)
    }
  }

  package func take(at date: Date) -> Watched {
    statistics?.refresh()
    let isFresh = lastSample.map { date.timeIntervalSince($0) < Self.patience } ?? false
    let waited = lastStart.map { date.timeIntervalSince($0) } ?? 0
    if feed != nil, !isFresh, waited > Self.patience { startNettop() }
    let sight: Sight =
      if isFresh { .everything } else if waited < Self.patience, lastSample == nil {
        .starting
      } else { hasStatistics ? .ownPrograms : .nothing }
    return Watched(entries: ledger.take(), open: ledger.open, sight: sight)
  }
}
