import Darwin
import Foundation
import WhogoesCore

/// Puts the helper into its place and takes it away again. Both need the administrator.
package enum Installer {
  private static let control = "/bin/launchctl"
  private static let service = "system/\(GuardPlace.label)"

  package struct Failure: Error, CustomStringConvertible {
    package let description: String
  }

  private static func needAdministrator() throws {
    guard getuid() == 0 else {
      throw Failure(description: "This needs the administrator: use sudo")
    }
  }

  package static func install(from source: String, user: UInt32, application: String) throws {
    try needAdministrator()
    try? stopService()
    let root: [FileAttributeKey: Any] = [
      .ownerAccountID: 0, .groupOwnerAccountID: 0, .posixPermissions: 0o755,
    ]
    let files = FileManager.default
    let folder = (GuardPlace.tool as NSString).deletingLastPathComponent
    try files.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: root)
    let fresh = "\(GuardPlace.tool).new"
    try? files.removeItem(atPath: fresh)
    try files.copyItem(atPath: source, toPath: fresh)
    try files.setAttributes(root, ofItemAtPath: fresh)
    // SAFETY: the call reads both texts and keeps nothing.
    guard unsafe rename(fresh, GuardPlace.tool) == 0 else { throw SystemError("rename") }
    let store = PolicyStore()
    try store.prepare(user: user, application: application)
    store.forgetStarts()
    let facts: [String: Any] = [
      "Label": GuardPlace.label, "ProgramArguments": [GuardPlace.tool, "run"], "RunAtLoad": true,
      "KeepAlive": ["SuccessfulExit": false], "ThrottleInterval": 5, "ProcessType": "Interactive",
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: facts, format: .xml, options: 0)
    try data.write(to: URL(filePath: GuardPlace.service), options: .atomic)
    try files.setAttributes(
      [.ownerAccountID: 0, .groupOwnerAccountID: 0, .posixPermissions: 0o644],
      ofItemAtPath: GuardPlace.service)
    let start = try Tool.run(control, ["bootstrap", "system", GuardPlace.service])
    guard start.status == 0 else { throw Failure(description: "macOS did not start the helper") }
  }

  private static func stopService() throws {
    _ = try Tool.run(control, ["bootout", service])
    for _ in 0..<50 {
      guard try Tool.run(control, ["print", service]).status == 0 else { return }
      Thread.sleep(forTimeInterval: 0.1)
    }
    throw Failure(description: "The helper does not stop")
  }

  /// Turns everything off without asking the helper, so that it works when that one hangs.
  package static func turnOff() throws {
    try needAdministrator()
    let store = PolicyStore()
    var policy = (try? store.read()) ?? Policy()
    policy.isOn = false
    if FileManager.default.fileExists(atPath: GuardPlace.folder) { try store.write(policy) }
    try stopService()
    try Filter.clear()
    if FileManager.default.fileExists(atPath: GuardPlace.service) {
      _ = try Tool.run(control, ["bootstrap", "system", GuardPlace.service])
    }
  }

  /// Removes everything, and says what is left when something is. `fromInside` is when the helper removes itself, and
  /// is stopped by the last step.
  package static func remove(fromInside: Bool = false) throws {
    try needAdministrator()
    if !fromInside { try stopService() }
    try Filter.clear()
    try PolicyStore().removeAll()
    for path in [
      GuardPlace.service, GuardPlace.tool, GuardPlace.socket, GuardPlace.names,
    ]
    where FileManager.default.fileExists(atPath: path) {
      try FileManager.default.removeItem(atPath: path)
    }
    if fromInside { _ = try Tool.run(control, ["bootout", service]) }
  }
}
