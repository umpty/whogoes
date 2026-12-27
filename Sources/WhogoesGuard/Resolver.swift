import Darwin
import Foundation
import Synchronization
package import WhogoesCore

/// Answers questions for names on this Mac: it refuses what is blocked and passes everything else on to the resolvers
/// that the network gave.
package final class Resolver: Sendable {
  /// Names below this one exist only here, so whoever gets an answer to one asked us.
  package static let canary = "whogoes-check.internal"
  /// A new name each time, because macOS remembers what it was told about the last one.
  package static var freshCanary: String { "\(UInt32.random(in: 0 ... .max)).\(canary)" }
  package static let canaryAddress = Address(v4: 0xc000_0235)

  private static let discovery = "resolver.arpa"
  private static let mostWaiting = 256
  private static let mostStreams = 16
  private static let patience = 5.0
  private static let tryNext = 1.5
  private static let mostNames = 20_000

  private struct State {
    var names = Names()
    var servers: [Address] = []
    var hosts: [String: String] = [:]
    var streams = 0
    var isStopped = false
  }

  private struct Waiting {
    let question: DomainMessage
    let from: Socket.Place
    let began: ContinuousClock.Instant
    var socket: Socket
    var tries: Int
    var next: ContinuousClock.Instant
  }

  private let state = Mutex(State())
  private let datagrams: Socket
  private let streams: Socket
  package let port: UInt16
  private let serverPort: UInt16

  /// `serverPort` is another one only in tests.
  package init(port: UInt16 = 0, serverPort: UInt16 = 53) throws {
    let home = Address(v4: 0x7f00_0001)
    self.serverPort = serverPort
    datagrams = try Socket(AF_INET, SOCK_DGRAM)
    try datagrams.bind(Socket.Place(home, port: port))
    self.port = datagrams.port
    streams = try Socket(AF_INET, SOCK_STREAM)
    streams.reuse()
    try streams.bind(Socket.Place(home, port: self.port))
    try streams.listen()
    datagrams.setBlocking(false)
    streams.setBlocking(false)
    Thread.detachNewThread { [weak self] in Self.serve { self } }
  }

  package func use(_ names: Names) { state.withLock { $0.names = names } }
  package func use(servers: [Address]) { state.withLock { $0.servers = servers } }
  package func stop() { state.withLock { $0.isStopped = true } }

  /// Hands over the names that were learned since the last call, by their address.
  package func takeHosts() -> [String: String] {
    state.withLock { state in
      defer { state.hosts = [:] }
      return state.hosts
    }
  }

  /// One thread for all datagrams, so nothing waits for something else.
  private static func serve(_ find: () -> Resolver?) {
    var waiting: [Waiting] = []
    while let resolver = find(), !resolver.state.withLock({ $0.isStopped }) {
      let sockets = [resolver.datagrams, resolver.streams] + waiting.map(\.socket)
      let ready = Socket.wait(for: sockets, seconds: 0.25)
      for place in waiting.indices.reversed() where ready[place + 2] {
        if resolver.finish(waiting[place]) { waiting.remove(at: place) }
      }
      resolver.moveOn(&waiting)
      if ready[0] {
        // Some at a time, so that a flood of questions does not keep the answers out.
        for _ in 0..<64 {
          guard let (bytes, from) = try? resolver.datagrams.receive() else { break }
          resolver.take(bytes, from, &waiting)
        }
      }
      if ready[1], let stream = try? resolver.streams.accept() { resolver.serve(stream) }
    }
  }

  private func take(_ bytes: [UInt8], _ from: Socket.Place, _ waiting: inout [Waiting]) {
    guard let question = DomainMessage(bytes), !question.isAnswer else { return }
    if let answer = own(question) {
      try? datagrams.send(answer, to: from)
      return
    }
    let now = ContinuousClock.now
    guard waiting.count < Self.mostWaiting, let socket = ask(question, try: 0) else {
      try? datagrams.send(question.refused(.failed), to: from)
      return
    }
    waiting.append(
      Waiting(
        question: question, from: from, began: now, socket: socket, tries: 1,
        next: now + .seconds(Self.tryNext)))
  }

  /// What is answered here: refused names and our own.
  private func own(_ question: DomainMessage) -> [UInt8]? {
    guard let name = question.name else { return nil }
    // macOS asks here whether the resolver also speaks an encrypted DNS, and goes there from then on. What the network
    // answers is about another machine, and RFC 9462 forbids to pass it on.
    if name.description == Self.discovery || name.description.hasSuffix(".\(Self.discovery)") {
      return question.refused(.missing)
    }
    if name.description.hasSuffix(Self.canary) {
      return question.answered(with: Self.canaryAddress)
    }
    return state.withLock { $0.names.blocks(name) } ? question.refused(.missing) : nil
  }

  /// A new socket for each question gives each its own port, which a stranger would have to guess.
  private func ask(_ question: DomainMessage, try number: Int) -> Socket? {
    let servers = state.withLock { $0.servers }
    guard !servers.isEmpty else { return nil }
    for step in 0..<servers.count {
      let server = servers[(number + step) % servers.count]
      let family = server.family == .v4 ? AF_INET : AF_INET6
      guard let socket = try? Socket(family, SOCK_DGRAM),
        (try? socket.connect(Socket.Place(server, port: serverPort))) != nil,
        (try? socket.write(question.bytes)) != nil
      else { continue }
      socket.setBlocking(false)
      return socket
    }
    return nil
  }

  /// Returns whether the question is answered.
  private func finish(_ waiting: Waiting) -> Bool {
    guard let bytes = try? waiting.socket.read(DomainMessage.most),
      let answer = DomainMessage(bytes), answer.answers(waiting.question)
    else { return false }
    try? datagrams.send(checked(answer, waiting.question), to: waiting.from)
    return true
  }

  private func moveOn(_ waiting: inout [Waiting]) {
    let now = ContinuousClock.now
    for place in waiting.indices.reversed() where now >= waiting[place].next {
      let old = waiting[place]
      if now - old.began > .seconds(Self.patience) {
        try? datagrams.send(old.question.refused(.failed), to: old.from)
        waiting.remove(at: place)
      } else {
        if let socket = ask(old.question, try: old.tries) { waiting[place].socket = socket }
        waiting[place].tries += 1
        waiting[place].next = now + .seconds(Self.tryNext)
      }
    }
  }

  /// A name can stand for another one that is blocked. A rule that allows the first one counts more.
  private func checked(_ answer: DomainMessage, _ question: DomainMessage) -> [UInt8] {
    let found = answer.answers
    guard let name = question.name else { return answer.bytes }
    let isBlocked = state.withLock { state in
      if state.names.rule(for: name) != .allow, found.aliases.contains(where: state.names.blocks) {
        return true
      }
      if state.hosts.count > Self.mostNames { state.hosts = [:] }
      for address in found.addresses { state.hosts[address.description] = name.description }
      return false
    }
    return isBlocked ? question.refused(.missing) : answer.bytes
  }

  /// Long answers come over a stream. There are few, so each has a thread for a moment.
  private func serve(_ stream: Socket) {
    let isFree = state.withLock { state in
      guard state.streams < Self.mostStreams else { return false }
      state.streams += 1
      return true
    }
    guard isFree else { return }
    Thread.detachNewThread { [weak self] in
      stream.setBlocking(true)
      stream.limit(Self.patience)
      while let self, (try? answer(stream)) == true {}
      self?.state.withLock { $0.streams -= 1 }
    }
  }

  private func answer(_ stream: Socket) throws -> Bool {
    guard let question = try Self.message(from: stream), !question.isAnswer else { return false }
    try stream.write(Self.framed(own(question) ?? ask(byStream: question)))
    return true
  }

  private func ask(byStream question: DomainMessage) -> [UInt8] {
    for server in state.withLock({ $0.servers }) {
      guard let socket = try? Socket(server.family == .v4 ? AF_INET : AF_INET6, SOCK_STREAM) else {
        continue
      }
      socket.limit(Self.patience)
      guard (try? socket.connect(Socket.Place(server, port: serverPort))) != nil,
        (try? socket.write(Self.framed(question.bytes))) != nil,
        let answer = try? Self.message(from: socket), answer.answers(question)
      else { continue }
      return checked(answer, question)
    }
    return question.refused(.failed)
  }

  private static func framed(_ bytes: [UInt8]) -> [UInt8] {
    [UInt8(bytes.count >> 8), UInt8(truncatingIfNeeded: bytes.count)] + bytes
  }

  private static func message(from stream: Socket) throws -> DomainMessage? {
    let end = ContinuousClock.now + .seconds(patience)
    let length = try stream.readAll(2, before: end)
    return DomainMessage(
      try stream.readAll(Int(length[0]) << 8 | Int(length[1]), before: end))
  }

  /// Asks the resolver at `port` for the canary, as anybody would.
  package static func answers(at port: UInt16, within seconds: Double) -> Bool {
    guard
      let question = DomainMessage.question(for: freshCanary, identifier: .random(in: 0 ... .max)),
      let socket = try? Socket(AF_INET, SOCK_DGRAM),
      (try? socket.connect(Socket.Place(Address(v4: 0x7f00_0001), port: port))) != nil,
      (try? socket.write(question.bytes)) != nil,
      Socket.wait(for: [socket], seconds: seconds)[0],
      let bytes = try? socket.read(DomainMessage.most), let answer = DomainMessage(bytes)
    else { return false }
    return answer.answers(question) && answer.answers.addresses == [canaryAddress]
  }
}
