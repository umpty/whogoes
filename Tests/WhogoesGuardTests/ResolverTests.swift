import Darwin
import Foundation
import Synchronization
import Testing
import WhogoesCore
import WhogoesGuard

/// A resolver of the network, on this Mac, that answers what a test wants.
private final class Server: Sendable {
  let port: UInt16
  let asked = Mutex(0)
  private let socket: Socket
  private let isStopped = Mutex(false)

  init(_ answer: @escaping @Sendable (DomainMessage) -> [[UInt8]]) throws {
    socket = try Socket(AF_INET, SOCK_DGRAM)
    try socket.bind(Socket.Place(Address(v4: 0x7f00_0001), port: 0))
    port = socket.port
    Thread.detachNewThread { [weak self] in
      while let self, !isStopped.withLock({ $0 }) {
        guard Socket.wait(for: [socket], seconds: 0.1)[0],
          let (bytes, from) = try? socket.receive(),
          let question = DomainMessage(bytes)
        else { continue }
        asked.withLock { $0 += 1 }
        for bytes in answer(question) { try? socket.send(bytes, to: from) }
      }
    }
  }

  func stop() { isStopped.withLock { $0 = true } }
}

struct ResolverTests {
  private static let home = Address(v4: 0x7f00_0001)
  private static let found = Address(v4: 0xcb00_7109)

  private func ask(_ name: String, at port: UInt16, within seconds: Double = 8) throws
    -> DomainMessage?
  {
    let question = try #require(DomainMessage.question(for: name, identifier: 77))
    let socket = try Socket(AF_INET, SOCK_DGRAM)
    try socket.connect(Socket.Place(Self.home, port: port))
    try socket.write(question.bytes)
    guard Socket.wait(for: [socket], seconds: seconds)[0] else { return nil }
    let answer = try #require(DomainMessage(try socket.read(4096)))
    #expect(answer.answers(question))
    return answer
  }

  private func resolver(_ server: Server, _ rules: [Rule] = [], list: String = "") throws
    -> Resolver
  {
    let resolver = try Resolver(serverPort: server.port)
    resolver.use(servers: [Self.home])
    resolver.use(Names(rules: rules, list: Blocklist(list)))
    return resolver
  }

  private func rule(_ action: Rule.Action, _ name: String) throws -> Rule {
    Rule(action: action, target: try #require(Target(name)))
  }

  @Test func passes_on_what_is_not_blocked_and_learns_the_name() throws {
    let server = try Server { [$0.answered(with: Self.found)] }
    let resolver = try resolver(server, [try rule(.block, "ads.example.com")])
    defer {
      server.stop()
      resolver.stop()
    }
    #expect(try ask("www.example.com", at: resolver.port)?.answers.addresses == [Self.found])
    #expect(resolver.takeHosts() == [Self.found.description: "www.example.com"])
    #expect(resolver.takeHosts().isEmpty)
  }

  @Test func a_blocked_name_never_leaves_this_mac() throws {
    let server = try Server { [$0.answered(with: Self.found)] }
    let resolver = try resolver(server, [try rule(.block, "example.com")], list: "ads.example.net")
    defer {
      server.stop()
      resolver.stop()
    }
    for name in ["example.com", "a.b.example.com", "x.ads.example.net"] {
      let answer = try #require(try ask(name, at: resolver.port))
      #expect(answer.answers.addresses.isEmpty)
      #expect(answer.bytes[3] & 0x0f == 3)
    }
    #expect(server.asked.withLock { $0 } == 0)
  }

  /// Passed on, the answer sends macOS to encrypted resolvers past this one, and names are not found any more.
  @Test func the_question_for_an_encrypted_resolver_stays_here() throws {
    let server = try Server { [$0.answered(with: Self.found)] }
    let resolver = try resolver(server)
    defer {
      server.stop()
      resolver.stop()
    }
    for name in ["_dns.resolver.arpa", "resolver.arpa"] {
      let answer = try #require(try ask(name, at: resolver.port))
      #expect(answer.answers.addresses.isEmpty)
      #expect(answer.bytes[3] & 0x0f == 3)
    }
    #expect(server.asked.withLock { $0 } == 0)
  }

  @Test func a_name_that_stands_for_a_blocked_one_is_blocked() throws {
    // `www.example.com` stands for `ads.example.net`, written out in full.
    let alias: @Sendable (DomainMessage) -> [[UInt8]] = { question in
      var bytes = question.answered(with: Self.found)
      bytes[7] = 2
      let name =
        [3] + Array("ads".utf8) + [7] + Array("example".utf8) + [3] + Array("net".utf8) + [0]
      return [bytes + [0xc0, 12, 0, 5, 0, 1, 0, 0, 0, 9, 0, UInt8(name.count)] + name]
    }
    let server = try Server(alias)
    let blocking = try resolver(server, [try rule(.block, "example.net")])
    let allowing = try resolver(
      server, [try rule(.block, "example.net"), try rule(.allow, "www.example.com")])
    defer {
      server.stop()
      blocking.stop()
      allowing.stop()
    }
    #expect(try ask("www.example.com", at: blocking.port)?.answers.addresses == [])
    #expect(try ask("www.example.com", at: allowing.port)?.answers.addresses == [Self.found])
  }

  @Test func an_answer_to_another_question_is_not_believed() throws {
    let server = try Server { question in
      let other = DomainMessage.question(for: "other.example.com", identifier: question.identifier)
      let wrong = DomainMessage.question(
        for: "www.example.com", identifier: question.identifier &+ 1)
      return [
        other?.answered(with: Address(v4: 1)) ?? [], wrong?.answered(with: Address(v4: 1)) ?? [],
        [1, 2, 3], question.answered(with: Self.found),
      ]
    }
    let resolver = try resolver(server)
    defer {
      server.stop()
      resolver.stop()
    }
    #expect(try ask("www.example.com", at: resolver.port)?.answers.addresses == [Self.found])
  }

  @Test func says_that_it_failed_when_nobody_answers() throws {
    let server = try Server { _ in [] }
    let resolver = try resolver(server)
    defer {
      server.stop()
      resolver.stop()
    }
    let answer = try #require(try ask("www.example.com", at: resolver.port, within: 30))
    #expect(answer.bytes[3] & 0x0f == 2)
    #expect(server.asked.withLock { $0 } > 1)
    resolver.use(servers: [])
    #expect(try ask("www.example.com", at: resolver.port)?.bytes[3] == 0x82)
  }

  @Test func a_flood_of_unanswered_questions_leaves_blocked_names_and_the_check_working() throws {
    let server = try Server { _ in [] }
    let resolver = try resolver(server, [try rule(.block, "example.net")])
    defer {
      server.stop()
      resolver.stop()
    }
    let socket = try Socket(AF_INET, SOCK_DGRAM)
    try socket.connect(Socket.Place(Self.home, port: resolver.port))
    for number in 0..<2000 {
      let question = DomainMessage.question(for: "a\(number).example.com", identifier: 1)
      try? socket.write(question?.bytes ?? [])
    }
    #expect(Resolver.answers(at: resolver.port, within: 20))
    #expect(try ask("example.net", at: resolver.port, within: 20)?.answers.addresses == [])
  }

  @Test func the_check_notices_a_resolver_that_is_gone() throws {
    let server = try Server { _ in [] }
    defer { server.stop() }
    let resolver = try resolver(server)
    #expect(Resolver.answers(at: resolver.port, within: 20))
    #expect(!Resolver.answers(at: server.port, within: 0.5))
    resolver.stop()
  }
}
