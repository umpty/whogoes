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
    count == 1 ? "1 byte" : count < 1000 ? "\(count) bytes" : large(Double(count))
  }

  /// In KB, MB or GB, never in bytes, so that little traffic is no number that jumps.
  package func rate(_ count: Double) -> String { "\(large(count))/s" }

  private func large(_ count: Double) -> String {
    var (value, unit) = (count / 1000, "KB")
    for larger in ["MB", "GB", "TB"] where value >= 999.5 {
      (value, unit) = (value / 1000, larger)
    }
    let digits = unit != "KB" && value < 99.95 ? 1 : 0
    let number = value.formatted(
      .number.precision(.fractionLength(digits)).grouping(.never).locale(locale))
    return "\(number) \(unit)"
  }

  /// The widest that a speed can be, so that its place never changes.
  package var widestRate: String { rate(88_800_000) }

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

  /// `2026-12-27` as the user writes a day.
  package static func day(_ text: String, locale: Locale = .autoupdatingCurrent) -> String {
    let form = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
    guard let date = try? form.parse(text) else { return text }
    var style = Date.FormatStyle(date: .long, time: .omitted, locale: locale)
    style.timeZone = .gmt
    return date.formatted(style)
  }

  package static func signer(_ signer: Signer) -> String {
    switch signer {
    case .apple: "Apple"
    case .store: "App Store"
    case .developer(let team, let name): name ?? "Developer \(team)"
    case .homebrew: "Homebrew"
    case .nobody: "Not signed"
    case .broken: "Signature broken"
    case .unknown: "Signature unknown"
    }
  }

  /// What is wrong with a program, which is the only thing that gets a sign.
  package static func alarm(_ row: ProgramTotal) -> String? {
    if row.program.signer == .broken { return signer(.broken) }
    return row.former.map { "Signer changed, was \(signer($0))" }
  }

  package static func address(_ peer: Peer) -> String {
    peer.address.map { "\($0)" } ?? "Unknown address"
  }

  /// Everything that is known of who it is, with how it is known.
  package static func whole(_ peer: PeerTotal) -> String {
    guard let host = peer.host else { return address(peer.peer) }
    return "\(host)\n\(address(peer.peer))\nName looked up from the address"
  }

  /// Where the owner is registered, which is not where the machine stands.
  package func country(_ code: String) -> String {
    "Registered in \(locale.localizedString(forRegionCode: code) ?? code)"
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
    switch peer.transport {
    case .tcp: return "\(peer.port)"
    case .udp: return "\(peer.port) UDP"
    case .quic: return "\(peer.port) QUIC"
    }
  }

  /// What macOS told and what could not be understood.
  package static func unread(_ lines: Int) -> String? {
    lines == 0 ? nil : lines == 1 ? "1 connection unreadable" : "\(lines) connections unreadable"
  }

  package static func sight(_ sight: Sight) -> String? {
    switch sight {
    case .starting, .everything: nil
    case .partly: "Not all programs seen"
    case .nothing: "Connections unknown"
    }
  }
}
