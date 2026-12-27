import Darwin
package import Foundation
package import WhogoesCore

/// Sees every connection of this Mac without any special right.
package actor Watcher: Watching {
  private enum Event: Sendable {
    case statistics(Statistics.Event)
    case nettop(NettopReader.Sample?)
  }

  private static let interval: TimeInterval = 5
  /// So long a look still counts as what is there now.
  private static let patience: TimeInterval = 35

  private let resolver: Resolver
  private var ledger = Ledger()
  private var statistics: Statistics?
  private let nettop = Nettop()
  private var listening: [Transport: [String: Set<UInt16>]] = [:]
  private var processes: [String: Set<Int32>] = [:]
  private var lastSample: Date?
  private var began: Date?
  private var lastLook: Date?
  private var hasStatistics = false
  private var seesEverybody = false
  /// When all sockets were asked for, until the answer was read. Answers never pile up behind a slow reader.
  private var asked: Date?
  private var task: Task<Void, Never>?
  private var feed: AsyncStream<Event>.Continuation?

  private let parts: Undocumented

  package init(using parts: Undocumented = Undocumented()) {
    self.parts = parts
    resolver = Resolver(using: parts)
  }

  package func start() {
    guard task == nil else { return }
    let (events, feed) = AsyncStream.makeStream(of: Event.self)
    self.feed = feed
    statistics = !parts.statistics ? nil : Statistics(using: parts) { feed.yield(.statistics($0)) }
    ask(at: Date())
    began = Date()
    look(at: Date())
    task = Task { [weak self] in
      for await event in events { await self?.handle(event) }
    }
  }

  package func stop() {
    task?.cancel()
    task = nil
    feed?.finish()
    feed = nil
    nettop.stop()
    statistics = nil
  }

  private func look(at date: Date) {
    guard let feed, lastLook.map({ date.timeIntervalSince($0) >= Self.interval }) ?? true else {
      return
    }
    if nettop.look(tell: { feed.yield(.nettop($0)) }) { lastLook = date }
  }

  private func handle(_ event: Event) {
    let date = Date()
    switch event {
    case .statistics(.all(let sockets)):
      (hasStatistics, asked) = (true, nil)
      if !seesEverybody {
        let user = getuid()
        seesEverybody = Set(sockets.map(\.process)).contains {
          Processes.user(of: $0).map { $0 != user } ?? false
        }
      }
      see(sockets, from: "statistics", isAll: true, at: date)
    case .statistics(.changed(let socket)):
      see([socket], from: "statistics", isAll: false, at: date)
    case .statistics(.closed(let socket)):
      see([socket], from: "statistics", isAll: false, at: date)
      ledger.forget(socket.id)
    case .nettop(let sample?):
      lastSample = date
      let user = getuid()
      let sockets = sample.sockets.filter { socket in
        // Where System Integrity Protection is off, the other source tells about everybody. Then this one would count
        // the same bytes again.
        guard !seesEverybody else { return false }
        guard hasStatistics else { return true }
        // Our own programs are told at once and to the last byte by the other source.
        return Processes.user(of: socket.process).map { $0 != user } ?? false
      }
      see(sockets, from: "nettop", isAll: true, at: date)
      ledger.keep(only: Set(sockets.map(\.id)), of: "nettop")
    case .nettop(nil): break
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

  private func ask(at date: Date) {
    if let asked, date.timeIntervalSince(asked) < Self.patience { return }
    asked = date
    statistics?.refresh()
  }

  package func take(at date: Date) -> Watched {
    ask(at: date)
    let isFresh = lastSample.map { date.timeIntervalSince($0) < Self.patience } ?? false
    look(at: date)
    let waited = began.map { date.timeIntervalSince($0) } ?? 0
    let sight: Sight =
      if isFresh { .everything } else if waited < Self.patience, lastSample == nil {
        .starting
      } else { hasStatistics ? .ownPrograms : .nothing }
    return Watched(entries: ledger.take(), open: ledger.open, sight: sight)
  }
}
