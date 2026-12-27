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
    #expect(open.contains("203.0.113.25"))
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
    #expect(monitor.rates[program.id] == Rate(received: 2000, sent: 50))
    await monitor.tick(at: Made.noon + 20)
    #expect(monitor.rate == Rate())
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
    await monitor.tick(at: Made.noon + 1)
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
    monitor.viewers = 1
    await monitor.tick(at: Made.noon)
    #expect(monitor.peers.map(\.words) == ["203.0.113.2"])
    await monitor.removeAll()
    #expect(monitor.programs.isEmpty)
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

  @Test func preferences_stay() throws {
    let name = "whogoes-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let login = FakeLogin()
    let preferences = Preferences(defaults: defaults, login: login)
    #expect(preferences.keeping == .quarter)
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
    #expect(words.amount(part, \.received) == "\u{2265} 2 kB")
    #expect(words.time(Made.noon - 60) == "11:59\u{202f}AM")
    #expect(words.time(Made.noon - 86400) == "Jan 14, 12:00\u{202f}PM")
    #expect(words.time(Made.noon - 40 * 86400) == "Dec 6, 2026, 12:00\u{202f}PM")
    let quic = Peer(address: nil, port: 443, transport: .udp)
    #expect(Words.port(quic) == "443 QUIC")
    #expect(Words.port(Peer(address: nil, port: 9999, transport: .udp)) == "9999 UDP")
    #expect(Words.sight(.ownPrograms) == "System programs unknown")
    #expect(Words.sight(.everything) == nil)
    for signer in [Signer.apple, .team("A"), .nobody, .unknown] {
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
