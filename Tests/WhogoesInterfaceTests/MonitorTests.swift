import Foundation
import Testing
import WhogoesCore
import WhogoesInterface
import WhogoesStorage

@MainActor
struct MonitorTests {
  private func watched(_ entries: [Entry]) -> Watched {
    Watched(entries: entries, sight: .everything)
  }

  @Test func lists_programs_and_marks_what_is_open() async throws {
    let monitor = try await Made.monitor()
    #expect(monitor.programs.first?.program.name == "Tidemark Browser")
    #expect(monitor.peers.count == Made.day.count)
    let open = monitor.peers.filter { $0.open > 0 }.map(\.words)
    #expect(open.contains("mail.voorbeeld.example"))
    #expect(!open.contains("203.0.113.26"))
    #expect(monitor.rate.received > 0)
  }

  @Test func a_program_shows_only_its_own_peers() async throws {
    let monitor = try await Made.monitor()
    monitor.selection = Made.program("Letterbox").id
    await monitor.load(at: Made.noon)
    #expect(monitor.peers.count == 3)
    #expect(monitor.chosen?.program.name == "Letterbox")
  }

  @Test func a_choice_that_a_search_hides_is_given_up() async throws {
    let monitor = try await Made.monitor()
    monitor.selection = Made.program("Letterbox").id
    monitor.search = "songbird"
    await monitor.load(at: Made.noon)
    // Giving up the choice is a new wish, which is loaded next.
    await monitor.load(at: Made.noon)
    #expect(monitor.selection == nil)
    #expect(monitor.peers.map(\.program) == ["Songbird Station"])
  }

  @Test func a_span_begins_at_midnight() throws {
    let midnight = try #require(Span.today.start(at: Made.noon, in: Made.calendar))
    #expect(midnight == Made.calendar.startOfDay(for: Made.noon))
    #expect(Span.week.start(at: Made.noon, in: Made.calendar) == midnight - 6 * 86400)
    #expect(Span.month.start(at: Made.noon, in: Made.calendar) == midnight - 29 * 86400)
    #expect(Span.all.start(at: Made.noon, in: Made.calendar) == nil)
  }

  @Test func the_speed_is_what_was_added_per_second() async throws {
    let program = Made.program("Letterbox")
    let monitor = Monitor(
      watching: Script([
        watched([]), watched([Made.entry(program, "203.0.113.1", 20_000, 500)]), watched([]),
      ]), history: try History(file: Made.file()), calendar: Made.calendar)
    await monitor.tick(at: Made.noon)
    await monitor.tick(at: Made.noon + 10)
    #expect(monitor.rate == Rate(received: 2000, sent: 0))
    await monitor.tick(at: Made.noon + 20)
    #expect(monitor.rate.received < 100)
  }

  @Test func what_could_not_be_written_is_written_later() async throws {
    let file = Made.file()
    let monitor = Monitor(
      watching: Script([
        watched([Made.entry(Made.program("Letterbox"), "203.0.113.1", 5, 5)]), watched([]),
        watched([]),
      ]), history: try History(file: file), calendar: Made.calendar)
    let folder = file.deletingLastPathComponent().path
    let sql = try Lock(file)
    await monitor.tick(at: Made.noon)
    #expect(monitor.problem == "History not saved")
    sql.release()
    await monitor.tick(at: Made.noon + 10)
    #expect(monitor.problem == nil)
    #expect(try await History(file: file, isReadOnly: true).programs().count == 1)
    try FileManager.default.removeItem(atPath: folder)
  }

  @Test func too_old_entries_are_removed_as_the_user_wants() async throws {
    let program = Made.program("Letterbox")
    let monitor = Monitor(
      watching: Script([
        watched([
          Made.entry(program, "203.0.113.1", 5, 5, before: 40 * 86400),
          Made.entry(program, "203.0.113.2", 5, 5),
        ])
      ]), history: try History(file: Made.file()), calendar: Made.calendar)
    monitor.keeps = { .month }
    monitor.span = .all
    monitor.show(.window)
    await monitor.tick(at: Made.noon)
    #expect(monitor.peers.map(\.words) == ["203.0.113.2"])
    await monitor.removeAll()
    #expect(monitor.programs.isEmpty)
  }

