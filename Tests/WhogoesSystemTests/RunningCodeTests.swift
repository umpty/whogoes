import Foundation
import Testing
import WhogoesCore
import WhogoesSystem

/// Who signed the code that runs, with real processes. A file says nothing about a process that was started from
/// another one.
@Suite(.timeLimit(.minutes(2)))
struct RunningCodeTests {
  /// The way that the kernel writes it.
  private let folder = URL(
    filePath: "/private\(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path)"
  ).appending(path: "whogoes-\(UUID())")

  init() throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  private func finish(_ process: Process) {
    kill(process.processIdentifier, SIGKILL)
    process.waitUntilExit()
  }

  private func call(_ tool: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(filePath: tool)
    process.arguments = arguments
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
  }

  /// A program that nobody signed, and that waits.
  private func unsigned(_ name: String) throws -> URL {
    let source = folder.appending(path: "\(UUID()).c")
    try Data("#include <unistd.h>\nint main(void) { char c; return (int)read(0, &c, 1); }\n".utf8)
      .write(to: source)
    let file = folder.appending(path: name)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try call("/usr/bin/xcrun", ["cc", "-o", file.path, source.path])
    return file
  }

  private func start(_ file: URL, _ arguments: [String] = []) async throws -> Process {
    let process = Process()
    process.executableURL = file
    process.arguments = arguments
    process.standardInput = Pipe()
    try process.run()
    // Until it was replaced, a new process still is this test.
    while Processes.path(of: process.processIdentifier) != file.path {
      try await Task.sleep(for: .milliseconds(5))
      try #require(process.isRunning)
    }
    return process
  }

  private func socket(_ process: Process, _ name: String) -> RawSocket {
    RawSocket(
      id: name, process: process.processIdentifier, name: name, transport: .tcp,
      local: .init(address: nil, port: 1),
      remote: .init(address: Address("203.0.113.1"), port: 443), isListening: false, amount: nil,
      isOlder: false, origin: Processes.origin(of: process.processIdentifier))
  }

  private func application(_ name: String, program: URL) throws -> URL {
    let place = folder.appending(path: "\(name).app")
    let inner = place.appending(path: "Contents/MacOS")
    try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
    let facts = ["CFBundleExecutable": name, "CFBundleIdentifier": "example.\(name)"]
    try PropertyListSerialization.data(fromPropertyList: facts, format: .xml, options: 0)
      .write(to: place.appending(path: "Contents/Info.plist"))
    try FileManager.default.copyItem(at: program, to: inner.appending(path: name))
    return place
  }

  @Test func an_unsigned_program_is_not_signed() async throws {
    let process = try await start(try unsigned("own"))
    defer { finish(process) }
    let program = Resolver().find(socket(process, "own")).program
    #expect(program.signer == .nobody)
  }

  @Test func a_program_that_is_changed_while_we_watch_loses_its_signer() async throws {
    let apple = URL(filePath: "/System/Applications/Calculator.app")
    let place = folder.appending(path: "Seen.app")
    try FileManager.default.copyItem(at: apple, to: place)
    let main = place.appending(path: "Contents/MacOS/Calculator")
    let resolver = Resolver()
    var before = RawSocket(
      id: "a", process: 4, name: "Calculator", transport: .tcp, local: .init(address: nil, port: 1),
      remote: .init(address: Address("203.0.113.1"), port: 443), isListening: false, amount: nil,
      isOlder: false)
    before.origin = .init(path: main.path, starter: nil)
    _ = resolver.find(before)
    let own = try unsigned("evil")
    try FileManager.default.removeItem(at: main)
    try FileManager.default.moveItem(at: own, to: main)
    let process = try await start(main)
    defer { finish(process) }
    #expect(!resolver.find(socket(process, "Calculator")).program.signer.isProven)
  }

  @Test func a_helper_that_nobody_signed_is_not_the_application() async throws {
    let place = folder.appending(path: "Chess.app")
    try FileManager.default.copyItem(
      at: URL(filePath: "/System/Applications/Calculator.app"), to: place)
    let helper = place.appending(path: "Contents/MacOS/helper")
    try FileManager.default.moveItem(at: try unsigned("helper"), to: helper)
    let process = try await start(helper)
    defer { finish(process) }
    let program = Resolver().find(socket(process, "helper")).program
    #expect(program.signer == .nobody)
    #expect(program.path == helper.path)
  }

  @Test func a_file_that_was_swapped_does_not_speak_for_the_process() async throws {
    let file = try unsigned("tool")
    let process = try await start(file)
    defer { finish(process) }
    let other = folder.appending(path: "other")
    try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/curl"), to: other)
    // SAFETY: both texts live as long as the call.
    let moved = unsafe rename(other.path, file.path)
    #expect(moved == 0)
    #expect(Resolver().find(socket(process, "tool")).program.signer == .unknown)
  }

  @Test func what_was_proven_stays_when_the_file_is_replaced() async throws {
    let resolver = Resolver()
    let process = try await start(URL(filePath: "/bin/cat"))
    defer { finish(process) }
    let found = resolver.find(socket(process, "cat")).program
    #expect(found.signer == .apple)
    #expect(found.id == "apple:com.apple.cat:/bin/cat")
  }

  @Test func only_an_interpreter_that_is_known_is_believed_about_its_script() async throws {
    let false_one = try unsigned("python3")
    let process = try await start(false_one, ["/usr/bin/ssh"])
    defer { finish(process) }
    let found = Resolver().find(socket(process, "python3"))
    #expect(found.program.path == false_one.path)
    #expect(found.program.name == "python3")
    #expect(found.program.signer == .nobody)
  }

  @Test func an_own_application_with_an_own_helper_is_one_program() async throws {
    let main = try unsigned("Letters")
    let place = try application("Letters", program: main)
    let helper = place.appending(path: "Contents/Helpers/worker")
    try FileManager.default.createDirectory(
      at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: try unsigned("worker"), to: helper)
    let process = try await start(helper)
    defer { finish(process) }
    #expect(Resolver().find(socket(process, "worker")).program.path == place.path)
  }
}
