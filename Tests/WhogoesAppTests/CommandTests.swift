import AppKit
import Foundation
import Testing
import WhogoesCore
import WhogoesStorage

@testable import WhogoesApp

struct CommandTests {
  private let home = FileManager.default.temporaryDirectory.appending(
    path: "whogoes-\(UUID().uuidString)")

  private func run(_ arguments: String...) throws -> (status: Int32, output: String, error: String)
  {
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let (output, error) = (home.appending(path: "output"), home.appending(path: "error"))
    for file in [output, error] { try Data().write(to: file) }
    let process = Process()
    process.executableURL = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent()
      .appending(path: "whogoes")
    process.arguments = arguments
    process.environment = ProcessInfo.processInfo.environment.merging(
      ["CFFIXED_USER_HOME": home.path]) { _, new in new }
    process.standardOutput = try FileHandle(forWritingTo: output)
    process.standardError = try FileHandle(forWritingTo: error)
    try process.run()
    process.waitUntilExit()
    return (
      process.terminationStatus, try String(contentsOf: output, encoding: .utf8),
      try String(contentsOf: error, encoding: .utf8)
    )
  }

  @Test func what_cannot_be_seen_is_written_as_a_number() throws {
    let written = Output.escaped("{\"a\":\"x\\u{202e}y\u{202e}z\u{e0001}?\"}")
    #expect(written == "{\"a\":\"x\\u{202e}y\\u202ez\\udb40\\udc01?\"}")
  }

  @Test func lines_that_could_not_be_read_are_told_beside_the_list() async throws {
    try await fill()
    let history = try History(
      file: home.appending(path: "Library/Application Support/Whogoes/history.sqlite"))
    #expect(try run("programs").error.isEmpty)
    try await history.note(unread: 2, at: Date())
    for command in ["programs", "connections"] {
      let result = try run(command, "--json")
      #expect(result.error.contains("2 lines of nettop could not be read"))
      #expect(result.output.hasPrefix("{"))
    }
  }

  private func fill() async throws {
    let history = try History(
      file: home.appending(path: "Library/Application Support/Whogoes/history.sqlite"))
    let now = Date()
    func entry(_ name: String, _ address: String, _ received: UInt64, before: Double) -> Entry {
      Entry(
        program: Program(name: name, path: "/opt/\(name)", signer: .nobody, identifier: nil),
        peer: Peer(address: Address(address), port: 443, transport: .tcp), connections: 1,
        amount: Amount(received: received, sent: 1), first: now - before, last: now - before)
    }
    try await history.record([
      entry("letters\u{1b}[2J", "203.0.113.5", 100, before: 60),
      entry("maps", "2001:db8::1", 9000, before: 3 * 86400),
    ])
  }

  @Test func lists_programs_and_connections() async throws {
    try await fill()
    let programs = try run("programs")
    #expect(programs.status == 0)
    #expect(programs.output.split(separator: "\n").count == 3)
    #expect(programs.output.contains("letters?[2J"))
    #expect(!programs.output.contains("\u{1b}"))
    let recent = try run("connections", "--since", "1d")
    #expect(recent.output.contains("203.0.113.5"))
    #expect(!recent.output.contains("2001:db8::1"))
    #expect(try run("connections", "--search", "maps").output.contains("2001:db8::1"))
  }

  @Test func json_has_one_object_per_line() async throws {
    try await fill()
    for command in ["programs", "connections"] {
      let lines = try run(command, "--json").output.split(separator: "\n")
      #expect(lines.count == 2)
      for line in lines {
        let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
        #expect(object?["received"] is Int)
        #expect(object?["signer"] as? String == "nobody")
        #expect((object?["lastSeen"] as? String)?.hasSuffix("Z") == true)
      }
    }
  }

  @Test func without_a_history_it_says_what_to_do() throws {
    let result = try run("programs")
    #expect(result.status == 1)
    #expect(result.error.contains("Start whogoes first"))
    #expect(!FileManager.default.fileExists(atPath: home.appending(path: "Library").path))
  }

  @Test func wrong_usage_is_2_and_help_and_version_are_0() throws {
    #expect(try run("programs", "--since", "soon").status == 2)
    #expect(try run("nothing").status == 2)
    #expect(try run("--help").status == 0)
    #expect(try run("connections", "--help").output.contains("--since"))
    #expect(try run("--version").output == "0.1.0\n")
  }

  @Test func the_program_alone_is_no_application() throws {
    let result = try run()
    #expect(result.status == 2)
    #expect(result.error.contains("Open whogoes.app"))
    #expect(!FileManager.default.fileExists(atPath: home.appending(path: "Library").path))
  }

  @Test func ages_are_read() {
    #expect(Age(argument: "30m")?.seconds == 1800)
    #expect(Age(argument: "7d")?.seconds == 604_800)
    for text in ["", "d", "0d", "-1d", "7", "7w", "99999d"] { #expect(Age(argument: text) == nil) }
  }
}

@MainActor
struct ShellTests {
  @Test func menus_have_their_keys_once() {
    let menu = MainMenu.make(target: ApplicationDelegate())
    let keys = menu.items.flatMap { $0.submenu?.items ?? [] }.map(\.keyEquivalent)
      .filter { !$0.isEmpty }
    #expect(keys.count == Set(keys).count)
    #expect(Set(keys).isSuperset(of: ["f", "w", "q", ",", "c"]))
  }

  @Test func the_icon_takes_the_colour_of_the_menu_bar() throws {
    let icon = StatusIcon.make()
    #expect(icon.isTemplate)
    #expect(icon.tiffRepresentation != nil)
  }
}

private final class Marker {}
