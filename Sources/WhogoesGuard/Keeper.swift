import Darwin
package import Foundation
import Synchronization
package import WhogoesCore

/// Holds this Mac to the policy, and lets go of it when something is wrong. A Mac without a network is worse than one
/// without rules.
package final class Keeper: Sendable {
  package static let version = "0.1.0"
  private static let check: Double = 30
  private static let missing: Double = 600
  /// So many starts in a row that ended early, and the policy is given up.
  private static let mostStarts = 3
  private static let healthy: Double = 60
  private static let memory: Double = 600

  package enum Step: Sendable { case go, remove }

  private struct State {
    var policy: Policy
    var problems: [String] = []
    /// The process that answers names, and the setting that sends macOS to it. They come and go together.
    var answering: NamesProcess?
    var names: SystemNames?
    var silences: [Date] = []
    var next: Date?
    var application: String?
    var missingSince: Date?
  }

  private let state: Mutex<State>
  private let store: PolicyStore

  package init(store: PolicyStore) {
    self.store = store
    var problems: [String] = []
    var policy = Policy(isOn: false)
    do { policy = try store.read() } catch { problems.append("The rules cannot be read") }
    if store.countStart() >= Self.mostStarts, policy.isOn {
      policy.isOn = false
      problems.append("Switched off after \(Self.mostStarts) failures")
      try? store.write(policy)
    }
    state = Mutex(State(policy: policy, problems: problems, application: store.application))
  }

  package func start() {
    apply()
    Thread.detachNewThread { [self] in watch() }
  }

  /// Takes the setting away as soon as the process that answers names is silent, and only then looks for a new one. When
  /// this process hangs in its place, the other one goes on answering.
  private func watch() {
    var failures = 0
    while true {
      Thread.sleep(forTimeInterval: 1)
      guard let port = state.withLock({ $0.answering?.port }) else {
        failures = 0
        continue
      }
      failures = Resolver.answers(at: port, within: 1.5) ? 0 : failures + 1
      guard failures >= 2 else { continue }
      failures = 0
      let mayTryAgain = state.withLock { state in
        leaveNames(&state)
        let now = Date()
        state.silences = state.silences.filter { now.timeIntervalSince($0) < Self.memory } + [now]
        return state.silences.count < Self.mostStarts
      }
      if mayTryAgain {
        apply()
      } else {
        state.withLock {
          $0.problems = ["Names are not blocked: they were not answered three times"]
        }
      }
    }
  }

  /// Brings the Mac into the state that the policy asks for.
  private func apply(at date: Date = Date()) {
    state.withLock { state in
      state.next = state.policy.nextChange(after: date)
      guard state.policy.isOn else {
        letGo(&state)
        return
      }
      let enforcement = state.policy.enforcement(at: date)
      var problems: [String] = []
      do {
        if enforcement.blocks.isEmpty { try Filter.clear() } else { try Filter.load(enforcement) }
      } catch {
        problems.append("\(error)")
        try? Filter.clear()
      }
      do {
        if enforcement.names.isEmpty, !state.policy.showsNames {
          leaveNames(&state)
        } else {
          try takeNames(&state)
        }
      } catch {
        problems.append("\(error)")
        leaveNames(&state)
      }
      if !enforcement.refused.isEmpty {
        problems.append("Not possible: \(enforcement.refused.count) rules")
      }
      state.problems = problems
    }
  }

  private func takeNames(_ state: inout State) throws {
    let settings = try state.names ?? SystemNames()
    let answering = try state.answering ?? NamesProcess()
    do {
      try answering.use(state.policy)
      // Nobody is sent to a resolver that has not answered yet.
      guard Resolver.answers(at: answering.port, within: 5) else { throw SystemNames.Refused() }
      if !settings.isAsking { try settings.ask(at: answering.port) }
    } catch {
      answering.stop()
      throw error
    }
    SystemNames.forget()
    (state.names, state.answering) = (settings, answering)
  }

  private func leaveNames(_ state: inout State) {
    state.names?.leave()
    state.names = nil
    state.answering?.stop()
    state.answering = nil
  }

  private func letGo(_ state: inout State) {
    leaveNames(&state)
    do { try Filter.clear() } catch { state.problems = ["\(error)"] }
  }

  /// Everything that has to be looked at again from time to time.
  package func tick(at date: Date, since start: Date) -> Step {
    if date.timeIntervalSince(start) > Self.healthy { store.forgetStarts() }
    if state.withLock({ $0.next.map { $0 <= date } ?? false }) { apply(at: date) }
    return state.withLock { state in
      guard let application = state.application,
        !FileManager.default.fileExists(atPath: application)
      else {
        state.missingSince = nil
        return .go
      }
      // An update takes the application away for a moment.
      let since = state.missingSince ?? date
      state.missingSince = since
      return date.timeIntervalSince(since) > Self.missing ? .remove : .go
    }
  }

  package func stop() { state.withLock { letGo(&$0) } }

  package func answer(_ request: GuardRequest) -> GuardReply {
    switch request {
    case .status: return .status(status)
    case .policy: return .policy(state.withLock { $0.policy })
    case .names: return .names(state.withLock { $0.answering?.takeHosts() ?? [:] })
    case .resolve: return .refused("Not for this one")
    case .turn(let isOn):
      return change { $0.isOn = isOn }
    case .apply(let policy):
      do { _ = try PacketFilter.text(policy.enforcement(at: Date())) } catch {
        return .refused("\(error)")
      }
      return change { $0 = policy }
    }
  }

  private func change(_ work: (inout Policy) -> Void) -> GuardReply {
    do {
      try state.withLock { state in
        var policy = state.policy
        work(&policy)
        try store.write(policy)
        state.policy = policy
        state.problems = []
      }
    } catch { return .refused("The rules cannot be kept: \(error)") }
    apply()
    return .status(status)
  }

  private var status: GuardStatus {
    let (policy, problems, hasNames) = state.withLock { ($0.policy, $0.problems, $0.names != nil) }
    var status = GuardStatus(version: Self.version, isOn: policy.isOn, problems: problems)
    guard policy.isOn else { return status }
    if !policy.enforcement(at: Date()).blocks.isEmpty { status.addresses = Filter.effect() }
    if hasNames { status.names = SystemNames.effect() }
    return status
  }
}

