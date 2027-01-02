import Foundation
import SystemPackage
import WhogoesCore
import WhogoesInterface
import WhogoesStorage

/// Everything that is written for people or programs goes through here.
enum Output {
  static let words = Words()

  /// Names come from other programs, so nothing in them may move the cursor or break a line.
  static func write(_ line: String) throws {
    try FileDescriptor.standardOutput.writeAll("\(line.printable)\n".utf8)
  }

  static func table(_ head: [String], _ rows: [[String]], right: Set<Int>) throws {
    let lines = [head] + rows.map { $0.map(\.printable) }
    let widths = head.indices.map { column in lines.map { $0[column].count }.max() ?? 0 }
    for line in lines {
      let cells = line.enumerated().map { column, text in
        let space = String(repeating: " ", count: widths[column] - text.count)
        return right.contains(column) ? space + text : text + space
      }
      var text = cells.joined(separator: "  ")
      while text.last == " " { text.removeLast() }
      try write(text)
    }
  }

  /// JSON lets characters through that nobody sees and that turn the text around in a terminal. Written as numbers they
  /// are still the same to a program.
  static func escaped(_ json: String) -> String {
    var result = ""
    for scalar in json.unicodeScalars {
      if String(scalar).printable == String(scalar) {
        result.unicodeScalars.append(scalar)
      } else {
        for unit in String(scalar).utf16 {
          let digits = String(unit, radix: 16)
          result += "\\u" + String(repeating: "0", count: 4 - digits.count) + digits
        }
      }
    }
    return result
  }

  static func json(_ records: [some Encodable]) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    for record in records {
      let line = String(decoding: try encoder.encode(record), as: UTF8.self)
      try FileDescriptor.standardOutput.writeAll("\(escaped(line))\n".utf8)
    }
  }
}

struct ProgramRecord: Encodable {
  let program: String
  let id: String
  let path: String?
  let signer: String
  /// Who signed the one that was in this place before, when that was somebody else.
  let formerSigner: String?
  let received: UInt64
  let sent: UInt64
  /// Whether macOS did not tell a part of the amounts.
  let incomplete: Bool
  let peers: Int
  let firstSeen: Date
  let lastSeen: Date

  init(_ row: ProgramTotal) {
    program = row.program.name
    id = row.program.id
    path = row.program.path
    signer = row.program.signer.text
    formerSigner = row.former?.text
    received = row.total.amount.received
    sent = row.total.amount.sent
    incomplete = row.total.isPartial
    peers = row.peers
    firstSeen = row.first
    lastSeen = row.last
  }
}

struct PeerRecord: Encodable {
  let program: String?
  let id: String
  let path: String?
  let signer: String?
  let via: String?
  let address: String?
  let owner: String?
  let country: String?
  /// Looked up from the address, when the user wanted that.
  let addressName: String?
  let port: UInt16
  let transport: String
  let incoming: Bool
  let connections: Int
  let received: UInt64
  let sent: UInt64
  let incomplete: Bool
  let firstSeen: Date
  let lastSeen: Date

  init(_ row: PeerTotal, program: Program?) {
    self.program = program?.name
    id = row.program
    path = program?.path
    signer = program?.signer.text
    via = row.via
    address = row.peer.address?.description
    owner = row.owner
    country = row.country
    addressName = row.host
    port = row.peer.port
    transport = row.peer.transport.rawValue
    incoming = row.isIncoming
    connections = row.connections
    received = row.total.amount.received
    sent = row.total.amount.sent
    incomplete = row.total.isPartial
    firstSeen = row.first
    lastSeen = row.last
  }
}

struct ContactRecord: Encodable {
  let time: Date
  /// How many there were to the same peer in this second.
  let connections: Int
  let program: String
  let id: String
  let path: String?
  let signer: String
  let via: String?
  let address: String?
  let port: UInt16
  let transport: String
  let incoming: Bool

  init(_ entry: Entry) {
    time = entry.first
    connections = entry.connections
    program = entry.program.name
    id = entry.program.id
    path = entry.program.path
    signer = entry.program.signer.text
    via = entry.via
    address = entry.peer.address?.description
    port = entry.peer.port
    transport = entry.peer.transport.rawValue
    incoming = entry.isIncoming
  }
}
