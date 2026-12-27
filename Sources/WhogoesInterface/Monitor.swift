package import Foundation
import Observation
package import WhogoesCore
package import WhogoesStorage

package enum Span: String, CaseIterable, Sendable {
  case today = "Today"
  case week = "7 Days"
  case month = "30 Days"
  case all = "All"

  package func start(at now: Date, in calendar: Calendar) -> Date? {
    let today = calendar.startOfDay(for: now)
    return switch self {
    case .today: today
    case .week: calendar.date(byAdding: .day, value: -6, to: today)
    case .month: calendar.date(byAdding: .day, value: -29, to: today)
    case .all: nil
    }
  }
}

package struct Rate: Sendable, Equatable {
  package var received: UInt64 = 0
  package var sent: UInt64 = 0

  package init(received: UInt64 = 0, sent: UInt64 = 0) {
    self.received = received
    self.sent = sent
  }
}

package struct PeerRow: Identifiable, Hashable, Sendable {
  package let peer: PeerTotal
  package let program: String
  package let open: Int
  package let words: String
  package var id: Int64 { peer.id }
  /// Open ones are the most recent.
  package var order: Date { open > 0 ? .distantFuture : peer.last }
  package var received: UInt64 { peer.total.amount.received }
  package var sent: UInt64 { peer.total.amount.sent }
  package var address: Address { peer.peer.address ?? Address(v4: 0) }
  package var port: UInt16 { peer.peer.port }
  package var via: String { peer.via ?? "" }
}

/// Owns what is known and what of it is shown.
@MainActor
@Observable
package final class Monitor {
  package enum Interval {
    package static let shown = Duration.seconds(2)
    package static let hidden = Duration.seconds(10)
  }

  /// Nil stands for all programs.
  package var selection: Program.ID? { didSet { if selection != oldValue { reload() } } }
  package var span = Span.today { didSet { if span != oldValue { reload() } } }
  package var search = "" { didSet { if search != oldValue { reload() } } }
  package private(set) var programs: [ProgramTotal] = []
  package private(set) var peers: [PeerRow] = []
  package private(set) var recent: [ProgramTotal] = []
  package private(set) var rates: [Program.ID: Rate] = [:]
  package private(set) var rate = Rate()
  package private(set) var sight = Sight.starting
  package private(set) var problem: String?
  package private(set) var hasLoaded = false
  /// How many views are on the screen that show something of this.
  @ObservationIgnored package var viewers = 0 {
    didSet { if viewers > oldValue { wake?.yield() } }
  }

  @ObservationIgnored private let watching: any Watching
  @ObservationIgnored private let history: History
  @ObservationIgnored private let calendar: Calendar
  @ObservationIgnored private var open: [Ledger.Key: Int] = [:]
  @ObservationIgnored private var waiting: [Entry] = []
  @ObservationIgnored private var lastTick: Date?
  @ObservationIgnored private var lastRemoval: Date?
  @ObservationIgnored private var loading: Task<Void, Never>?
  @ObservationIgnored private var wake: AsyncStream<Void>.Continuation?
  @ObservationIgnored package var keeps: () -> Keeping = { .quarter }

  package init(watching: any Watching, history: History, calendar: Calendar = .autoupdatingCurrent)
  {
    self.watching = watching
    self.history = history
    self.calendar = calendar
  }

  /// Watches until the task is cancelled.
  package func run() async {
    let (wakes, wake) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    self.wake = wake
    await watching.start()
    while !Task.isCancelled {
      await tick(at: Date())
      let pause = viewers > 0 ? Interval.shown : Interval.hidden
      let alarm = Task {
        try? await Task.sleep(for: pause)
        wake.yield()
      }
      for await _ in wakes { break }
      alarm.cancel()
    }
    await watching.stop()
  }

  /// Stops watching. `run` does the same when its task ends.
  package func end() async { await watching.stop() }

  package func tick(at now: Date) async {
    let watched = await watching.take(at: now)
    sight = watched.sight
    open = watched.open
    measure(watched.entries, at: now)
    // What could not be written is tried again, so a full disk loses nothing for as long as we run.
    waiting += watched.entries
    do {
      try await history.record(waiting)
      waiting = []
      if lastRemoval.map({ now.timeIntervalSince($0) > 3600 }) ?? true {
        try await history.remove(before: now - Double(keeps().rawValue) * 86400)
        lastRemoval = now
      }
      problem = nil
    } catch {
      problem = "History not saved"
      if waiting.count > 10_000 { waiting.removeFirst(waiting.count - 10_000) }
    }
    if viewers > 0 { await load(at: now) }
  }

  private func measure(_ entries: [Entry], at now: Date) {
    defer { lastTick = now }
    guard let lastTick, now > lastTick else { return }
    let seconds = max(1, now.timeIntervalSince(lastTick))
    var amounts: [Program.ID: Amount] = [:]
    for entry in entries { amounts[entry.program.id, default: .zero] += entry.amount }
    rates = amounts.mapValues {
      Rate(
        received: UInt64(Double($0.received) / seconds), sent: UInt64(Double($0.sent) / seconds))
    }
    rate = Rate(
      received: rates.values.reduce(0) { $0 &+ $1.received },
      sent: rates.values.reduce(0) { $0 &+ $1.sent })
  }

  private func reload() {
    loading?.cancel()
    loading = Task { await load(at: Date()) }
  }

  package func load(at now: Date) async {
    let start = span.start(at: now, in: calendar)
    do {
      let recent = try await history.programs(since: Span.today.start(at: now, in: calendar))
      var programs = try await history.programs(since: start, search: search)
      var peers = try await history.peers(of: selection, since: start, search: search)
      if Task.isCancelled { return }
      // A choice that a search or a span leaves nothing of would show an empty window beside a full list.
      if let chosen = selection, !programs.contains(where: { $0.id == chosen }) {
        selection = nil
        peers = try await history.peers(since: start, search: search)
      }
      programs.sort { first, second in
        first.total.amount.total != second.total.amount.total
          ? first.total.amount.total > second.total.amount.total : first.id < second.id
      }
      let names = Dictionary(programs.map { ($0.id, $0.program.name) }) { first, _ in first }
      self.recent = recent
      self.programs = programs
      self.peers = peers.map { peer in
        PeerRow(
          peer: peer, program: names[peer.program] ?? "",
          open: open[.init(program: peer.program, peer: peer.peer)] ?? 0,
          words: Words.address(peer.peer))
      }
      hasLoaded = true
    } catch {
      problem = "History cannot be read"
    }
  }

  package func removeAll() async {
    do {
      try await history.removeAll()
      waiting = []
      await load(at: Date())
    } catch {
      problem = "History not deleted"
    }
  }

  package var title: String { chosen?.program.name ?? "All Programs" }
  package var chosen: ProgramTotal? { programs.first { $0.id == selection } }

  package func isOpen(_ program: Program.ID) -> Bool {
    open.keys.contains { $0.program == program }
  }
}