  @Test func two_ticks_at_once_write_everything_once() async throws {
    let entry = Made.entry(Made.program("Letterbox"), "203.0.113.1", 100, 0)
    let history = try History(file: Made.file())
    let monitor = Monitor(
      watching: Script([watched([entry]), watched([])]), history: history, calendar: Made.calendar)
    monitor.show(.window)
    async let first: Void = monitor.tick(at: Made.noon)
    async let second: Void = monitor.tick(at: Made.noon + 1)
    _ = await (first, second)
    #expect(try await history.programs().map(\.total.amount.received) == [100])
  }

  @Test(.timeLimit(.minutes(1))) func a_resolver_that_does_not_answer_holds_nothing_up()
    async throws
  {
    let program = Made.program("Letterbox")
    let monitor = Monitor(
      watching: Script([
        watched([Made.entry(program, "203.0.113.1", 5, 0)]),
        watched([Made.entry(program, "203.0.113.1", 7, 0)]),
      ]), history: try History(file: Made.file()), calendar: Made.calendar)
    monitor.lookUp = { _ in
      try? await Task.sleep(for: .seconds(3600))
      return nil
    }
    monitor.show(.window)
    await monitor.tick(at: Made.noon)
    await monitor.tick(at: Made.noon + 1)
    await monitor.load(at: Made.noon + 1)
    #expect(monitor.peers.map(\.received) == [12])
    monitor.naming?.cancel()
  }

  @Test func the_answer_to_an_older_wish_is_not_shown() async throws {
    let monitor = try await Made.monitor()
    monitor.hide(.panel)
    monitor.search = "letterbox"
    await monitor.load(at: Made.noon)
    for _ in 0..<20 {
      monitor.search = ""
      async let old: Void = monitor.load(at: Made.noon)
      await Task.yield()
      monitor.search = "letterbox"
      await old
      #expect(monitor.programs.map(\.program.name) == ["Letterbox"])
    }
  }

  @Test func a_slow_history_never_stops_the_window() {
    #expect(Monitor.pause(after: .milliseconds(1), least: .seconds(1.5)) == .seconds(1.5))
    #expect(Monitor.pause(after: .milliseconds(100), least: .seconds(1.5)) == .seconds(4))
    #expect(Monitor.pause(after: .seconds(2), least: .seconds(1.5)) == .seconds(10))
  }

  /// An alarm that was called off once woke the loop, which called off the next one, and so on without a rest.
  @Test func rests_between_two_looks() async throws {
    let script = Script([])
    let monitor = Monitor(
      watching: script, history: try History(file: Made.file()), shown: .milliseconds(100),
      hidden: .milliseconds(100))
    monitor.show(.window)
    let task = Task { await monitor.run() }
    while await script.takes < 1 { try await Task.sleep(for: .milliseconds(5)) }
    // Opening the panel wakes the loop from outside, and calls off the alarm that it waits for.
    monitor.show(.panel)
    let began = ContinuousClock.now
    while await script.takes < 7 { try await Task.sleep(for: .milliseconds(5)) }
    #expect(began.duration(to: .now) >= .milliseconds(390))
    task.cancel()
    await task.value
  }

  @Test func rows_wait_for_the_pointer() async throws {
    let monitor = try await Made.monitor()
    let before = monitor.programs.map(\.id)
    monitor.isPointed = true
    monitor.search = "e"
    await monitor.load(at: Made.noon)
    let left = Set(monitor.programs.map(\.id))
    #expect(monitor.programs.map(\.id) == before.filter { left.contains($0) })
  }

  @Test func watches_until_it_is_cancelled() async throws {
    let script = Script([])
    let monitor = Monitor(watching: script, history: try History(file: Made.file()))
    let task = Task { await monitor.run() }
    while await script.starts == 0 { await Task.yield() }
    task.cancel()
    await task.value
    #expect(await script.stops == 1)
  }

