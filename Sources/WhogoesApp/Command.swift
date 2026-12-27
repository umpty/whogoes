import ArgumentParser
import Foundation
import SystemPackage
import WhogoesCore
import WhogoesInterface
import WhogoesStorage
import WhogoesSystem

struct Command: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "whogoes",
    abstract: "Shows which programs on your Mac connect to where",
    discussion: """
      The application is started without a command.

      Example: whogoes connections --since 7d --search 443

      Exit codes: 0 success, 1 failure, 2 wrong usage.
      """,
    version: "0.1.0",
    subcommands: [Programs.self, Connections.self, Watch.self]
  )

  static func refuse(_ reason: String) -> Never {
    _ = try? FileDescriptor.standardError.writeAll("whogoes: \(reason)\n\(helpMessage())\n".utf8)
    exit(withError: ExitCode(2))
  }

  static func start() async {
    do {
      var command = try parseAsRoot()
      if var command = command as? any AsyncParsableCommand {
        try await command.run()
      } else {
        try command.run()
      }
    } catch Errno.brokenPipe {
      return
    } catch  where exitCode(for: error) == .validationFailure {
      _ = try? FileDescriptor.standardError.writeAll("\(fullMessage(for: error))\n".utf8)
      exit(withError: ExitCode(2))
    } catch {
      exit(withError: error)
    }
  }
}

struct Failure: Error, CustomStringConvertible { let description: String }

/// How far back, such as `30m`, `12h` or `7d`.
struct Age: ExpressibleByArgument {
  let seconds: Double

  init?(argument: String) {
    let units: [Character: Double] = ["m": 60, "h": 3600, "d": 86400]
    guard let unit = argument.last.flatMap({ units[$0] }), let count = UInt16(argument.dropLast()),
      count > 0
    else { return nil }
    seconds = Double(count) * unit
  }
}

struct Selecting: ParsableArguments {
  @Option(help: "How far back: 30m, 12h or 7d. Without it, everything.")
  var since: Age?

  @Option(help: "Words that have to be in the program, its path, the address or the port.")
  var search = ""

  @Flag(help: "Write one JSON object per line.")
  var json = false

  var start: Date? { since.map { Date(timeIntervalSinceNow: -$0.seconds) } }

  func history() throws -> History {
    guard FileManager.default.fileExists(atPath: History.file.path) else {
      throw Failure(description: "There is no history yet. Start whogoes first")
    }
    return try History(file: History.file, isReadOnly: true)
  }
}

struct Programs: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Lists programs, the busiest first")

  @OptionGroup var selecting: Selecting

  func run() async throws {
    let rows = try await selecting.history().programs(
      since: selecting.start, search: selecting.search)
    if selecting.json {
      try Output.json(rows.map(ProgramRecord.init))
      return
    }
    try Output.table(
      ["PROGRAM", "RECEIVED", "SENT", "PEERS", "LAST SEEN", "SIGNED BY"],
      rows.map { row in
        [
          row.program.name, Output.words.amount(row.total, \.received),
          Output.words.amount(row.total, \.sent), "\(row.peers)", Output.words.time(row.last),
          Words.signer(row.program.signer),
        ]
      }, right: [1, 2, 3])
  }
}

struct Connections: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Lists whom programs talked to, the last one first")

  @OptionGroup var selecting: Selecting

  func run() async throws {
    let history = try selecting.history()
    let programs = Dictionary(
      try await history.programs(search: selecting.search).map { ($0.id, $0.program) }
    ) { first, _ in first }
    let rows = try await history.peers(since: selecting.start, search: selecting.search)
    if selecting.json {
      try Output.json(rows.map { PeerRecord($0, program: programs[$0.program]) })
      return
    }
    try Output.table(
      ["PROGRAM", "ADDRESS", "OWNER", "PORT", "RECEIVED", "SENT", "FIRST SEEN", "LAST SEEN"],
      rows.map { row in
        [
          programs[row.program]?.name ?? row.program, Words.address(row.peer),
          row.owner ?? "", Words.port(row.peer),
          Output.words.amount(row.total, \.received), Output.words.amount(row.total, \.sent),
          Output.words.time(row.first), Output.words.time(row.last),
        ]
      }, right: [4, 5])
  }
}

struct Watch: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Shows connections as they are made, until it is stopped")

  @Flag(help: "Write one JSON object per line.")
  var json = false

  func run() async throws {
    let watcher = Watcher()
    await watcher.start()
    var told = Sight.starting
    while true {
      try await Task.sleep(for: .seconds(1))
      let watched = await watcher.take(at: Date())
      if watched.sight != told, let warning = Self.warning(watched.sight) {
        try FileDescriptor.standardError.writeAll("whogoes: \(warning)\n".utf8)
      }
      told = watched.sight
      for entry in watched.entries.sorted(by: { $0.first < $1.first }) where entry.connections > 0 {
        if json {
          try Output.json([ContactRecord(entry)])
        } else {
          let via = entry.via.map { " via \($0)" } ?? ""
          let direction = entry.isIncoming ? "from" : "to"
          let times = entry.connections > 1 ? "  \(entry.connections) times" : ""
          try Output.write(
            "\(Output.words.time(entry.first))  \(entry.program.name)\(via)  \(direction) \(Words.address(entry.peer)) \(Words.port(entry.peer))\(times)"
          )
        }
      }
    }
  }

  private static func warning(_ sight: Sight) -> String? {
    switch sight {
    case .starting, .everything: nil
    case .ownPrograms: "programs of the system cannot be seen"
    case .nothing: "connections cannot be seen"
    }
  }
}
