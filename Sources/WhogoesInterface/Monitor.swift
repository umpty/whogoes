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
  package var owner: String { peer.owner ?? "" }
}

/// Owns what is known and what of it is shown.
@MainActor
@Observable
package final class Monitor {
  package enum Interval {
    package static let shown = Duration.seconds(1)
    package static let hidden = Duration.seconds(10)
  }

  /// Nil stands for all programs.
  package var selection: Program.ID? { didSet { if selection != oldValue { reload() } } }
  package var span = Span.today { didSet { if span != oldValue { reload() } } }
  package var search = "" { didSet { if search != oldValue { reload() } } }
  package private(set) var programs: [ProgramTotal] = []
  package private(set) var peers: [PeerRow] = []
  /// How many there are, also those that are too many to show.
  package private(set) var peerCount = 0
  package static let mostPeers = 2000
  package private(set) var recent: [ProgramTotal] = []
  package private(set) var rate = Rate()
  package private(set) var sight = Sight.starting
  package private(set) var problem: String?
  package private(set) var unread = 0
  /// Whether a history was put aside, since the start.
  package private(set) var wasDamaged = false
  package private(set) var hasLoaded = false
  /// While the pointer is on a list, its rows stay where they are.
  package var isPointed = false { didSet { if isPointed != oldValue { arrange() } } }
  package enum Place: Hashable, Sendable { case panel, window }
  /// What is on the screen now. The rest is not loaded.
  @ObservationIgnored package private(set) var places: Set<Place> = []

  package func show(_ place: Place) {
    places.insert(place)
    nextLoad = nil
    wake?.yield()
  }

  package func hide(_ place: Place) {
    places.remove(place)
    isPointed = false
  }

  @ObservationIgnored private let watching: any Watching
  @ObservationIgnored private let history: History
  @ObservationIgnored private let calendar: Calendar
  @ObservationIgnored private let shown: Duration
  @ObservationIgnored private let hidden: Duration
  private static let writeInterval: TimeInterval = 9
  private static let rest = 40
  @ObservationIgnored private var nextLoad: ContinuousClock.Instant?
  @ObservationIgnored private var open: [Ledger.Key: Int] = [:]
  @ObservationIgnored private var waiting: [Entry] = []
  /// Whether the speed is shown all the time, so that it has to be measured all the time.
  @ObservationIgnored package var showsRate = false {
    didSet { if showsRate, !oldValue { wake?.yield() } }
  }

  @ObservationIgnored private var speedometer = Speedometer()
  @ObservationIgnored private var programOrder = SteadyOrder<Program.ID>()
  @ObservationIgnored private var recentOrder = SteadyOrder<Program.ID>()
  @ObservationIgnored private var lastWrite: Date?
  @ObservationIgnored private var lastRemoval: Date?
  @ObservationIgnored private var loading: Task<Void, Never>?
  @ObservationIgnored private var wake: AsyncStream<Void>.Continuation?
  @ObservationIgnored package var keeps: () -> Keeping = { .quarter }
  /// Finds the name of an address, or nothing when it has none. Missing as long as the user did not ask for names.
  @ObservationIgnored package var lookUp: (@Sendable (Address) async -> String?)?
  private static let mostLookUps = 8
  @ObservationIgnored package private(set) var naming: Task<Void, Never>?
  /// Grows with each wish for another list, so that an answer to an older wish is not shown.
  @ObservationIgnored private var wish = 0

  package init(
    watching: any Watching, history: History, calendar: Calendar = .autoupdatingCurrent,
    shown: Duration = Interval.shown, hidden: Duration = Interval.hidden
  ) {
    self.shown = shown
    self.hidden = hidden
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
      let pause = !places.isEmpty || showsRate ? shown : hidden
      let alarm = Task {
        // An alarm that was called off must not wake anybody, or the loop would never rest again.
        if (try? await Task.sleep(for: pause)) != nil { wake.yield() }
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
    if sight != watched.sight { sight = watched.sight }
    if unread != watched.unread { unread = watched.unread }
    open = watched.open
    let added = watched.entries.reduce(Amount.zero) { $0 + $1.amount }
    speedometer.add(added, at: now)
    if rate != speedometer.rate { rate = speedometer.rate }
    // What could not be written is tried again, so a full disk loses nothing for as long as we run.
    waiting += watched.entries
    let isDue = lastWrite.map { now.timeIntervalSince($0) >= Self.writeInterval } ?? true
    guard !places.isEmpty || isDue else { return }
    lastWrite = now
    // Taken away before the write, so that another tick in the meantime, as when quitting, does not write them again.
    let batch = waiting
    waiting = []
    do {
      let news = try await history.record(batch)
      if watched.unread > 0 { try await history.note(unread: watched.unread, at: now) }
      await tell(news, at: now)
      if lastRemoval.map({ now.timeIntervalSince($0) > 3600 }) ?? true {
        try await history.remove(before: now - Double(keeps().rawValue) * 86400)
        lastRemoval = now
      }
      if problem != nil { problem = nil }
    } catch {
      problem = "History not saved"
      waiting = batch + waiting
      if waiting.count > 10_000 { waiting.removeFirst(waiting.count - 10_000) }
    }
    if !wasDamaged, await history.wasDamaged { wasDamaged = true }
    if places.contains(.window), let lookUp, naming == nil {
      // Beside the watching, because a resolver that does not answer takes half a minute.
      naming = Task {
        await addNames(with: lookUp, at: now)
        naming = nil
      }
    }
    guard !places.isEmpty, nextLoad.map({ ContinuousClock.now >= $0 }) ?? true else { return }
    let began = ContinuousClock.now
    await load(at: now)
    // A table takes more to draw than the panel, so the window follows every second look.
    let least = places.contains(.window) ? shown * 3 / 2 : .zero
    nextLoad = .now + Self.pause(after: began.duration(to: .now), least: least)
  }

  /// A long history takes longer to read, and is then read less often. But a busy Mac is when somebody looks, so the
  /// window never stands still for long.
  package static func pause(after took: Duration, least: Duration) -> Duration {
    max(min(took * rest, .seconds(10)), least)
  }

  /// A few at a time, and only while somebody looks.
  private func addNames(with lookUp: @escaping @Sendable (Address) async -> String?, at now: Date)
    async
  {
    guard
      let addresses = try? await history.addressesWithoutHost(
        since: now - 86400, limit: Self.mostLookUps), !addresses.isEmpty
    else { return }
    await withTaskGroup(of: (Address, String?).self) { group in
      for address in addresses { group.addTask { (address, await lookUp(address)) } }
      for await (address, name) in group where self.lookUp != nil {
        try? await history.setHost(name ?? "", of: address)
      }
    }
  }

  package func forgetNames() async { try? await history.removeHosts() }

  /// Gets what is worth a message, when the user wants messages.
  @ObservationIgnored package var notify: ((Notice) -> Void)?

  private func tell(_ news: News, at now: Date) async {
    guard let notify, news != News() else { return }
    let began = (try? await history.began()) ?? nil
    if let notice = Notice(news, began: began, now: now) { notify(notice) }
  }

  private func reload() {
    wish += 1
    loading?.cancel()
    loading = Task { await load(at: Date()) }
  }

  package func load(at now: Date) async {
    let wish = wish
    let start = span.start(at: now, in: calendar)
    do {
      if places.contains(.panel) {
        latestRecent = try await history.programs(since: Span.today.start(at: now, in: calendar))
        arrange()
      }
      guard places.contains(.window) else { return }
      var programs = try await history.programs(since: start, search: search)
      let peers = try await history.peers(
        of: selection, since: start, search: search, limit: Self.mostPeers)
      // A choice that a search or a span leaves nothing of would show an empty window beside a full list.
      if wish == self.wish, let chosen = selection, !programs.contains(where: { $0.id == chosen }) {
        // This is a wish as well, and what is loaded now is thrown away for it.
        selection = nil
        return
      }
      let count =
        peers.count < Self.mostPeers
        ? peers.count
        : try await history.peerCount(of: selection, since: start, search: search)
      guard wish == self.wish else { return }
      if peerCount != count { peerCount = count }
      programs.sort { first, second in
        first.total.amount.total != second.total.amount.total
          ? first.total.amount.total > second.total.amount.total : first.id < second.id
      }
      let names = Dictionary(programs.map { ($0.id, $0.program.name) }) { first, _ in first }
      latestPrograms = programs
      arrange()
      let rows = peers.map { peer in
        PeerRow(
          peer: peer, program: names[peer.program] ?? "",
          open: open[.init(program: peer.program, peer: peer.peer)] ?? 0,
          words: peer.host ?? Words.address(peer.peer))
      }
      // Only what changed is told, or every view would be drawn again each second.
      if self.peers != rows { self.peers = rows }
      hasLoaded = true
    } catch {
      problem = "History cannot be read"
    }
  }

  @ObservationIgnored private var latestRecent: [ProgramTotal] = []
  @ObservationIgnored private var latestPrograms: [ProgramTotal] = []

  private func arrange() {
    let recent = recentOrder.arrange(latestRecent, isHeld: isPointed)
    if self.recent != recent { self.recent = recent }
    let programs = programOrder.arrange(latestPrograms, isHeld: isPointed)
    if self.programs != programs { self.programs = programs }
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

  /// Chooses a program and everything that would hide it is taken back.
  package func show(program: Program.ID?) {
    span = .today
    search = ""
    selection = program
  }

  package var title: String { chosen?.program.name ?? "All Programs" }
  package var chosen: ProgramTotal? { programs.first { $0.id == selection } }
}
