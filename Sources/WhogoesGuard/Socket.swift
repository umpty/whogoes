package import Darwin
import Foundation
package import WhogoesCore

package struct SystemError: Error, CustomStringConvertible {
  package let action: String
  package let code: Int32

  package init(_ action: String, code: Int32 = errno) {
    self.action = action
    self.code = code
  }

  package var description: String {
    // SAFETY: strerror gives a text that is copied at once.
    "\(action): \(unsafe String(cString: strerror(code)))"
  }
}

/// A socket that is closed when nobody has it any more. Everything unsafe about sockets is in here.
package final class Socket: Sendable {
  package let descriptor: Int32

  package init(_ family: Int32, _ kind: Int32) throws {
    descriptor = Darwin.socket(family, kind, 0)
    guard descriptor >= 0 else { throw SystemError("socket") }
    prepare()
  }

  private init(owning descriptor: Int32) {
    self.descriptor = descriptor
    prepare()
  }

  private func prepare() {
    _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
    set(SO_NOSIGPIPE, 1)
  }

  deinit { close(descriptor) }

  private func set(_ option: Int32, _ value: Int32) {
    var value = value
    // SAFETY: the size is that of the value.
    unsafe _ = setsockopt(
      descriptor, SOL_SOCKET, option, &value, socklen_t(MemoryLayout<Int32>.size))
  }

  package func reuse() { set(SO_REUSEADDR, 1) }

  /// How long a read or a write may wait.
  package func limit(_ seconds: Double) {
    var time = timeval(
      tv_sec: Int(seconds), tv_usec: Int32((seconds - seconds.rounded(.down)) * 1_000_000))
    for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
      // SAFETY: the size is that of the value.
      unsafe _ = setsockopt(
        descriptor, SOL_SOCKET, option, &time, socklen_t(MemoryLayout<timeval>.size))
    }
  }

  package func setBlocking(_ blocks: Bool) {
    let flags = fcntl(descriptor, F_GETFL)
    _ = fcntl(descriptor, F_SETFL, blocks ? flags & ~O_NONBLOCK : flags | O_NONBLOCK)
  }

  /// The bytes of a `sockaddr` for an address or a path.
  package struct Place: Sendable, Hashable {
    let bytes: [UInt8]

    package init(_ address: Address, port: UInt16) {
      let port = [UInt8(port >> 8), UInt8(truncatingIfNeeded: port)]
      func bytes(_ half: UInt64, _ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: half >> (56 - 8 * UInt64($0))) }
      }
      switch address.family {
      case .v4:
        self.bytes =
          [16, UInt8(AF_INET)] + port + bytes(address.high, 4) + [UInt8](repeating: 0, count: 8)
      case .v6:
        self.bytes =
          [28, UInt8(AF_INET6)] + port + [0, 0, 0, 0] + bytes(address.high, 8)
          + bytes(address.low, 8) + [0, 0, 0, 0]
      }
    }

    package init?(path: String) {
      let path = Array(path.utf8)
      guard path.count < 104 else { return nil }
      bytes = [UInt8(path.count + 3), UInt8(AF_UNIX)] + path + [0]
    }
  }

  private func use(_ place: Place, _ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
    // SAFETY: the bytes are those of a sockaddr with its length in front, and the call copies them.
    place.bytes.withUnsafeBytes { bytes in
      guard let start = bytes.baseAddress else { return -1 }
      return unsafe call(start.assumingMemoryBound(to: sockaddr.self), socklen_t(bytes.count))
    }
  }

  package func bind(_ place: Place) throws {
    guard unsafe use(place, { unsafe Darwin.bind(descriptor, $0, $1) }) == 0 else {
      throw SystemError("bind")
    }
  }

  package func connect(_ place: Place) throws {
    guard unsafe use(place, { unsafe Darwin.connect(descriptor, $0, $1) }) == 0 else {
      throw SystemError("connect")
    }
  }

  package func listen(_ waiting: Int32 = 16) throws {
    guard Darwin.listen(descriptor, waiting) == 0 else { throw SystemError("listen") }
  }

  package var port: UInt16 {
    var bytes = [UInt8](repeating: 0, count: 128)
    var length = socklen_t(bytes.count)
    // SAFETY: the length is that of the buffer.
    let code = bytes.withUnsafeMutableBytes { buffer in
      guard let start = buffer.baseAddress else { return Int32(-1) }
      return unsafe getsockname(
        descriptor, start.assumingMemoryBound(to: sockaddr.self), &length)
    }
    return code == 0 ? UInt16(bytes[2]) << 8 | UInt16(bytes[3]) : 0
  }

  package func accept() throws -> Socket {
    // SAFETY: the address of the other side is not asked for.
    let accepted = Darwin.accept(descriptor, nil, nil)
    guard accepted >= 0 else { throw SystemError("accept") }
    return Socket(owning: accepted)
  }

  /// Why a connection that was begun did not come about.
  package var pendingError: Int32 {
    var (value, size) = (Int32(0), socklen_t(MemoryLayout<Int32>.size))
    // SAFETY: the size is that of the value.
    unsafe _ = getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &value, &size)
    return value
  }

  /// Who is on the other side of a socket with a path.
  package var user: uid_t? {
    var (user, group) = (uid_t(), gid_t())
    // SAFETY: both are filled when the call succeeds.
    return unsafe getpeereid(descriptor, &user, &group) == 0 ? user : nil
  }

  /// Whether something can be read, or the other side is gone, within `seconds`.
  package static func wait(
    for sockets: [Socket], events: Int16 = Int16(POLLIN), seconds: Double
  ) -> [Bool] {
    var polls = sockets.map { pollfd(fd: $0.descriptor, events: events, revents: 0) }
    // SAFETY: the number is that of the array.
    let count = unsafe poll(&polls, nfds_t(polls.count), Int32(max(0, seconds) * 1000))
    return polls.map { count > 0 && $0.revents != 0 }
  }

  /// One datagram, or what is there of a stream. Empty at its end.
  package func read(_ most: Int) throws -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: most)
    // SAFETY: the number is that of the buffer.
    let count = unsafe recv(descriptor, &bytes, most, 0)
    guard count >= 0 else { throw SystemError("read") }
    return Array(bytes[..<count])
  }

  /// A datagram with the place it came from.
  package func receive() throws -> (bytes: [UInt8], from: Place) {
    var bytes = [UInt8](repeating: 0, count: DomainMessage.most)
    var place = [UInt8](repeating: 0, count: 128)
    var length = socklen_t(place.count)
    // SAFETY: the lengths are those of the buffers.
    let count = place.withUnsafeMutableBytes { buffer -> Int in
      guard let start = buffer.baseAddress else { return -1 }
      return unsafe recvfrom(
        descriptor, &bytes, DomainMessage.most, 0, start.assumingMemoryBound(to: sockaddr.self),
        &length)
    }
    guard count >= 0 else { throw SystemError("read") }
    return (Array(bytes[..<count]), Place(raw: Array(place[..<Int(length)])))
  }

  package func send(_ bytes: [UInt8], to place: Place) throws {
    let count = unsafe use(place) { address, length in
      unsafe Int32(sendto(descriptor, bytes, bytes.count, 0, address, length))
    }
    guard count == bytes.count else { throw SystemError("send") }
  }

  package func write(_ bytes: [UInt8]) throws {
    var sent = 0
    while sent < bytes.count {
      // SAFETY: the pointer and the number stay inside of the array.
      let count = bytes.withUnsafeBytes { buffer in
        unsafe Darwin.send(
          descriptor, buffer.baseAddress?.advanced(by: sent), bytes.count - sent, 0)
      }
      guard count > 0 else { throw SystemError("write") }
      sent += count
    }
  }

  /// Reads exactly `count` bytes before `end`, however slowly they come.
  package func readAll(_ count: Int, before end: ContinuousClock.Instant) throws -> [UInt8] {
    var bytes: [UInt8] = []
    while bytes.count < count {
      let left = ContinuousClock.now.duration(to: end) / .seconds(1)
      guard left > 0, Socket.wait(for: [self], seconds: left)[0] else {
        throw SystemError("read", code: ETIMEDOUT)
      }
      let part = try read(min(count - bytes.count, 1 << 20))
      guard !part.isEmpty else { throw SystemError("read", code: ECONNRESET) }
      bytes += part
    }
    return bytes
  }
}

extension Socket.Place {
  fileprivate init(raw: [UInt8]) { bytes = raw }
}
