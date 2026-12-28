package import Foundation
package import WhogoesCore

/// What was measured. A part that macOS did not tell makes it a lower limit.
package struct Total: Sendable, Hashable {
  package let amount: Amount
  package let isPartial: Bool

  package init(amount: Amount, isPartial: Bool) {
    self.amount = amount
    self.isPartial = isPartial
  }

  /// Nothing is known when nothing was read.
  package var isUnknown: Bool { isPartial && amount.total == 0 }
}

package struct ProgramTotal: Sendable, Hashable, Identifiable {
  package let program: Program
  package let total: Total
  package let peers: Int
  package let first: Date
  package let last: Date
  /// Who signed the program that was in the same place under the same name before, when it was somebody else.
  package let former: Signer?
  package var id: String { program.id }

  package init(
    program: Program, total: Total, peers: Int, first: Date, last: Date, former: Signer? = nil
  ) {
    self.former = former
    self.program = program
    self.total = total
    self.peers = peers
    self.first = first
    self.last = last
  }
}

package struct PeerTotal: Sendable, Hashable, Identifiable {
  package let id: Int64
  package let program: String
  package let peer: Peer
  /// The name that was looked up from the address. It says what the owner of the address wrote down, and not what a
  /// program asked for.
  package let host: String?
  package let owner: String?
  package let country: String?
  package let via: String?
  package let isIncoming: Bool
  package let connections: Int
  package let total: Total
  package let first: Date
  package let last: Date

  package init(
    id: Int64, program: String, peer: Peer, host: String?, owner: String? = nil,
    country: String? = nil, via: String?, isIncoming: Bool,
    connections: Int, total: Total, first: Date, last: Date
  ) {
    self.id = id
    self.program = program
    self.peer = peer
    self.host = host
    self.owner = owner
    self.country = country
    self.via = via
    self.isIncoming = isIncoming
    self.connections = connections
    self.total = total
    self.first = first
    self.last = last
  }
}

/// What was new to the history.
package struct News: Sendable, Equatable {
  package var programs: [Program] = []
  /// Programs that took the place of one with a proven signer, by their identifier, with who that was.
  package var changes: [Program.ID: Signer] = [:]
  package var peers: [Entry] = []
  /// The first contact of each program with the internet, however long the program is known.
  package var outside: [Entry] = []

  package init() {}
}