  @Test func names_are_only_asked_for_when_the_user_wants_them() async throws {
    let monitor = Monitor(
      watching: Script([
        watched([Made.entry(Made.program("Letterbox"), "203.0.113.1", 5, 5)]), watched([]),
        watched([]),
      ]), history: try History(file: Made.file()), calendar: Made.calendar)
    monitor.show(.window)
    await monitor.tick(at: Made.noon)
    #expect(monitor.peers.map(\.words) == ["203.0.113.1"])
    monitor.lookUp = { _ in "mail.example.com" }
    await monitor.tick(at: Made.noon + 1)
    await monitor.naming?.value
    await monitor.load(at: Made.noon + 1)
    #expect(monitor.peers.map(\.words) == ["mail.example.com"])
    #expect(Words.whole(monitor.peers[0].peer).contains("203.0.113.1"))
    monitor.lookUp = nil
    await monitor.forgetNames()
    await monitor.load(at: Made.noon + 2)
    #expect(monitor.peers.map(\.words) == ["203.0.113.1"])
  }

  @Test func preferences_stay() throws {
    let name = "whogoes-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let login = FakeLogin()
    let preferences = Preferences(defaults: defaults, login: login)
    #expect(preferences.keeping == .quarter)
    #expect(!preferences.looksUpNames)
    preferences.keeping = .year
    preferences.showsRates = true
    preferences.setOpensAtLogin(true)
    #expect(preferences.opensAtLogin)
    login.refuses = true
    preferences.setOpensAtLogin(false)
    #expect(preferences.opensAtLogin)
    #expect(preferences.loginProblem != nil)
    let again = Preferences(defaults: defaults, login: login)
    #expect(again.keeping == .year)
    #expect(again.showsRates)
  }

  @Test func says_unknown_and_never_zero() {
    let words = Made.words
    let nothing = Total(amount: .zero, isPartial: true)
    #expect(words.amount(nothing, \.received) == "Unknown")
    #expect(words.amount(Total(amount: .zero, isPartial: false), \.sent) == "0 bytes")
    let part = Total(amount: Amount(received: 2000, sent: 0), isPartial: true)
    #expect(words.amount(part, \.received) == "\u{2265} 2 KB")
    #expect(words.time(Made.noon - 60) == "11:59\u{202f}AM")
    #expect(words.time(Made.noon - 86400) == "Jan 14, 12:00\u{202f}PM")
    #expect(words.time(Made.noon - 40 * 86400) == "Dec 6, 2026, 12:00\u{202f}PM")
    let quic = Peer(address: nil, port: 443, transport: .udp)
    #expect(Words.port(quic) == "443 QUIC")
    #expect(Words.port(Peer(address: nil, port: 9999, transport: .udp)) == "9999 UDP")
    #expect(Words.sight(.ownPrograms) == "System programs unknown")
    #expect(Words.sight(.everything) == nil)
    let speeds: [(Double, String)] = [
      (0, "0 KB/s"), (52, "0 KB/s"), (999, "1 KB/s"), (12_400, "12 KB/s"), (999_400, "999 KB/s"),
      (999_600, "1.0 MB/s"), (88_800_000, "88.8 MB/s"), (112_300_000, "112 MB/s"),
      (1_140_000_000, "1.1 GB/s"),
    ]
    for (speed, text) in speeds { #expect(words.rate(speed) == text) }
    for signer in [
      Signer.apple, .store(team: "A"), .developer(team: "A", name: "Example: Works"),
      .developer(team: "A", name: nil), .homebrew, .nobody, .broken, .unknown,
    ] {
      #expect(!Words.signer(signer).isEmpty)
      #expect(Signer(signer.text) == signer)
    }
  }
}

/// Keeps others from writing to a history, as another program could.
private final class Lock {
  private let process = Process()
  private let input = Pipe()

  init(_ file: URL) throws {
    process.executableURL = URL(filePath: "/usr/bin/sqlite3")
    process.arguments = [file.path]
    process.standardInput = input
    let output = Pipe()
    process.standardOutput = output
    try process.run()
    try input.fileHandleForWriting.write(
      contentsOf: Data("BEGIN IMMEDIATE;\nSELECT 'locked';\n".utf8))
    _ = output.fileHandleForReading.availableData
  }

  func release() {
    try? input.fileHandleForWriting.close()
    process.waitUntilExit()
  }
}
