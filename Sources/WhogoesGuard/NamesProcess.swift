import Darwin
import Foundation
import Synchronization
import WhogoesCore

/// The part of the helper that answers names, in a process of its own. It can be ended at any moment without anything
/// of the rest noticing.
package final class NamesProcess: Sendable {
  private let process = Process()
  package let port: UInt16

  /// Starts it and waits until it can be asked.
  init() throws {
    process.executableURL = URL(filePath: Bundle.main.executablePath ?? CommandLine.arguments[0])
    process.arguments = ["resolve"]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    let end = ContinuousClock.now + .seconds(10)
    while ContinuousClock.now < end {
      if case .port(let found) = try? GuardChannel.ask(.status, at: GuardPlace.names, within: 2) {
        port = found
        return
      }
      Thread.sleep(forTimeInterval: 0.05)
    }
    port = 0
    stop()
    throw SystemNames.Refused()
  }

  func use(_ policy: Policy) throws {
    guard case .port = try GuardChannel.ask(.resolve(policy), at: GuardPlace.names, within: 6)
    else { throw SystemNames.Refused() }
  }

  func takeHosts() -> [String: String] {
    guard case .names(let hosts) = try? GuardChannel.ask(.names, at: GuardPlace.names, within: 2)
    else { return [:] }
    return hosts
  }

  func stop() {
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    process.waitUntilExit()
  }

  /// What the process does: it answers until the helper that started it is gone. It follows the resolvers of the network
  /// by itself, so that a change of network needs nobody else.
  package static func answer() throws {
    let resolver = try Resolver()
    let network = try SystemNames()
    let policy = Mutex(Policy(isOn: false))
    try GuardChannel.serve(at: GuardPlace.names, for: 0) { request in
      switch request {
      case .resolve(let wanted):
        policy.withLock { $0 = wanted }
        resolver.use(wanted.enforcement(at: Date()).names)
        return .port(resolver.port)
      case .names: return .names(resolver.takeHosts())
      case .status: return .port(resolver.port)
      default: return .refused("Not for this one")
      }
    }
    let parent = getppid()
    while getppid() == parent {
      resolver.use(servers: network.servers)
      Thread.sleep(forTimeInterval: 0.5)
    }
    // SAFETY: the call reads the text and keeps nothing.
    unsafe unlink(GuardPlace.names)
  }
}