/// Which program talked to whom, on the disk of the user and nowhere else.
package actor History {
  private static let version: Int64 = 4
  /// Amounts are kept per quarter of an hour, so that a day begins right in every time zone.
  private static let step: Int64 = 900

  private var database: Database
  private let owners: Owners?
  private let place: URL
  private let isReadOnly: Bool
  /// Whether a history was put aside because it could not be read.
  package private(set) var wasDamaged: Bool

  package static var file: URL {
    .applicationSupportDirectory.appending(path: "Whogoes/history.sqlite")
  }

  package init(file: URL, isReadOnly: Bool = false, owners: Owners? = nil) throws {
    try self.init(file, isReadOnly, owners, wasDamaged: false)
  }

  private init(_ file: URL, _ isReadOnly: Bool, _ owners: Owners?, wasDamaged: Bool) throws {
    (place, self.isReadOnly, self.owners) = (file, isReadOnly, owners)
    self.wasDamaged = wasDamaged
    database = try Self.database(at: file, isReadOnly: isReadOnly, owners: owners)
  }

  /// A history that is damaged is put aside, never deleted, and a new one begins.
  package static func open(file: URL, owners: Owners? = nil, at date: Date = Date()) throws
    -> History
  {
    do {
      return try History(file: file, owners: owners)
    } catch let error as StorageError where error.isDamaged {
      try DamagedHistory.putAside(file, at: date)
      return try History(file, false, owners, wasDamaged: true)
    }
  }

  /// Damage can show itself long after the start. What was asked fails, and the next question gets a new history.
  private func work<Result>(_ ask: (Database) throws -> Result) throws -> Result {
    do { return try ask(database) } catch let error as StorageError
      where error.isDamaged && !isReadOnly
    {
      database.close()
      try DamagedHistory.putAside(place, at: Date())
      database = try Self.database(at: place, isReadOnly: false, owners: owners)
      wasDamaged = true
      throw error
    }
  }

  private static func database(at file: URL, isReadOnly: Bool, owners: Owners?) throws -> Database {
    if !isReadOnly { try protect(file) }
    let database = try Database(path: file.path, isReadOnly: isReadOnly)
    let found = try database.run("PRAGMA user_version").first?.first?.integer ?? 0
    guard found <= version else {
      throw StorageError(description: "The history is from a newer whogoes", isDamaged: false)
    }
    guard !isReadOnly else {
      guard found == version else {
        throw StorageError(
          description: "Start whogoes once to update the history", isDamaged: false)
      }
      return database
    }
    try database.run("PRAGMA journal_mode = WAL")
    let state = try database.run("PRAGMA quick_check(1)").first?.first?.text
    guard state == "ok" else {
      throw StorageError(description: "History: \(state ?? "damaged")", isDamaged: true)
    }
    try database.run("PRAGMA secure_delete = ON")
    try database.run("PRAGMA foreign_keys = ON")
    if found == 0 { try create(in: database) }
    if found == 1 { try improve(database) }
    if found == 1 || found == 2 { try addOwners(to: database, from: owners) }
    if (1...3).contains(found) { try addPlaces(to: database) }
    return database
  }

  /// For the user only, and not in a backup.
  private static func protect(_ file: URL) throws {
    let folder = file.deletingLastPathComponent()
    let owner = [FileAttributeKey.posixPermissions: 0o700]
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: owner)
    try FileManager.default.setAttributes(owner, ofItemAtPath: folder.path)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    var excluded = folder
    try excluded.setResourceValues(values)
    // SQLite gives the files beside it the rights that this one has when it opens it.
    let rights = [FileAttributeKey.posixPermissions: 0o600]
    if FileManager.default.fileExists(atPath: file.path) {
      try FileManager.default.setAttributes(rights, ofItemAtPath: file.path)
    } else if !FileManager.default.createFile(atPath: file.path, contents: nil, attributes: rights)
    {
      throw StorageError(description: "Cannot write to \(file.path)", isDamaged: false)
    }
  }

  private static func create(in database: Database) throws {
    try database.transaction {
      try database.run(
        """
        CREATE TABLE program (id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
          path TEXT, signer TEXT NOT NULL, first INTEGER NOT NULL, former TEXT, internet INTEGER) STRICT
        """)
      try database.run(
        """
        CREATE TABLE peer (id INTEGER PRIMARY KEY,
          program INTEGER NOT NULL REFERENCES program ON DELETE CASCADE,
          address TEXT NOT NULL, port INTEGER NOT NULL, transport TEXT NOT NULL, reach TEXT NOT NULL,
          host TEXT, owner TEXT, country TEXT, via TEXT, incoming INTEGER NOT NULL, first INTEGER NOT NULL,
          last INTEGER NOT NULL, UNIQUE (program, address, port, transport)) STRICT
        """)
      try database.run(
        """
        CREATE TABLE usage (peer INTEGER NOT NULL REFERENCES peer ON DELETE CASCADE,
          time INTEGER NOT NULL, connections INTEGER NOT NULL, received INTEGER NOT NULL,
          sent INTEGER NOT NULL, partial INTEGER NOT NULL, PRIMARY KEY (peer, time)) STRICT, WITHOUT ROWID
        """)
      try database.run("CREATE INDEX usage_time ON usage (time)")
      try database.run("CREATE INDEX peer_address ON peer (address)")
      try database.run(unread)
      try database.run("PRAGMA user_version = \(version)")
    }
  }

  /// How many lines of a look could not be read, at most, in each quarter of an hour.
  private static let unread =
    "CREATE TABLE unread (time INTEGER PRIMARY KEY, lines INTEGER NOT NULL) STRICT"

  /// Version 3 did not know the first contact with the internet, and took a copy of a program for the program.
  private static func addPlaces(to database: Database) throws {
    try database.transaction {
      try database.run(unread)
      try database.run("ALTER TABLE program ADD COLUMN internet INTEGER")
      try database.run(
        """
        UPDATE program SET internet = (SELECT min(first) FROM peer
          WHERE peer.program = program.id AND reach = 'internet' AND incoming = 0)
        """)
      for row in try database.run(
        "SELECT id, key, path, signer FROM program WHERE path IS NOT NULL")
      {
        guard let key = row[1].text, let path = row[2].text, let signer = row[3].text else {
          continue
        }
        let next =
          Signer(signer) == .unknown
          ? "unknown:\(path)"
          : key.hasPrefix("apple:") || key.hasPrefix("team:") ? Program.id(key, at: path) : key
        try database.run(
          "UPDATE OR IGNORE program SET key = ? WHERE id = ?", [.text(next), row[0]])
      }
      try database.run("PRAGMA user_version = 4")
    }
  }

  /// Version 1 took programs of the App Store and of Homebrew for unsigned ones, so what it says about them is not known.
  private static func improve(_ database: Database) throws {
    try database.transaction {
      try database.run("ALTER TABLE program ADD COLUMN former TEXT")
      try database.run("UPDATE program SET signer = 'unknown' WHERE signer = 'nobody'")
      try database.run(
        "UPDATE program SET signer = 'developer:' || substr(signer, 6) WHERE signer LIKE 'team:%'")
      try database.run("PRAGMA user_version = 2")
    }
  }

  private static func addOwners(to database: Database, from owners: Owners?) throws {
    try database.transaction {
      try database.run("ALTER TABLE peer ADD COLUMN owner TEXT")
      try database.run("ALTER TABLE peer ADD COLUMN country TEXT")
      try database.run("CREATE INDEX peer_address ON peer (address)")
      for row in try database.run("SELECT DISTINCT address FROM peer") {
        guard let owner = row[0].text.flatMap({ Address($0) }).flatMap({ owners?.owner(of: $0) })
        else { continue }
        try database.run(
          "UPDATE peer SET owner = ?, country = ? WHERE address = ?",
          [.text(owner.name), .text(owner.country), row[0]])
      }
      try database.run("PRAGMA user_version = 3")
    }
  }

  /// Addresses of the last day on the internet that no name was looked up for.
  package func addressesWithoutHost(since start: Date, limit: Int) throws -> [Address] {
    try ask(
      """
      SELECT address, max(last) FROM peer WHERE host IS NULL AND reach = 'internet' AND last >= ?
      GROUP BY address ORDER BY max(last) DESC LIMIT ?
      """, [Value(start), .integer(Int64(limit))]
    ).compactMap { $0[0].text.flatMap { Address($0) } }
  }

  /// An empty name stands for an address that has none, so that it is not asked for again.
  package func setHost(_ host: String, of address: Address) throws {
    try ask(
      "UPDATE peer SET host = ? WHERE address = ?",
      [.text(host.printable), .text(address.description)])
  }

  package func removeHosts() throws { try ask("UPDATE peer SET host = NULL") }

  @discardableResult
  package func record(_ entries: [Entry]) throws -> News {
    guard !entries.isEmpty else { return News() }
    return try work { database in
      try database.transaction {
        var news = News()
        for entry in entries { try record(entry, into: &news) }
        return news
      }
    }
  }

  @discardableResult
  private func ask(_ sql: String, _ values: [Value] = []) throws -> [[Value]] {
    try work { try $0.run(sql, values) }
  }

  package func note(unread lines: Int, at date: Date) throws {
    try ask(
      """
      INSERT INTO unread (time, lines) VALUES (?, ?)
      ON CONFLICT (time) DO UPDATE SET lines = max(lines, excluded.lines)
      """, [Self.time(date), .integer(Int64(lines))])
  }

  /// The most lines that one look could not read.
  package func unread(since start: Date? = nil) throws -> Int {
    let row = try ask("SELECT max(lines) FROM unread WHERE time >= ?", [Self.time(start)])
    return Int(row.first?.first?.integer ?? 0)
  }

  private func record(_ entry: Entry, into news: inout News) throws {
    let (program, peer) = (entry.program, entry.peer)
    let (programRow, isNewProgram, former) = try row(of: program, at: entry.first)
    if let former { news.changes[program.id] = former }
    let owner = peer.address.flatMap { owners?.owner(of: $0) }
    let place: [Value] = [
      programRow, .text(peer.address?.description ?? ""), .integer(Int64(peer.port)),
      .text(peer.transport.rawValue),
    ]
    let isNewPeer = try database.run(
      "SELECT 1 FROM peer WHERE program = ? AND address = ? AND port = ? AND transport = ?", place
    ).isEmpty
    let peerRow = try database.run(
      """
      INSERT INTO peer (program, address, port, transport, reach, via, incoming, first, last, owner,
        country, host)
      VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11,
        (SELECT host FROM peer WHERE address = ?2 AND host IS NOT NULL LIMIT 1))
      ON CONFLICT (program, address, port, transport) DO UPDATE SET last = max(last, excluded.last),
        via = coalesce(excluded.via, via), incoming = excluded.incoming,
        owner = excluded.owner, country = excluded.country
      RETURNING id
      """,
      place + [
        .text(peer.address.map { Reach($0).rawValue } ?? ""), Value(entry.via),
        .integer(entry.isIncoming ? 1 : 0), Value(entry.first), Value(entry.last),
        Value(owner?.name), Value(owner?.country),
      ])
    let time = Int64(entry.last.timeIntervalSince1970) / Self.step * Self.step
    try database.run(
      """
      INSERT INTO usage (peer, time, connections, received, sent, partial) VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT (peer, time) DO UPDATE SET connections = connections + excluded.connections,
        received = min(received, 4611686018427387903) + min(excluded.received, 4611686018427387903),
        sent = min(sent, 4611686018427387903) + min(excluded.sent, 4611686018427387903),
        partial = max(partial, excluded.partial)
      """,
      [
        peerRow.first?.first ?? .null, .integer(time), .integer(Int64(entry.connections)),
        Value(entry.amount.received), Value(entry.amount.sent), .integer(entry.isPartial ? 1 : 0),
      ])
    if isNewProgram { news.programs.append(program) }
    if isNewPeer { news.peers.append(entry) }
    // Decided by the first address, because a program can be known for long before it goes there.
    if let address = peer.address, Reach(address) == .internet, !entry.isIncoming,
      try !database.run(
        "UPDATE program SET internet = ? WHERE id = ? AND internet IS NULL RETURNING id",
        [Value(entry.first), programRow]
      ).isEmpty
    {
      news.outside.append(entry)
    }
  }

  /// When the history began, which is when it began to know what is usual.
  package func began() throws -> Date? {
    try ask("SELECT min(first) FROM program").first?.first?.integer.map {
      Date(timeIntervalSince1970: Double($0))
    }
  }

  private func row(of program: Program, at date: Date) throws
    -> (Value, isNew: Bool, former: Signer?)
  {
    let known = try database.run(
      "SELECT id, key, signer FROM program WHERE key = ? OR path = ? ORDER BY id DESC",
      [.text(program.id), Value(program.path)]
    ).map { (id: $0[0], key: $0[1].text, signer: Signer($0[2].text ?? "")) }
    if let same = known.first(where: { $0.key == program.id }) {
      try update(same.id, program, before: same.signer)
      return (same.id, false, nil)
    }
    let former = known.first { $0.signer != .unknown }
      .flatMap { $0.signer.isFollowed(by: program.signer) ? nil : $0.signer }
    let row = try database.run(
      """
      INSERT INTO program (key, name, path, signer, first, former) VALUES (?, ?, ?, ?, ?, ?)
      RETURNING id
      """,
      [
        .text(program.id), .text(program.name), Value(program.path), .text(program.signer.text),
        Value(date), Value(former?.text),
      ])
    return (row.first?.first ?? .null, true, former)
  }

  private func update(_ row: Value, _ program: Program, before: Signer) throws {
    var signer = program.signer
    // The kernel knows only the team. The name that was read from the certificate before is still right.
    if case .developer(let team, nil) = signer, before.team == team { signer = before }
    try database.run(
      """
      UPDATE program SET key = ?, name = ?, path = coalesce(?, path), signer = ? WHERE id = ?
      """,
      [
        .text(program.id), .text(program.name), Value(program.path), .text(signer.text), row,
      ])
  }

  /// Every program that was seen since `start`, the busiest first. `search` looks in names, paths and peers.
  package func programs(since start: Date? = nil, search: String = "") throws -> [ProgramTotal] {
    let (condition, values) = Self.condition(search)
    return try ask(
      """
      SELECT program.key, program.name, program.path, program.signer,
        CAST(min(total(usage.received), 9e18) AS INTEGER), CAST(min(total(usage.sent), 9e18) AS INTEGER),
        max(usage.partial), count(DISTINCT peer.id), program.first, max(peer.last),
        program.former
      FROM program JOIN peer ON peer.program = program.id JOIN usage ON usage.peer = peer.id
      WHERE usage.time >= ? AND \(condition)
      GROUP BY program.id ORDER BY max(peer.last) DESC, program.name
      """, [Self.time(start)] + values
    ).map { row in
      ProgramTotal(
        program: Program(
          id: row[0].text ?? "", name: row[1].text ?? "", path: row[2].text,
          signer: Signer(row[3].text ?? "")),
        total: Self.total(row[4...6]), peers: Int(row[7].integer ?? 0), first: Self.date(row[8]),
        last: Self.date(row[9]), former: row[10].text.map { Signer($0) })
    }.sorted { $0.total.amount.total > $1.total.amount.total }
  }

  /// How many peers there are, to say what a limit left out.
  package func peerCount(of program: String? = nil, since start: Date? = nil, search: String = "")
    throws -> Int
  {
    let (condition, values) = Self.condition(search)
    let row = try ask(
      """
      SELECT count(DISTINCT peer.id) FROM program JOIN peer ON peer.program = program.id
        JOIN usage ON usage.peer = peer.id
      WHERE usage.time >= ? AND (? IS NULL OR program.key = ?) AND \(condition)
      """, [Self.time(start), Value(program), Value(program)] + values)
    return Int(row.first?.first?.integer ?? 0)
  }

  /// Everybody that `program` talked to since `start`, or all programs when it is missing. The last ones come first,
  /// and a limit leaves out the oldest.
  package func peers(
    of program: String? = nil, since start: Date? = nil, search: String = "", limit: Int? = nil
  ) throws -> [PeerTotal] {
    let (condition, values) = Self.condition(search)
    return try ask(
      """
      SELECT peer.id, program.key, peer.address, peer.port, peer.transport, peer.host, peer.via,
        peer.incoming, CAST(total(usage.connections) AS INTEGER),
        CAST(min(total(usage.received), 9e18) AS INTEGER), CAST(min(total(usage.sent), 9e18) AS INTEGER),
        max(usage.partial), peer.first, peer.last, peer.owner, peer.country
      FROM program JOIN peer ON peer.program = program.id JOIN usage ON usage.peer = peer.id
      WHERE usage.time >= ? AND (? IS NULL OR program.key = ?) AND \(condition)
      GROUP BY peer.id ORDER BY peer.last DESC, peer.id LIMIT ?
      """,
      [Self.time(start), Value(program), Value(program)] + values + [.integer(Int64(limit ?? -1))]
    ).map { row in
      PeerTotal(
        id: row[0].integer ?? 0, program: row[1].text ?? "",
        peer: Peer(
          address: Address(row[2].text ?? ""), port: UInt16(clamping: row[3].integer ?? 0),
          transport: Transport(rawValue: row[4].text ?? "") ?? .tcp),
        host: row[5].text.flatMap { $0.isEmpty ? nil : $0 }, owner: row[14].text,
        country: row[15].text, via: row[6].text, isIncoming: row[7].integer == 1,
        connections: Int(row[8].integer ?? 0), total: Self.total(row[9...11]),
        first: Self.date(row[12]), last: Self.date(row[13]))
    }
  }

  /// Removes what is older than `date`, and programs and peers that nothing is left of.
  package func remove(before date: Date) throws {
    try work { database in
      try database.transaction {
        try database.run("DELETE FROM usage WHERE time < ?", [Value(date)])
        try database.run("DELETE FROM unread WHERE time < ?", [Value(date)])
        try database.run("DELETE FROM peer WHERE id NOT IN (SELECT peer FROM usage)")
        try database.run("DELETE FROM program WHERE id NOT IN (SELECT program FROM peer)")
      }
    }
  }

  package func removeAll() throws {
    try work { database in
      try database.transaction {
        try database.run("DELETE FROM program")
        try database.run("DELETE FROM unread")
      }
      try database.run("PRAGMA wal_checkpoint(TRUNCATE)")
      try database.run("VACUUM")
    }
  }

  /// Every word of the search has to be found somewhere.
  private static func condition(_ search: String) -> (String, [Value]) {
    let words = search.split(whereSeparator: \.isWhitespace)
    guard !words.isEmpty else { return ("1", []) }
    let part = """
      (instr(lower(program.name), lower(?)) OR instr(lower(coalesce(program.path, '')), lower(?))
        OR instr(lower(coalesce(peer.host, '')), lower(?)) OR instr(peer.address, lower(?))
        OR instr(lower(coalesce(peer.owner, '')), lower(?))
        OR CAST(peer.port AS TEXT) = ? OR peer.transport = lower(?))
      """
    return (
      words.map { _ in part }.joined(separator: " AND "),
      words.flatMap { Array(repeating: Value.text(String($0)), count: 7) }
    )
  }

  private static func time(_ date: Date?) -> Value {
    .integer(date.map { Int64($0.timeIntervalSince1970) / step * step } ?? 0)
  }
  private static func date(_ value: Value) -> Date {
    Date(timeIntervalSince1970: Double(value.integer ?? 0))
  }
  private static func total(_ row: ArraySlice<Value>) -> Total {
    let values = row.map { UInt64(clamping: $0.integer ?? 0) }
    return Total(amount: Amount(received: values[0], sent: values[1]), isPartial: values[2] > 0)
  }
}
