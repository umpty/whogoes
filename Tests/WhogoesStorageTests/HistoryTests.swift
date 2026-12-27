import Foundation
import Testing
import WhogoesCore
import WhogoesStorage

struct HistoryTests {
  private let folder = FileManager.default.temporaryDirectory.appending(
    path: "whogoes-\(UUID().uuidString)")
  private var file: URL { folder.appending(path: "history.sqlite") }
  private let noon = Date(timeIntervalSince1970: 1_800_000_000)

  private func program(_ name: String) -> Program {
    Program(name: name, path: "/Applications/\(name).app", signer: .nobody, identifier: nil)
  }

  private func entry(
    _ name: String, _ address: String?, _ received: UInt64, _ sent: UInt64 = 0, port: UInt16 = 443,
    at date: Date? = nil, isPartial: Bool = false
  ) -> Entry {
    Entry(
      program: program(name),
      peer: Peer(address: address.flatMap { Address($0) }, port: port, transport: .tcp),
      connections: 1, amount: Amount(received: received, sent: sent), isPartial: isPartial,
      first: date ?? noon, last: date ?? noon)
  }

  @Test func adds_up_per_program_and_peer() async throws {
    let history = try History(file: file)
    let news = try await history.record([
      entry("Letters", "203.0.113.5", 100, 1), entry("Letters", "203.0.113.6", 10),
      entry("Maps", "2001:db8::1", 5000),
    ])
    #expect(news.programs.map(\.name) == ["Letters", "Maps"])
    #expect(news.peers.count == 3)
    let again = try await history.record([entry("Letters", "203.0.113.5", 7, 1, at: noon + 60)])
    #expect(again == News())
    let programs = try await history.programs()
    #expect(programs.map(\.program.name) == ["Maps", "Letters"])
    #expect(programs[1].total.amount == Amount(received: 117, sent: 2))
    #expect(programs[1].peers == 2)
    let peers = try await history.peers(of: programs[1].id)
    #expect(peers.first?.connections == 2)
    #expect(peers.first?.first == noon)
    #expect(peers.first?.last == noon + 60)
  }

  @Test func leaves_out_what_is_older_than_asked() async throws {
    let history = try History(file: file)
    try await history.record([
      entry("Letters", "203.0.113.5", 100, at: noon - 86400), entry("Letters", "203.0.113.5", 3),
    ])
    #expect(try await history.programs(since: noon - 3600).map(\.total.amount.received) == [3])
    #expect(try await history.programs().map(\.total.amount.received) == [103])
    #expect(try await history.programs(since: noon + 3600).isEmpty)
  }

  @Test func finds_programs_addresses_and_ports() async throws {
    let history = try History(file: file)
    try await history.record([
      entry("Letters", "203.0.113.5", 1), entry("Maps", "198.51.100.1", 1, port: 8080),
      entry("100%_Sure", "198.51.100.2", 1),
    ])
    func found(_ text: String) async throws -> [String] {
      try await history.programs(search: text).map(\.program.name).sorted()
    }
    #expect(try await found("LETT") == ["Letters"])
    #expect(try await found("198.51") == ["100%_Sure", "Maps"])
    #expect(try await found("maps 8080") == ["Maps"])
    #expect(try await found("letters 8080").isEmpty)
    #expect(try await found("%") == ["100%_Sure"])
    #expect(try await found("' OR 1 --").isEmpty)
  }

  @Test func an_unknown_amount_is_not_zero() async throws {
    let history = try History(file: file)
    try await history.record([entry("Letters", nil, 0, isPartial: true)])
    let programs = try await history.programs()
    #expect(programs.map(\.total.isUnknown) == [true])
    #expect(try await history.peers().map(\.peer.address) == [nil])
  }

  @Test func removes_what_is_too_old_and_everything() async throws {
    let history = try History(file: file)
    try await history.record([
      entry("Letters", "203.0.113.5", 1, at: noon - 90 * 86400), entry("Maps", "203.0.113.77", 1),
    ])
    try await history.remove(before: noon - 86400)
    #expect(try await history.programs().map(\.program.name) == ["Maps"])
    try await history.removeAll()
    #expect(try await history.programs().isEmpty)
    for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
      let bytes = try Data(contentsOf: folder.appending(path: name))
      #expect(bytes.firstRange(of: Data("203.0.113".utf8)) == nil, "\(name)")
    }
  }

  @Test func is_for_its_owner_only_and_not_in_a_backup() async throws {
    let history = try History(file: file)
    try await history.record([entry("Letters", "203.0.113.5", 1)])
    func rights(_ path: String) throws -> Int? {
      try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
    }
    #expect(try rights(folder.path) == 0o700)
    for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
      #expect(try rights(folder.appending(path: name).path) == 0o600, "\(name)")
    }
    #expect(
      try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
  }

  @Test func another_reader_sees_what_was_written() async throws {
    let history = try History(file: file)
    try await history.record([entry("Letters", "203.0.113.5", 1)])
    let reader = try History(file: file, isReadOnly: true)
    #expect(try await reader.programs().count == 1)
    await #expect(throws: StorageError.self) { try await reader.removeAll() }
  }

  @Test func refuses_a_file_that_is_no_history() throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(repeating: 65, count: 5000).write(to: file)
    let error = #expect(throws: StorageError.self) { try History(file: file) }
    #expect(error?.isDamaged == true)
    try DamagedHistory.putAside(file, at: noon)
    _ = try History(file: file)
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(names.contains { $0.contains("damaged-2027") })
  }

  @Test func a_history_of_a_newer_version_is_left_alone() throws {
    _ = try History(file: file)
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/sqlite3")
    process.arguments = [file.path, "PRAGMA user_version = 99"]
    try process.run()
    process.waitUntilExit()
    let before = try Data(contentsOf: file)
    let error = #expect(throws: StorageError.self) { try History(file: file) }
    #expect(error?.isDamaged == false)
    #expect(try Data(contentsOf: file) == before)
  }

  @Test func an_amount_that_is_too_large_stays_large() async throws {
    let history = try History(file: file)
    for _ in 0..<4 { try await history.record([entry("Letters", "203.0.113.5", .max, .max)]) }
    let total = try #require(try await history.programs().first).total.amount
    #expect(total.received > 1 << 61)
  }
}
