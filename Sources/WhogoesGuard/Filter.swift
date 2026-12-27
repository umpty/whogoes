import Darwin
import Foundation
package import WhogoesCore

/// The packet filter of macOS. Our rules have a place of their own that the main rules call already, so nobody else's
/// rules are touched, and after a restart of the Mac nothing of them is left.
package enum Filter {
  private static let tool = "/sbin/pfctl"
  private static let token = "/var/run/io.github.umpty.whogoes.pf"

  package struct Refused: Error, CustomStringConvertible {
    package let description: String
  }

  /// Loads the rules when all of them can be read, and otherwise changes nothing.
  package static func load(_ enforcement: Enforcement) throws {
    let text = try PacketFilter.text(enforcement)
    let check = try Tool.run(tool, ["-n", "-a", GuardPlace.anchor, "-f", "-"], input: text)
    guard check.status == 0 else {
      throw Refused(description: "The packet filter refused the rules")
    }
    try turnOn()
    let load = try Tool.run(tool, ["-a", GuardPlace.anchor, "-f", "-"], input: text)
    guard load.status == 0 else { throw Refused(description: "The packet filter took no rules") }
  }

  /// The filter counts who needs it. Ours is one of them, and it goes on for others when we leave.
  private static func turnOn() throws {
    if let known = try? String(contentsOfFile: token, encoding: .utf8), isHeld(known) { return }
    let result = try Tool.run(tool, ["-E"])
    guard let line = result.output.split(separator: "\n").first(where: { $0.hasPrefix("Token") }),
      let number = line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces)
    else { throw Refused(description: "The packet filter cannot be switched on") }
    try number.write(toFile: token, atomically: true, encoding: .utf8)
  }

  private static func isHeld(_ number: String) -> Bool {
    let references = try? Tool.run(tool, ["-s", "References"])
    return !number.isEmpty && references?.output.contains(number) == true
  }

  /// Takes everything of ours out. Works also when nothing is there.
  package static func clear() throws {
    let flush = try Tool.run(tool, ["-a", GuardPlace.anchor, "-F", "all"])
    if let number = try? String(contentsOfFile: token, encoding: .utf8) {
      _ = try Tool.run(tool, ["-X", number])
      try FileManager.default.removeItem(atPath: token)
    }
    let left = try Tool.run(tool, ["-a", GuardPlace.anchor, "-s", "rules"])
    guard flush.status == 0, !left.output.contains("block") else {
      throw Refused(description: "The packet filter kept its rules")
    }
  }

  /// Tries to reach the address that is always blocked. Its end comes at once when the filter works.
  package static func effect() -> GuardStatus.Effect {
    guard let socket = try? Socket(AF_INET, SOCK_STREAM) else { return .unknown }
    socket.setBlocking(false)
    let canary = PacketFilter.canary
    do {
      try socket.connect(Socket.Place(canary.address, port: canary.port))
      return .fails
    } catch let error as SystemError {
      switch error.code {
      case ECONNREFUSED, ECONNRESET: return .works
      case ENETUNREACH, EHOSTUNREACH, ENETDOWN: return .unknown
      case EINPROGRESS: break
      default: return .unknown
      }
    } catch { return .unknown }
    guard Socket.wait(for: [socket], events: Int16(POLLOUT), seconds: 2)[0] else { return .fails }
    switch socket.pendingError {
    case ECONNREFUSED, ECONNRESET: return .works
    case ENETUNREACH, EHOSTUNREACH, ENETDOWN: return .unknown
    default: return .fails
    }
  }
}
