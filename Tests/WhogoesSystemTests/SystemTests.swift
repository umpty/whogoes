import Foundation
import Testing
import WhogoesCore
import WhogoesSystem

struct SystemTests {
  private func socket(_ name: String, path: String?, starter: String? = nil, process: Int32 = 4)
    -> RawSocket
  {
    RawSocket(
      id: name, process: process, name: name, transport: .tcp, local: .init(address: nil, port: 1),
      remote: .init(address: Address("203.0.113.1"), port: 443), isListening: false, amount: nil,
      isOlder: false, origin: .init(path: path, starter: starter))
  }

  @Test func a_command_of_macos_is_signed_by_apple() {
    let found = Resolver().find(socket("curl", path: "/usr/bin/curl", starter: "/bin/zsh"))
    #expect(found.program.signer == .apple)
    #expect(found.program.name == "curl")
    #expect(found.via == "zsh")
  }

  @Test func a_copy_that_was_changed_is_signed_by_nobody() throws {
    let copy = FileManager.default.temporaryDirectory.appending(path: "curl-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: copy) }
    var bytes = try Data(contentsOf: URL(filePath: "/usr/bin/curl"))
    let place = bytes.count / 4
    bytes[place] ^= 0xff
    try bytes.write(to: copy)
    let program = Resolver().find(socket("curl", path: copy.path)).program
    #expect(program.signer == .nobody)
    #expect(program.id == "path:\(copy.path)")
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

  @Test func the_watcher_sees_something_of_this_mac() async throws {
    let watcher = Watcher()
    await watcher.start()
    let began = ContinuousClock.now
    var sight = Sight.starting
    while sight == .starting, ContinuousClock.now - began < .seconds(60) {
      sight = await watcher.take(at: Date()).sight
      try await Task.sleep(for: .milliseconds(200))
    }
    await watcher.stop()
    #expect(sight == .everything)
  }

  @Test func our_own_process_can_be_looked_up() {
    let own = ProcessInfo.processInfo.processIdentifier
    #expect(Processes.path(of: own) != nil)
    #expect(Processes.user(of: own) == getuid())
    #expect(Processes.path(of: 99_999_999) == nil)
    #expect(Processes.user(of: 99_999_999) == nil)
  }
}
