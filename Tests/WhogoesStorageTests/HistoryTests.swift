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

  @Test func a_limit_keeps_the_last_ones_and_the_count_says_how_many_there_are() async throws {
    let history = try History(file: file)
    try await history.record(
      (1...9).map { entry("Letters", "203.0.113.\($0)", 1, at: noon + Double($0)) })
    let peers = try await history.peers(limit: 2)
    #expect(peers.map(\.peer.address?.description) == ["203.0.113.9", "203.0.113.8"])
    #expect(try await history.peerCount() == 9)
    #expect(try await history.peerCount(search: "113.4") == 1)
  }

  private func owners() throws -> Owners {
    // One owner for the whole of IPv4.
    let text = Array("whogoes owners 1 2026-12-27\n".utf8)
    let names = Array("NL\tVoorbeeld Works".utf8)
    return try Owners(
      text + [UInt8(names.count)] + names + [1, 1, 0, 1, 1, 0] + [0, 0, 0, 0])
  }

  @Test func tells_the_owner_of_an_address_and_finds_it() async throws {
    let history = try History(file: file, owners: try owners())
    try await history.record([
      entry("Letters", "203.0.113.5", 1), entry("Letters", "192.168.1.5", 1),
    ])
    let peers = try await history.peers(search: "voorbeeld")
    #expect(peers.map(\.owner) == ["Voorbeeld Works"])
    #expect(peers.map(\.country) == ["NL"])
    #expect(peers.map(\.peer.address?.description) == ["203.0.113.5"])
  }

  @Test func a_name_that_was_looked_up_stays_until_it_is_not_wanted() async throws {
    let history = try History(file: file)
    try await history.record([
      entry("Letters", "203.0.113.5", 1), entry("Letters", "203.0.113.6", 1),
      entry("Letters", "192.168.1.5", 1),
    ])
    let open = try await history.addressesWithoutHost(since: noon - 60, limit: 9)
    #expect(Set(open.map(\.description)) == ["203.0.113.5", "203.0.113.6"])
    try await history.setHost("mail.example.com", of: open[0])
    try await history.setHost("", of: open[1])
    #expect(try await history.addressesWithoutHost(since: noon - 60, limit: 9).isEmpty)
    let named = try await history.peers(search: "mail.example")
    #expect(named.map(\.host) == ["mail.example.com"])
    #expect(try await history.peers().compactMap(\.host).count == 1)
    // Another program that talks to the same address gets the name without a question.
    try await history.record([entry("Maps", open[0].description, 1)])
    #expect(try await history.peers(search: "maps").map(\.host) == ["mail.example.com"])
    try await history.removeHosts()
    #expect(try await history.peers().compactMap(\.host).isEmpty)
  }

  /// A step that looks at every row once made each new connection slower than the one before.
  @Test func recording_does_not_get_slower_with_a_long_history() async throws {
    let history = try History(file: file)
    let clock = ContinuousClock()
    func record(_ block: UInt32) async throws -> Duration {
      let entries = (0..<2000).map { number in
        Entry(
          program: program("Letters"),
          peer: Peer(
            address: Address(v4: 0x0b00_0000 + block * 2000 + number), port: 443, transport: .tcp),
          connections: 1, amount: Amount(received: 1, sent: 1), first: noon, last: noon)
      }
      return try await clock.measure { try await history.record(entries) }
    }
    let first = try await [record(0), record(1), record(2)].min() ?? .zero
    for block in 3..<20 { _ = try await record(UInt32(block)) }
    let last = try await [record(20), record(21), record(22)].min() ?? .zero
    #expect(last < first * 4)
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

  private func signed(_ signer: Signer, _ identifier: String? = "example.letters") -> Entry {
    let program = Program(
      name: "Letters", path: "/Applications/Letters.app", signer: signer, identifier: identifier)
    return Entry(
      program: program, peer: Peer(address: Address("203.0.113.5"), port: 443, transport: .tcp),
      connections: 1, amount: Amount(received: 1, sent: 1), first: noon, last: noon)
  }

  @Test func a_program_that_gets_another_signer_is_told() async throws {
    let history = try History(file: file)
    let real = Signer.developer(team: "ABCDE12345", name: "Example Works")
    try await history.record([signed(real)])
    try await history.record([signed(.developer(team: "ABCDE12345", name: nil))])
    let one = try await history.programs()
    #expect(one.map(\.program.signer) == [real])
    #expect(one.map(\.former) == [nil])
    try await history.record([signed(.nobody, nil)])
    let both = try await history.programs()
    #expect(both.count == 2)
    #expect(both.first { $0.program.signer == .nobody }?.former == real)
  }

  @Test func a_program_that_cannot_be_read_never_gets_the_signer_of_another() async throws {
    let history = try History(file: file)
    let real = Signer.developer(team: "ABCDE12345", name: "Example Works")
    try await history.record([signed(real)])
    let news = try await history.record([signed(.unknown, nil)])
    #expect(news.programs.map(\.signer) == [.unknown])
    try await history.record([signed(real)])
    let programs = try await history.programs()
    #expect(programs.map(\.program.signer) == [real, .unknown])
    #expect(programs.map(\.total.amount.received) == [2, 1])
    // Who comes after both is still measured by the one that was proven.
    try await history.record([signed(.nobody, nil)])
    #expect(
      try await history.programs().first { $0.program.signer == .nobody }?.former == real)
  }

  @Test func a_history_with_damaged_pages_is_put_aside() async throws {
    try await write(entries: 400)
    try damage()
    let history = try History.open(file: file, at: noon)
    try await history.record([entry("Letters", "203.0.113.5", 5)])
    #expect(try await history.programs().map(\.total.amount.received) == [5])
    #expect(await history.wasDamaged)
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(names.contains { $0.contains("damaged-2027") })
  }

  @Test func a_history_that_is_damaged_later_is_put_aside_as_well() async throws {
    try await write(entries: 400)
    let history = try History.open(file: file, at: noon)
    #expect(await !history.wasDamaged)
    try damage()
    // Another writer, after which SQLite reads the pages again that it had in memory.
    try sqlite("PRAGMA user_version = 4")
    await #expect(throws: StorageError.self) { try await history.programs() }
    for number in 1...2 {
      try await history.record([entry("Letters", "198.51.100.\(number)", 5)])
    }
    #expect(await history.wasDamaged)
    #expect(try await history.programs().map(\.total.amount.received) == [10])
  }

  private func write(entries: Int) async throws {
    let history = try History(file: file)
    try await history.record(
      (0..<entries).map { entry("P\($0)", "203.0.113.\($0 % 250)", 1, port: UInt16($0 + 1)) })
  }

  private func sqlite(_ text: String) throws {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/sqlite3")
    process.arguments = [file.path, text]
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
  }

  /// Everything behind the second page is overwritten, as a disk that fails can do.
  private func damage() throws {
    let size = try #require(
      try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
    #expect(size > 40_000)
    let handle = try FileHandle(forWritingTo: file)
    try handle.seek(toOffset: 8192)
    try handle.write(contentsOf: Data(repeating: 0xa5, count: size - 8192))
    try handle.close()
  }

  @Test func the_first_contact_with_the_internet_is_news_also_after_the_home_network() async throws
  {
    let history = try History(file: file)
    let near = try await history.record([entry("Letters", "192.168.1.5", 1)])
    #expect(near.programs.map(\.name) == ["Letters"])
    #expect(near.outside.isEmpty)
    let far = try await history.record([entry("Letters", "203.0.113.5", 1)])
    #expect(far.programs.isEmpty)
    #expect(far.outside.map(\.program.name) == ["Letters"])
    #expect(far.outside.map(\.peer.address?.description) == ["203.0.113.5"])
    #expect(try await history.record([entry("Letters", "203.0.113.6", 1)]).outside.isEmpty)
  }

  @Test func lines_that_could_not_be_read_are_remembered() async throws {
    let history = try History(file: file)
    #expect(try await history.unread() == 0)
    try await history.note(unread: 3, at: noon)
    try await history.note(unread: 2, at: noon + 5)
    #expect(try await history.unread() == 3)
    #expect(try await history.unread(since: noon + 3600) == 0)
  }

  @Test(arguments: [1, 2]) func an_older_history_is_taken_over(_ version: Int) async throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/sqlite3")
    process.arguments = [
      file.path,
      """
      CREATE TABLE program (id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
        path TEXT, signer TEXT NOT NULL, first INTEGER NOT NULL) STRICT;
      CREATE TABLE peer (id INTEGER PRIMARY KEY,
        program INTEGER NOT NULL REFERENCES program ON DELETE CASCADE,
        address TEXT NOT NULL, port INTEGER NOT NULL, transport TEXT NOT NULL, reach TEXT NOT NULL,
        host TEXT, via TEXT, incoming INTEGER NOT NULL, first INTEGER NOT NULL,
        last INTEGER NOT NULL, UNIQUE (program, address, port, transport)) STRICT;
      CREATE TABLE usage (peer INTEGER NOT NULL REFERENCES peer ON DELETE CASCADE,
        time INTEGER NOT NULL, connections INTEGER NOT NULL, received INTEGER NOT NULL,
        sent INTEGER NOT NULL, partial INTEGER NOT NULL, PRIMARY KEY (peer, time)) STRICT, WITHOUT ROWID;
      CREATE INDEX usage_time ON usage (time);
      INSERT INTO program VALUES (1, 'path:/Applications/Letters.app', 'Letters',
        '/Applications/Letters.app', 'nobody', 1799990000);
      INSERT INTO program VALUES (2, 'team:FGHIJ67890:example.maps', 'Maps', '/Applications/Maps.app',
        'team:FGHIJ67890', 1799990000);
      INSERT INTO peer VALUES (1, 1, '203.0.113.5', 443, 'tcp', 'internet', NULL, NULL, 0,
        1799990000, 1799990000);
      INSERT INTO peer VALUES (2, 2, '203.0.113.6', 443, 'tcp', 'internet', NULL, NULL, 0,
        1799990000, 1799990000);
      INSERT INTO usage VALUES (1, 1799990000, 1, 70, 7, 0), (2, 1799990000, 1, 9, 9, 0);
      \(version == 2 ? "ALTER TABLE program ADD COLUMN former TEXT; UPDATE program SET signer = 'unknown' WHERE id = 1; UPDATE program SET signer = 'developer:FGHIJ67890' WHERE id = 2;" : "")
      PRAGMA user_version = \(version);
      """,
    ]
    try process.run()
    process.waitUntilExit()
    let history = try History(file: file, owners: try owners())
    #expect(Set(try await history.peers().map(\.owner)) == ["Voorbeeld Works"])
    let before = try await history.programs()
    #expect(before.map(\.program.signer) == [.unknown, .developer(team: "FGHIJ67890", name: nil)])
    try await history.record([signed(.store(team: "ABCDE12345"))])
    let after = try await history.programs()
    #expect(after.count == 3)
    let row = try #require(after.first { $0.program.signer == .store(team: "ABCDE12345") })
    #expect(row.total.amount == Amount(received: 1, sent: 1))
    #expect(row.former == nil)
    // Both were on the internet before, so that is no news.
    let known = Program(
      name: "Maps", path: "/Applications/Maps.app",
      signer: .developer(team: "FGHIJ67890", name: nil),
      identifier: "example.maps")
    let again = Entry(
      program: known, peer: Peer(address: Address("203.0.113.7"), port: 443, transport: .tcp),
      connections: 1, amount: .zero, first: noon, last: noon)
    #expect(try await history.record([again]).outside.isEmpty)
  }

  @Test func a_program_outside_an_application_is_still_the_same_one_after_the_update() async throws
  {
    try await write(entries: 1)
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/sqlite3")
    process.arguments = [
      file.path,
      """
      INSERT INTO program (key, name, path, signer, first)
        VALUES ('apple:com.apple.curl', 'curl', '/usr/bin/curl', 'apple', 1799990000);
      ALTER TABLE program DROP COLUMN internet; DROP TABLE unread; PRAGMA user_version = 3;
      """,
    ]
    try process.run()
    process.waitUntilExit()
    let history = try History(file: file)
    let curl = Program(
      name: "curl", path: "/usr/bin/curl", signer: .apple, identifier: "com.apple.curl")
    let news = try await history.record([
      Entry(
        program: curl, peer: Peer(address: Address("203.0.113.7"), port: 443, transport: .tcp),
        connections: 1, amount: .zero, first: noon, last: noon)
    ])
    #expect(news.programs.isEmpty)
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
