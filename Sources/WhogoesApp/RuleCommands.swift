import ArgumentParser
import Foundation
import SystemPackage
import WhogoesCore
import WhogoesGuard
import WhogoesInterface

/// Asks the helper, which keeps the rules and holds this Mac to them.
enum Helper {
  static func ask(_ request: GuardRequest) throws -> GuardReply {
    guard FileManager.default.fileExists(atPath: GuardPlace.socket) else {
      throw Failure(description: "The helper is not installed, so nothing is blocked")
    }
    let reply: GuardReply
    do { reply = try GuardChannel.ask(request, within: 12) } catch {
      throw Failure(
        description:
          "The helper does not answer. Turn everything off with: sudo \(GuardPlace.tool) off")
    }
    if case .refused(let reason) = reply { throw Failure(description: reason) }
    return reply
  }

  static func policy() throws -> Policy {
    guard case .policy(let policy) = try ask(.policy) else { throw odd }
    return policy
  }

  /// Changes the rules and says what came of it. Nothing is called blocked that a try did not show to be blocked.
  static func change(_ work: (inout Policy) throws -> Void) throws {
    var policy = try policy()
    try work(&policy)
    guard case .status(let status) = try ask(.apply(policy)) else { throw odd }
    try tell(status)
  }

  static func tell(_ status: GuardStatus) throws {
    try Output.write(status.isOn ? "On" : "Off. Nothing is blocked")
    if status.isOn {
      try Output.write("Addresses  \(word(status.addresses))")
      try Output.write("Domains    \(word(status.names))")
    }
    for problem in status.problems {
      try FileDescriptor.standardError.writeAll("whogoes: \(problem.printable)\n".utf8)
    }
    if status.addresses == .fails || status.names == .fails || !status.problems.isEmpty {
      throw ExitCode(1)
    }
  }

  private static func word(_ effect: GuardStatus.Effect) -> String {
    switch effect {
    case .idle: "No rules"
    case .works: "Blocked, tried just now"
    case .fails: "NOT BLOCKED: a try got through"
    case .unknown: "Unknown, it could not be tried"
    }
  }

  static var odd: Failure { Failure(description: "The helper gave an odd answer") }
}

struct RuleArguments: ParsableArguments {
  @Argument(help: "An address, a network such as 192.0.2.0/24, or a domain with all below it.")
  var target: Target

  @Option(help: "Ports, such as 443 or 6881-6889. Only for addresses and networks.")
  var ports: Ports?

  @Option(help: "Only tcp or only udp. Only for addresses and networks.")
  var transport: Transport?

  @Option(name: .customLong("for"), help: "How long: 30m, 12h or 7d. Without it, always.")
  var duration: Age?

  func validate() throws {
    if case .domain = target, ports != nil || transport != nil {
      throw ValidationError("A domain is blocked as a whole, without ports or transport.")
    }
  }

  func apply(_ action: Rule.Action) throws {
    let rule = Rule(
      action: action, target: target, ports: ports ?? .all, transport: transport,
      ends: duration.map { Date(timeIntervalSinceNow: $0.seconds) })
    try Helper.change { policy in
      policy.rules.removeAll {
        $0.target == rule.target && $0.ports == rule.ports && $0.transport == rule.transport
      }
      policy.rules.append(rule)
      policy.isOn = true
    }
  }
}

extension Target: ExpressibleByArgument {
  public init?(argument: String) { self.init(argument) }
}
extension Ports: ExpressibleByArgument {
  public init?(argument: String) { self.init(argument) }
}
extension Transport: ExpressibleByArgument {}

struct Block: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Blocks an address, a network or a domain for the whole Mac")
  @OptionGroup var rule: RuleArguments
  func run() throws { try rule.apply(.block) }
}

struct Allow: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Leaves out a part of what is blocked. The narrowest rule decides")
  @OptionGroup var rule: RuleArguments
  func run() throws { try rule.apply(.allow) }
}

struct Unblock: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Removes every rule about a target")
  @Argument(help: "The address, network or domain of the rule.")
  var target: Target

  func run() throws {
    try Helper.change { policy in
      let count = policy.rules.count
      policy.rules.removeAll { $0.target == target }
      guard policy.rules.count < count else {
        throw Failure(description: "There is no rule about \(target.text)")
      }
    }
  }
}

struct Rules: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Lists the rules")
  @Flag(help: "Write one JSON object per line.")
  var json = false

  func run() throws {
    let policy = try Helper.policy()
    if json {
      try Output.json(policy.rules)
      return
    }
    try Output.table(
      ["RULE", "TARGET", "PORTS", "TRANSPORT", "UNTIL"],
      policy.rules.map { rule in
        [
          rule.action.rawValue, rule.target.text, rule.ports.description,
          rule.transport?.rawValue ?? "all", rule.ends.map(Output.words.time) ?? "",
        ]
      }, right: [])
  }
}

struct Lists: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "blocklist",
    abstract: "Blocks what a file names: domains, addresses, or lines of a hosts file")
  @Argument(help: "The file, or - for the input. It takes the place of the one before.")
  var file: String?

  @Flag(help: "Blocks no list any more.")
  var remove = false

  func validate() throws {
    guard (file == nil) == remove else { throw ValidationError("Give a file, or --remove.") }
  }

  func run() async throws {
    var text = ""
    if let file {
      let data =
        try file == "-"
        ? FileHandle.standardInput.readToEnd() ?? Data() : Data(contentsOf: URL(filePath: file))
      text = String(decoding: data, as: UTF8.self)
      let list = Blocklist(text)
      guard !list.isEmpty else {
        throw Failure(
          description: "The list names nothing that can be blocked. Nothing was changed")
      }
      let skipped = list.skipped > 0 ? ", \(list.skipped) lines skipped" : ""
      try Output.write("\(list.domains.count) domains, \(list.networks.count) networks\(skipped)")
    }
    try Helper.change { policy in
      policy.list = text
      policy.isOn = true
    }
  }
}

struct On: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Blocks what the rules say")
  func run() throws {
    guard case .status(let status) = try Helper.ask(.turn(on: true)) else { throw Helper.odd }
    try Helper.tell(status)
  }
}

struct Off: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Blocks nothing any more, and keeps the rules")
  func run() throws {
    guard case .status(let status) = try Helper.ask(.turn(on: false)) else { throw Helper.odd }
    try Helper.tell(status)
  }
}

struct Status: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Tries whether what should be blocked is blocked")
  func run() throws {
    guard case .status(let status) = try Helper.ask(.status) else { throw Helper.odd }
    try Helper.tell(status)
  }
}
