package import Foundation

/// What the user wants the helper to do. The helper keeps it, so that it counts also before somebody signs in.
package struct Policy: Codable, Sendable, Equatable {
  package var isOn: Bool
  package var rules: [Rule]
  /// What the lists of others say, each entry in a line.
  package var list: String
  /// Whether all questions for names go through the helper, also when no name is blocked. It then knows the name
  /// behind an address.
  package var showsNames: Bool

  package init(isOn: Bool = true, rules: [Rule] = [], list: String = "", showsNames: Bool = false) {
    self.isOn = isOn
    self.rules = rules
    self.list = list
    self.showsNames = showsNames
  }

  package func enforcement(at date: Date) -> Enforcement {
    Enforcement(rules: rules.filter { $0.counts(at: date) }, list: Blocklist(list))
  }

  /// When a rule ends the next time.
  package func nextChange(after date: Date) -> Date? {
    rules.filter(\.isOn).compactMap(\.ends).filter { $0 > date }.min()
  }
}

/// What the helper really does, read back and not assumed.
package struct GuardStatus: Codable, Sendable, Equatable {
  package enum Effect: String, Codable, Sendable {
    /// Nothing is asked of it.
    case idle
    /// A try showed that it works.
    case works
    /// A try showed that it does not.
    case fails
    /// It could not be tried, for example without a network.
    case unknown
  }

  package var version: String
  package var isOn: Bool
  package var addresses: Effect
  package var names: Effect
  package var problems: [String]

  package init(
    version: String, isOn: Bool = false, addresses: Effect = .idle, names: Effect = .idle,
    problems: [String] = []
  ) {
    self.version = version
    self.isOn = isOn
    self.addresses = addresses
    self.names = names
    self.problems = problems
  }
}

/// What the application and the command can ask of the helper.
package enum GuardRequest: Codable, Sendable, Equatable {
  case status
  case policy
  case apply(Policy)
  case turn(on: Bool)
  /// The names behind addresses that were asked for since the last call.
  case names
  /// From the helper to the part of it that answers names.
  case resolve(Policy)
}

package enum GuardReply: Codable, Sendable, Equatable {
  case status(GuardStatus)
  case policy(Policy)
  case names([String: String])
  case port(UInt16)
  case refused(String)
}

package enum GuardPlace {
  package static let label = "io.github.umpty.whogoes"
  package static let socket = "/var/run/io.github.umpty.whogoes.sock"
  package static let names = "/var/run/io.github.umpty.whogoes.names.sock"
  package static let tool = "/Library/PrivilegedHelperTools/io.github.umpty.whogoes"
  package static let service = "/Library/LaunchDaemons/io.github.umpty.whogoes.plist"
  package static let folder = "/Library/Application Support/io.github.umpty.whogoes"
  package static let anchor = "com.apple/io.github.umpty.whogoes"
}
