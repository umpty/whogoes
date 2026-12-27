import Darwin
import Foundation

/// Runs a program of macOS with its full path, and never through a shell.
enum Tool {
  struct Result {
    let status: Int32
    let output: String
  }

  static func run(
    _ path: String, _ arguments: [String], input: String? = nil, patience: Double = 20
  )
    throws -> Result
  {
    let process = Process()
    process.executableURL = URL(filePath: path)
    process.arguments = arguments
    process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    // Files, because a pipe that nobody reads stops the program that writes.
    let owner: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: owner)
    defer { try? FileManager.default.removeItem(at: folder) }
    let (source, target) = (folder.appending(path: "in"), folder.appending(path: "out"))
    try Data((input ?? "").utf8).write(to: source)
    try Data().write(to: target)
    let output = try FileHandle(forWritingTo: target)
    process.standardInput = try FileHandle(forReadingFrom: source)
    process.standardOutput = output
    process.standardError = output
    let ended = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in ended.signal() }
    try process.run()
    if ended.wait(timeout: .now() + patience) == .timedOut {
      kill(process.processIdentifier, SIGKILL)
      ended.wait()
      throw SystemError(path, code: ETIMEDOUT)
    }
    return Result(
      status: process.terminationStatus,
      output: String(decoding: try Data(contentsOf: target), as: UTF8.self))
  }
}
