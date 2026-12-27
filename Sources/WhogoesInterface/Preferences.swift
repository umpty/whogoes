package import Foundation
import Observation

package enum Keeping: Int, CaseIterable, Sendable {
  case month = 30
  case quarter = 90
  case year = 365

  package var label: String {
    switch self {
    case .month: "30 Days"
    case .quarter: "90 Days"
    case .year: "1 Year"
    }
  }
}

/// What starts with the Mac.
@MainActor
package protocol LoginItem {
  var isEnabled: Bool { get }
  func setEnabled(_ enabled: Bool) throws
}

@MainActor
@Observable
package final class Preferences {
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let login: any LoginItem
  package private(set) var opensAtLogin: Bool
  package private(set) var loginProblem: String?

  package var keeping: Keeping { didSet { defaults.set(keeping.rawValue, forKey: "keepDays") } }
  /// Asks the resolver of this Mac for the names of addresses. Off, because each question tells it something.
  package var looksUpNames: Bool {
    didSet { defaults.set(looksUpNames, forKey: "lookUpNames") }
  }
  package var tellsAboutNew: Bool {
    didSet { defaults.set(tellsAboutNew, forKey: "tellAboutNew") }
  }
  /// Why there are no messages although the user wants them.
  package var messageProblem: String?
  package var showsRates: Bool { didSet { defaults.set(showsRates, forKey: "showRates") } }

  package init(defaults: UserDefaults, login: any LoginItem) {
    self.defaults = defaults
    self.login = login
    keeping = Keeping(rawValue: defaults.integer(forKey: "keepDays")) ?? .quarter
    showsRates = defaults.bool(forKey: "showRates")
    looksUpNames = defaults.bool(forKey: "lookUpNames")
    tellsAboutNew = defaults.bool(forKey: "tellAboutNew")
    opensAtLogin = login.isEnabled
  }

  package func setOpensAtLogin(_ isOn: Bool) {
    do {
      try login.setEnabled(isOn)
      loginProblem = nil
    } catch {
      loginProblem = "Not allowed by macOS"
    }
    opensAtLogin = login.isEnabled
  }
}
