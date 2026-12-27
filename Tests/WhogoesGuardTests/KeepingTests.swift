import Darwin
import Foundation
import Synchronization
import Testing
import WhogoesCore
import WhogoesGuard

struct KeepingTests {
  /// Short, because the path of a socket has at most 103 characters.
  private let folder = "/tmp/whogoes-\(UInt32.random(in: 0 ... .max))"

  private func policy() throws -> Policy {
    Policy(
      rules: [Rule(target: try #require(Target("203.0.113.0/24")))], list: "ads.example.com",
      showsNames: true)
  }

  @Test func what_was_kept_is_read_back_and_only_for_its_owner() throws {
    let store = PolicyStore(folder: folder)
    defer { try? store.removeAll() }
    #expect(try store.read() == Policy(isOn: false))
    try store.prepare(user: 501, application: "/Applications/whogoes.app")
    let policy = try policy()
    try store.write(policy)
    #expect(try store.read() == policy)
    #expect(store.user == 501)
    #expect(store.application == "/Applications/whogoes.app")
    let rights = try FileManager.default.attributesOfItem(atPath: "\(folder)/policy.json")
    #expect(rights[.posixPermissions] as? Int == 0o600)
    try store.removeAll()
    #expect(!FileManager.default.fileExists(atPath: folder))
    try store.removeAll()
  }

  @Test func rules_that_cannot_be_read_turn_nothing_on() throws {
    let store = PolicyStore(folder: folder)
    defer { try? store.removeAll() }
    try store.prepare(user: 501, application: "/")
    try Data("{\"isOn\":true".utf8).write(to: URL(filePath: "\(folder)/policy.json"))
    let keeper = Keeper(store: store)
    guard case .policy(let policy) = keeper.answer(.policy) else {
      Issue.record("no policy")
      return
    }
    #expect(!policy.isOn)
  }

  @Test func a_helper_that_keeps_failing_gives_up() throws {
    let store = PolicyStore(folder: folder)
    defer { try? store.removeAll() }
    try store.prepare(user: 501, application: "/")
    try store.write(try policy())
    var states: [Bool] = []
    for _ in 0..<4 {
      guard case .policy(let policy) = Keeper(store: store).answer(.policy) else { continue }
      states.append(policy.isOn)
    }
    #expect(states == [true, true, true, false])
    // It stays off, and does not try again by itself.
    #expect(try store.read().isOn == false)
  }

  @Test func the_channel_carries_questions_and_answers() throws {
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: folder) }
    let path = "\(folder)/s"
    let policy = try policy()
    try GuardChannel.serve(at: path, for: getuid()) { request in
      if case .apply(let sent) = request { .policy(sent) } else { .refused("no") }
    }
    #expect(try GuardChannel.ask(.apply(policy), at: path) == .policy(policy))
    #expect(try GuardChannel.ask(.status, at: path) == .refused("no"))
  }

  @Test func a_stranger_gets_nothing() throws {
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: folder) }
    let path = "\(folder)/s"
    let count = Asked()
    try GuardChannel.serve(at: path, for: getuid() + 1) { _ in
      count.add()
      return .refused("no")
    }
    #expect(throws: (any Error).self) { try GuardChannel.ask(.status, at: path, within: 5) }
    #expect(count.number == 0)
  }

  @Test func a_guest_that_says_nothing_does_not_keep_others_out_for_ever() throws {
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: folder) }
    let path = "\(folder)/s"
    try GuardChannel.serve(at: path, for: getuid()) { _ in .refused("heard") }
    let silent = try Socket(AF_UNIX, SOCK_STREAM)
    try silent.connect(try #require(Socket.Place(path: path)))
    #expect(try GuardChannel.ask(.status, at: path, within: 40) == .refused("heard"))
  }
}

private final class Asked: Sendable {
  private let count = Mutex(0)
  var number: Int { count.withLock { $0 } }
  func add() { count.withLock { $0 += 1 } }
}
