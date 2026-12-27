package import Foundation
package import WhogoesCore
package import WhogoesStorage

/// How values are written, everywhere the same.
package struct Words: Sendable {
  private let locale: Locale
  private let calendar: Calendar
  private let now: @Sendable () -> Date

  package init(
    locale: Locale = .autoupdatingCurrent, calendar: Calendar = .autoupdatingCurrent,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.locale = locale
    self.calendar = calendar
    self.now = now
  }

  package func bytes(_ count: UInt64) -> String {
    Int64(clamping: count).formatted(
      ByteCountFormatStyle(style: .file, spellsOutZero: false, locale: locale))
  }

  package func rate(_ count: UInt64) -> String { "\(bytes(count))/s" }

  /// An amount of which a part is missing is a lower limit, and one of which all is missing is unknown.
  package func amount(_ total: Total, _ part: KeyPath<Amount, UInt64>) -> String {
    if total.isUnknown { return "Unknown" }
    let text = bytes(total.amount[keyPath: part])
    return total.isPartial ? "\u{2265} \(text)" : text
  }

  package func time(_ date: Date) -> String {
    let now = now()
    let time = Date.FormatStyle(
      date: .omitted, time: .shortened, locale: locale, calendar: calendar,
      timeZone: calendar.timeZone)
    if calendar.isDate(date, inSameDayAs: now) { return date.formatted(time) }
    var day = Date.FormatStyle(
      locale: locale, calendar: calendar, timeZone: calendar.timeZone
    ).day().month(.abbreviated)
    if !calendar.isDate(date, equalTo: now, toGranularity: .year) { day = day.year() }
    return "\(date.formatted(day)), \(date.formatted(time))"
  }

  package static func signer(_ signer: Signer) -> String {
    switch signer {
    case .apple: "Apple"
    case .team(let team): "Developer \(team)"
    case .nobody: "No known developer"
    case .unknown: "Signature unknown"
    }
  }

  package static func address(_ peer: Peer) -> String {
    peer.address.map { "\($0)" } ?? "Unknown address"
  }

  private static let services: [Transport: [UInt16: String]] = [
    .tcp: [
      21: "FTP", 22: "SSH", 25: "SMTP", 53: "DNS", 80: "HTTP", 110: "POP3", 143: "IMAP",
      443: "HTTPS", 445: "SMB", 465: "SMTP", 548: "AFP", 587: "SMTP", 853: "DNS", 993: "IMAP",
      995: "POP3", 3306: "MySQL", 3389: "RDP", 5223: "Push", 5432: "PostgreSQL", 5900: "VNC",
      6379: "Redis",
    ],
    .udp: [
      53: "DNS", 67: "DHCP", 123: "NTP", 443: "QUIC", 547: "DHCP", 1900: "SSDP", 3478: "STUN",
      5353: "mDNS",
    ],
  ]

  /// What the port is usually for. What really runs there can be something else.
  package static func port(_ peer: Peer) -> String {
    guard peer.port > 0 else { return "" }
    if let service = services[peer.transport]?[peer.port] { return "\(peer.port) \(service)" }
    return peer.transport == .udp ? "\(peer.port) UDP" : "\(peer.port)"
  }

  package static func sight(_ sight: Sight) -> String? {
    switch sight {
    case .starting, .everything: nil
    case .ownPrograms: "System programs unknown"
    case .nothing: "Connections unknown"
    }
  }
}
