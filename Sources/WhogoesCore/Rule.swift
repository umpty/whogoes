package import Foundation

/// The ports from `first` to `last`, both included.
package struct Ports: Hashable, Sendable, Codable, CustomStringConvertible {
  package let first: UInt16
  package let last: UInt16

  package static let all = Ports(uncheckedFirst: 0, last: .max)

  private init(uncheckedFirst first: UInt16, last: UInt16) {
    self.first = first
    self.last = last
  }

  package init?(_ first: UInt16, _ last: UInt16) {
    guard first <= last else { return nil }
    self.init(uncheckedFirst: first, last: last)
  }

  /// `443` or `6881-6889`.
  package init?(_ text: some StringProtocol) {
    let parts = text.split(separator: "-", omittingEmptySubsequences: false)
    guard (1...2).contains(parts.count), parts.allSatisfy({ $0.first?.isNumber == true }),
      let first = UInt16(parts[0]), first > 0, let last = UInt16(parts[parts.count - 1])
    else { return nil }
    self.init(first, last)
  }

  package init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let text = try container.decode(String.self)
    guard let ports = text == "all" ? .all : Ports(text) else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "No ports: \(text)")
    }
    self = ports
  }

  package func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(description)
  }

  package func contains(_ port: UInt16) -> Bool { (first...last).contains(port) }
  package func contains(_ other: Ports) -> Bool { first <= other.first && other.last <= last }
  package var count: Int { Int(last) - Int(first) + 1 }
  package var description: String {
    self == .all ? "all" : first == last ? "\(first)" : "\(first)-\(last)"
  }
}

/// Whom a rule is about.
package enum Target: Hashable, Sendable {
  case network(Network)
  /// The name and everything below it.
  case domain(Domain)

  /// An address, a network such as `192.0.2.0/24`, or a domain.
  package init?(_ text: some StringProtocol) {
    if let network = Network(text) {
      self = .network(network)
    } else if let domain = Domain(text) {
      self = .domain(domain)
    } else {
      return nil
    }
  }

  package var text: String {
    switch self {
    case .network(let network): network.description
    case .domain(let domain): domain.description
    }
  }
}

extension Target: Codable {
  package init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let text = try container.decode(String.self)
    guard let target = Target(text) else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "No target: \(text)")
    }
    self = target
  }

  package func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(text)
  }
}

package struct Rule: Hashable, Sendable, Codable, Identifiable {
  package enum Action: String, Sendable, Codable, CaseIterable { case block, allow }

  package var id: UUID
  package var action: Action
  /// The identifier of a program. Nothing in macOS holds one program to a rule without an entitlement of Apple, so
  /// nothing makes such rules yet, and `Enforcement` refuses them.
  package var program: Program.ID?
  package var target: Target
  package var ports: Ports
  /// Missing for both.
  package var transport: Transport?
  package var isOn: Bool
  package var ends: Date?
  package var note: String

  package init(
    id: UUID = UUID(), action: Action = .block, program: Program.ID? = nil, target: Target,
    ports: Ports = .all, transport: Transport? = nil, isOn: Bool = true, ends: Date? = nil,
    note: String = ""
  ) {
    self.id = id
    self.action = action
    self.program = program
    self.target = target
    self.ports = ports
    self.transport = transport
    self.isOn = isOn
    self.ends = ends
    self.note = note
  }

  package func counts(at date: Date) -> Bool { isOn && ends.map { $0 > date } ?? true }

  /// How narrow a rule is. The narrowest one decides, and of two that are as narrow the one that blocks.
  package var narrowness: Narrowness {
    let width =
      switch target {
      case .domain(let domain): domain.depth
      case .network(let network): network.length
      }
    return Narrowness(
      program: program == nil ? 0 : 1, target: width, ports: -ports.count,
      transport: transport == nil ? 0 : 1)
  }

  package struct Narrowness: Comparable, Sendable {
    let program: Int
    let target: Int
    let ports: Int
    let transport: Int

    package static func < (first: Narrowness, second: Narrowness) -> Bool {
      (first.program, first.target, first.ports, first.transport)
        < (second.program, second.target, second.ports, second.transport)
    }
  }

  package func isStronger(than other: Rule) -> Bool {
    if narrowness != other.narrowness { return narrowness > other.narrowness }
    return action == .block && other.action == .allow
  }
}

extension Transport: Codable {}

/// What is asked about: one connection to be.
package struct Contact: Sendable, Hashable {
  package let program: Program.ID?
  package let address: Address?
  package let host: Domain?
  package let port: UInt16
  package let transport: Transport

  package init(
    program: Program.ID? = nil, address: Address? = nil, host: Domain? = nil, port: UInt16,
    transport: Transport = .tcp
  ) {
    self.program = program
    self.address = address
    self.host = host
    self.port = port
    self.transport = transport
  }
}

extension Rule {
  package func matches(_ contact: Contact) -> Bool {
    guard program == nil || program == contact.program, ports.contains(contact.port),
      transport == nil || transport == contact.transport
    else { return false }
    switch target {
    case .network(let network): return contact.address.map(network.contains) ?? false
    case .domain(let domain): return contact.host.map(domain.contains) ?? false
    }
  }
}
