import Darwin
import Foundation
package import WhogoesCore

/// How the application and the helper talk: a length of four bytes, then JSON.
package enum GuardChannel {
  private static let most = 64 << 20

  package struct Failure: Error, CustomStringConvertible {
    package let description: String
  }

  static func send(_ value: some Encodable, over socket: Socket) throws {
    let data = try JSONEncoder().encode(value)
    guard data.count <= most else { throw Failure(description: "Too large") }
    let length = (0..<4).map { UInt8(truncatingIfNeeded: data.count >> (24 - 8 * $0)) }
    try socket.write(length + Array(data))
  }

  static func receive<Value: Decodable>(_ type: Value.Type, over socket: Socket, seconds: Double)
    throws -> Value
  {
    let end = ContinuousClock.now + .seconds(seconds)
    let length = try socket.readAll(4, before: end).reduce(0) { $0 << 8 | Int($1) }
    guard length <= most else { throw Failure(description: "Too large") }
    return try JSONDecoder().decode(type, from: Data(try socket.readAll(length, before: end)))
  }

  /// Asks the helper. Fails when there is none, or when it takes longer than `seconds`.
  package static func ask(
    _ request: GuardRequest, at path: String = GuardPlace.socket, within seconds: Double = 30
  ) throws -> GuardReply {
    guard let place = Socket.Place(path: path) else { throw Failure(description: "No place") }
    let socket = try Socket(AF_UNIX, SOCK_STREAM)
    socket.limit(seconds)
    try socket.connect(place)
    try send(request, over: socket)
    return try receive(GuardReply.self, over: socket, seconds: seconds)
  }

  /// Answers one after the other. Who asks is known from the kernel before a single byte is read, and only the user who
  /// installed the helper and the administrator are heard.
  package static func serve(
    at path: String = GuardPlace.socket, for user: UInt32,
    answer: @escaping @Sendable (GuardRequest) -> GuardReply
  ) throws {
    guard let place = Socket.Place(path: path) else { throw Failure(description: "No place") }
    // SAFETY: both calls read the text of the path and keep nothing.
    unsafe unlink(path)
    let door = try Socket(AF_UNIX, SOCK_STREAM)
    try door.bind(place)
    unsafe chmod(path, 0o666)
    try door.listen()
    Thread.detachNewThread {
      while true {
        guard let guest = try? door.accept() else {
          Thread.sleep(forTimeInterval: 0.1)
          continue
        }
        guard let who = guest.user, who == user || who == 0 else { continue }
        guest.limit(10)
        guard let request = try? receive(GuardRequest.self, over: guest, seconds: 10) else {
          try? send(GuardReply.refused("Not understood"), over: guest)
          continue
        }
        try? send(answer(request), over: guest)
      }
    }
  }
}
