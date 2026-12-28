import AppKit
import Foundation
import WhogoesCore
import WhogoesInterface
import WhogoesStorage

/// Tells what a test wrote into it.
actor Script: Watching {
  private var watched: [Watched]
  private(set) var starts = 0
  private(set) var stops = 0

  init(_ watched: [Watched]) { self.watched = watched }

  func start() { starts += 1 }
  func stop() { stops += 1 }
  private(set) var takes = 0

  func take(at date: Date) -> Watched {
    takes += 1
    return next()
  }

  private func next() -> Watched {
    watched.isEmpty ? Watched(sight: .everything) : watched.removeFirst()
  }
}

struct Refused: Error {}

@MainActor
final class FakeLogin: LoginItem {
  var isEnabled = false
  var refuses = false
  func setEnabled(_ enabled: Bool) throws {
    if refuses { throw Refused() }
    isEnabled = enabled
  }
}

/// Programs and addresses that do not exist: the addresses are the ones that are set aside for examples.
enum Made {
  static let noon = Date(timeIntervalSince1970: 1_800_014_400)
  static let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
  }()
  static let words = Words(
    locale: Locale(identifier: "en_US_POSIX"), calendar: calendar, now: { noon })

  static func program(
    _ name: String, _ signer: Signer = .developer(team: "ABCDE12345", name: "Example Works")
  ) -> Program {
    Program(
      name: name, path: "/Applications/\(name).app", signer: signer, identifier: "example.\(name)")
  }

  static func entry(
    _ program: Program, _ address: String?, _ received: UInt64, _ sent: UInt64, port: UInt16 = 443,
    transport: Transport = .tcp, via: String? = nil, isIncoming: Bool = false,
    isPartial: Bool = false, before: Double = 0
  ) -> Entry {
    Entry(
      program: program,
      peer: Peer(
        address: address.flatMap { Address($0) }, port: port, transport: transport), via: via,
      isIncoming: isIncoming, connections: 1, amount: Amount(received: received, sent: sent),
      isPartial: isPartial, first: noon - before, last: noon - before)
  }

  static let day: [Entry] = [
    entry(program("Letterbox"), "203.0.113.25", 48_200_000, 1_900_000, port: 993),
    entry(program("Letterbox"), "203.0.113.26", 512_000, 8_400_000, port: 587, before: 5400),
    entry(program("Letterbox"), "2001:db8:42:7::9d1c:44", 9_100, 3_200, before: 7200),
    entry(program("Tidemark Browser"), "198.51.100.7", 1_840_000_000, 22_000_000),
    entry(
      program("Tidemark Browser"), "198.51.100.80", 74_000_000, 3_100_000, transport: .udp,
      via: "com.example.network"),
    entry(program("Tidemark Browser"), "2001:db8::51", 4_300_000, 210_000, before: 3600),
    entry(program("timekeeper", .apple), "192.0.2.123", 4_800, 4_800, port: 123, transport: .udp),
    entry(program("updater-helper", .broken), "192.0.2.200", 120_000, 88_000_000, port: 8443),
    entry(program("Songbird Station"), "203.0.113.140", 312_000_000, 1_200_000, before: 9000),
    entry(program("lookupd", .apple), nil, 730_000, 410_000, port: 0, transport: .udp),
    entry(
      program("Sharing", .apple), "192.168.1.40", 9_300_000, 61_000_000, port: 445,
      isIncoming: true),
    entry(program("scand", .apple), "192.168.1.9", 0, 0, port: 9100, isPartial: true),
    entry(
      program("Notebook With A Name That Is Much Too Long For A List"), "203.0.113.9", 71_000, 9_000
    ),
  ]

  @MainActor static let actions = Actions(icon: { program in
    let image = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { frame in
      let hue = CGFloat(program.name.unicodeScalars.reduce(0) { $0 + $1.value } % 100) / 100
      NSColor(hue: hue, saturation: 0.45, brightness: 0.8, alpha: 1).setFill()
      NSBezierPath(roundedRect: frame.insetBy(dx: 3, dy: 3), xRadius: 9, yRadius: 9).fill()
      return true
    }
    return image
  })

  static func file() -> URL {
    FileManager.default.temporaryDirectory.appending(
      path: "whogoes-\(UUID().uuidString)/history.sqlite")
  }

  /// Owners that do not exist, for the addresses that are set aside for examples.
  static func owners() throws -> Owners {
    let names =
      "\t\nNL\tVoorbeeld Networks B.V.\nUS\tExample Works, Inc.\nDE\tBeispiel Hosting GmbH"
    let networks: [(String, UInt8)] = [
      ("0.0.0.0", 0), ("192.0.2.0", 1), ("192.0.3.0", 0), ("198.51.100.0", 2), ("198.51.101.0", 0),
      ("203.0.113.0", 3), ("203.0.114.0", 0),
    ]
    func number(_ value: UInt64) -> [UInt8] {
      value < 128 ? [UInt8(value)] : [UInt8(value & 127) | 128] + number(value >> 7)
    }
    var (starts, before) = ([UInt8](), UInt64(0))
    for (text, _) in networks {
      let start = (Address(text)?.high ?? 0) >> 40
      starts += number((start - before) << 1)
      before = start
    }
    let text = Array(names.utf8)
    let head = Array("whogoes owners 1 2026-12-27\n".utf8) + number(UInt64(text.count)) + text
    let table = [UInt8(networks.count)] + number(UInt64(starts.count)) + starts
    let places = [UInt8(networks.count), UInt8(networks.count)] + networks.map(\.1)
    return try Owners(head + table + places + [0, 0, 0, 0])
  }

  /// A monitor that has seen `entries`, with the sockets of the last minute still open.
  @MainActor
  static func monitor(_ entries: [Entry] = day, sight: Sight = .everything) async throws -> Monitor
  {
    let open = Dictionary(
      entries.filter { $0.last == noon && $0.peer.address != nil }.map {
        (Ledger.Key(program: $0.program.id, peer: $0.peer), 1)
      }
    ) { $0 + $1 }
    let monitor = Monitor(
      watching: Script([
        Watched(sight: .starting), Watched(entries: entries, open: open, sight: sight),
      ]), history: try History(file: file(), owners: try owners()), calendar: calendar)
    monitor.lookUp = { $0 == Address("203.0.113.25") ? "mail.voorbeeld.example" : nil }
    await monitor.tick(at: noon - 2)
    monitor.show(.panel)
    monitor.show(.window)
    await monitor.tick(at: noon)
    await monitor.naming?.value
    await monitor.load(at: noon)
    return monitor
  }
}