/// What the helper keeps on the disk, readable by the administrator only.
package struct PolicyStore: Sendable {
  private let folder: String

  package init(folder: String = GuardPlace.folder) { self.folder = folder }

  private var policy: String { "\(folder)/policy.json" }
  private var starts: String { "\(folder)/starts" }
  private var owner: String { "\(folder)/owner.json" }

  private struct Owner: Codable {
    let user: UInt32
    let application: String
  }

  /// `user` is the one that may give orders, and `application` what this belongs to.
  package func prepare(user: UInt32, application: String) throws {
    let rights: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
    try FileManager.default.createDirectory(
      atPath: folder, withIntermediateDirectories: true, attributes: rights)
    try FileManager.default.setAttributes(rights, ofItemAtPath: folder)
    try write(JSONEncoder().encode(Owner(user: user, application: application)), to: owner)
  }

  private var known: Owner? {
    (try? Data(contentsOf: URL(filePath: owner))).flatMap {
      try? JSONDecoder().decode(Owner.self, from: $0)
    }
  }
  package var user: UInt32? { known?.user }
  package var application: String? { known?.application }

  package func read() throws -> Policy {
    guard FileManager.default.fileExists(atPath: policy) else { return Policy(isOn: false) }
    return try JSONDecoder().decode(Policy.self, from: Data(contentsOf: URL(filePath: policy)))
  }

  package func write(_ policy: Policy) throws {
    try write(JSONEncoder().encode(policy), to: self.policy)
  }

  private func write(_ data: Data, to path: String) throws {
    try data.write(to: URL(filePath: path), options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
  }

  /// Counts the starts that nobody has called healthy yet.
  package func countStart() -> Int {
    let before = (try? String(contentsOfFile: starts, encoding: .utf8)).flatMap { Int($0) } ?? 0
    try? "\(before + 1)".write(toFile: starts, atomically: true, encoding: .utf8)
    return before
  }

  package func forgetStarts() { try? FileManager.default.removeItem(atPath: starts) }
  package func removeAll() throws {
    if FileManager.default.fileExists(atPath: folder) {
      try FileManager.default.removeItem(atPath: folder)
    }
  }
}
