import Foundation
import Testing
import WhogoesCore
import WhogoesSystem

struct SystemTests {
  /// As if the file at `path` was running.
  private func socket(_ name: String, path: String?, starter: String? = nil, process: Int32 = 4)
    -> RawSocket
  {
    let hash = path.flatMap { Signatures.hashes(of: $0).first }
    let code = RawSocket.Code(hash: hash, signer: hash == nil ? .nobody : .unknown)
    return RawSocket(
      id: name, process: process, name: name, transport: .tcp, local: .init(address: nil, port: 1),
      remote: .init(address: Address("203.0.113.1"), port: 443), isListening: false, amount: nil,
      isOlder: false, origin: .init(path: path, starter: starter, code: code))
  }

  @Test func a_command_of_macos_is_signed_by_apple() {
    let found = Resolver().find(socket("curl", path: "/usr/bin/curl", starter: "/bin/zsh"))
    #expect(found.program.signer == .apple)
    #expect(found.program.name == "curl")
    #expect(found.via == "zsh")
  }

  private func run(_ tool: String, _ arguments: String...) throws {
    let process = Process()
    process.executableURL = URL(filePath: tool)
    process.arguments = arguments
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
  }

  @Test func each_level_is_told_from_the_others() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "whogoes-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func copy(_ name: String) throws -> String {
      let file = folder.appending(path: name)
      try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/curl"), to: file)
      return file.path
    }
    func signer(_ path: String) -> Signer {
      Resolver().find(socket("curl", path: path)).program.signer
    }
    #expect(signer(try copy("whole")) == .apple)

    let own = try copy("own")
    try run("/usr/bin/codesign", "--force", "--sign", "-", own)
    #expect(signer(own) == .nobody)

    let bare = try copy("bare")
    try run("/usr/bin/codesign", "--remove-signature", bare)
    #expect(signer(bare) == .nobody)

    // Every architecture in the file has code around this place, so one of them is hurt.
    let changed = try copy("changed")
    var bytes = try Data(contentsOf: URL(filePath: changed))
    bytes[bytes.count / 4] ^= 0xff
    try bytes.write(to: URL(filePath: changed))
    #expect(signer(changed) == .broken)

    #expect(signer(folder.appending(path: "missing").path) == .unknown)
  }

  @Test func a_file_that_was_half_written_is_looked_at_again() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "whogoes-\(UUID())")
    defer { try? FileManager.default.removeItem(at: file) }
    let whole = try Data(contentsOf: URL(filePath: "/usr/bin/curl"))
    try whole.prefix(whole.count / 2).write(to: file)
    let resolver = Resolver()
    let now = Date()
    #expect(resolver.find(socket("curl", path: file.path), at: now).program.signer != .apple)
    let date = try file.resourceValues(forKeys: [.contentModificationDateKey])
      .contentModificationDate
    let handle = try FileHandle(forWritingTo: file)
    try handle.write(contentsOf: whole)
    try handle.close()
    try FileManager.default.setAttributes([.modificationDate: date ?? now], ofItemAtPath: file.path)
    #expect(resolver.find(socket("curl", path: file.path), at: now + 60).program.signer == .apple)
  }

  @Test func a_name_in_place_of_a_signature_proves_nothing() {
    var gone = socket("tool", path: "/usr/bin/curl")
    gone.origin = .init(path: "/usr/bin/curl", starter: nil, code: .init(hash: [1, 2, 3]))
    #expect(Resolver().find(gone).program.signer == .unknown)
    #expect(Resolver().find(gone).program.id == "unknown:/usr/bin/curl")
  }

  @Test func what_the_kernel_checked_counts_when_the_file_is_gone() {
    var gone = socket("tool", path: "/nowhere/versions/2.1.353")
    gone.origin = .init(
      path: "/nowhere/versions/2.1.353", starter: nil,
      code: .init(hash: [1], signer: .developer(team: "ABCDE12345", name: nil)))
    #expect(Resolver().find(gone).program.signer == .developer(team: "ABCDE12345", name: nil))
  }

  @Test func a_script_is_the_program_and_its_interpreter_is_the_way() {
    var python = socket("python3", path: "/usr/bin/python3")
    python.origin = .init(
      path: "/usr/bin/python3", starter: nil, script: "/opt/work/fetch.py",
      code: .init(signer: .apple))
    let found = Resolver().find(python)
    #expect(found.program.name == "fetch.py")
    #expect(found.program.path == "/opt/work/fetch.py")
    #expect(found.program.signer == .nobody)
    #expect(found.via == "python3")
  }

  @Test func a_script_is_found_in_a_real_process() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "whogoes-\(UUID()).sh")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data("read line\n".utf8).write(to: file)
    let process = Process()
    process.executableURL = URL(filePath: "/bin/bash")
    process.currentDirectoryURL = file.deletingLastPathComponent()
    process.arguments = ["--norc", file.lastPathComponent, "secret"]
    process.standardInput = Pipe()
    try process.run()
    defer { kill(process.processIdentifier, SIGKILL) }
    var origin = Processes.origin(of: process.processIdentifier)
    while origin.path != "/bin/bash" {
      try await Task.sleep(for: .milliseconds(10))
      origin = Processes.origin(of: process.processIdentifier)
    }
    #expect(origin.script == file.resolvingSymlinksInPath().path)
    #expect(origin.code.signer == .apple)
  }

  @Test func homebrew_is_a_place_with_a_receipt() throws {
    let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
      .appending(path: "whogoes-\(UUID())").path
    defer { try? FileManager.default.removeItem(atPath: home) }
    let folder = "\(home)/Cellar/tool/1.2"
    try FileManager.default.createDirectory(
      atPath: "\(folder)/bin", withIntermediateDirectories: true)
    #expect(!Resolver.isHomebrew("\(folder)/bin/tool", homes: [home]))
    try Data("{}".utf8).write(to: URL(filePath: "\(folder)/INSTALL_RECEIPT.json"))
    #expect(Resolver.isHomebrew("\(folder)/bin/tool", homes: [home]))
    #expect(!Resolver.isHomebrew("\(folder)/bin/tool"))
    #expect(!Resolver.isHomebrew("/tmp/Cellar/tool/1.2/bin/tool"))
  }

  @Test func a_file_that_is_gone_is_unknown() {
    let resolver = Resolver()
    #expect(resolver.find(socket("gone", path: "/nowhere/gone")).program.signer == .unknown)
    let program = resolver.find(socket("short", path: nil, process: 9)).program
    #expect(program.name == "short")
    #expect(program.path == nil)
  }

  @Test func what_was_known_of_a_process_stays_after_its_end() {
    let resolver = Resolver()
    _ = resolver.find(socket("curl", path: "/usr/bin/curl"))
    #expect(resolver.find(socket("curl", path: nil)).program.path == "/usr/bin/curl")
    #expect(resolver.find(socket("other", path: nil)).program.path == nil)
    resolver.keep(only: [])
    #expect(resolver.find(socket("curl", path: nil)).program.path == nil)
  }

  @Test func helpers_belong_to_the_outermost_application() {
    #expect(
      Resolver.application(of: "/Applications/A.app/Contents/Helpers/B.app/Contents/MacOS/B")
        == "/Applications/A.app")
    #expect(Resolver.application(of: "/Applications/A.app") == "/Applications/A.app")
    #expect(Resolver.application(of: "/usr/bin/curl") == nil)
  }

  /// Any of the undocumented parts can be gone in the next macOS. The rest has to go on, and to see all programs.
  @Test(arguments: [
    Undocumented(), Undocumented(statistics: false), Undocumented(responsible: false),
    Undocumented(signer: false),
    Undocumented(statistics: false, responsible: false, signer: false),
  ])
  func the_watcher_sees_this_mac_with_and_without_undocumented_parts(_ parts: Undocumented)
    async throws
  {
    let watcher = Watcher(using: parts)
    await watcher.start()
    let start = Date()
    let began = ContinuousClock.now
    var watched = await watcher.take(at: start)
    var step = 0.0
    while watched.sight != .everything || watched.open.isEmpty,
      ContinuousClock.now - began < .seconds(60)
    {
      try await Task.sleep(for: .milliseconds(200))
      step += 0.2
      watched = await watcher.take(at: start + step)
    }
    await watcher.stop()
    #expect(watched.sight == .everything)
    #expect(!watched.open.isEmpty)
  }

  @Test func a_process_is_known_without_the_undocumented_calls() throws {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/cat")
    process.standardInput = Pipe()
    try process.run()
    defer { kill(process.processIdentifier, SIGKILL) }
    let none = Undocumented(statistics: false, responsible: false, signer: false)
    var origin = Processes.origin(of: process.processIdentifier, using: none)
    while origin.path != "/bin/cat" {
      origin = Processes.origin(of: process.processIdentifier, using: none)
    }
    #expect(origin.code.hash == nil)
    // The parent, which is this test.
    #expect(origin.starter == Processes.path(of: ProcessInfo.processInfo.processIdentifier))
    var seen = socket("cat", path: nil, process: process.processIdentifier)
    seen.origin = origin
    #expect(Resolver(using: none).find(seen).program.signer == .apple)
    #expect(Processes.origin(of: process.processIdentifier).code.signer == .apple)
  }

  /// Each look starts a program and reads its pipe. Files that stay open would add up for as long as whogoes runs.
  @Test func looking_again_and_again_leaves_no_file_open() async throws {
    func open() -> Int { (0..<4096).count { fcntl($0, F_GETFD) != -1 } }
    let watcher = Watcher()
    await watcher.start()
    let start = Date()
    var counts: [Int] = []
    for round in 1...12 {
      // The clock that the watcher is told runs ahead, so every call is a new look.
      _ = await watcher.take(at: start + Double(round) * 6)
      try await Task.sleep(for: .milliseconds(700))
      counts.append(open())
    }
    await watcher.stop()
    #expect((counts.last ?? 0) - (counts.first ?? 0) <= 3, "\(counts)")
  }

  @Test func our_own_process_can_be_looked_up() {
    let own = ProcessInfo.processInfo.processIdentifier
    #expect(Processes.path(of: own) != nil)
    #expect(Processes.user(of: own) == getuid())
    #expect(Processes.path(of: 99_999_999) == nil)
    #expect(Processes.user(of: 99_999_999) == nil)
  }
}
