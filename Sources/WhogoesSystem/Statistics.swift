import Darwin
import Foundation
import Synchronization
import WhogoesCore

/// The sockets of the programs of this user, from the part of macOS that Activity Monitor and nettop use. A new one is
/// told at once, so a connection that lasts a moment is seen too.
///
/// The framework has no headers. When something of it is missing, `init` fails and nettop tells about all programs.
///
/// SAFETY: what is unsafe in it stays in it: the functions of the framework, and the manager, which is used on one queue.
@safe
final class Statistics: Sendable {
  enum Event: Sendable {
    case all([RawSocket])
    case changed(RawSocket)
    case closed(RawSocket)
  }

  // SAFETY: the types are those that the framework uses on macOS 15, 26 and 27. The live tests check each of them by
  // comparing the amounts with what a program transferred.
  private typealias Source = UnsafeMutableRawPointer
  private typealias Update = @convention(block) (CFDictionary) -> Void
  private typealias Create =
    @convention(c) (CFAllocator?, DispatchQueue, @escaping @convention(block) (Source) -> Void) ->
    Source?
  private typealias Add = @convention(c) (Source, UInt64, UInt64) -> Int32
  private typealias SetUpdate = @convention(c) (Source, @escaping Update) -> Void
  private typealias SetRemoved =
    @convention(c) (Source, @escaping @convention(block) () -> Void) -> Void
  private typealias Ask = @convention(c) (Source) -> Int32
  private typealias AskAll =
    @convention(c) (Source, @escaping @convention(block) () -> Void) -> Void

  @unsafe private struct Functions {
    let create: Create
    let addTCP: Add
    let addUDP: Add
    let setDescription: SetUpdate
    let setCounts: SetUpdate
    let setRemoved: SetRemoved
    let ask: Ask
    let askAll: AskAll

    init?() {
      let path = "/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics"
      // SAFETY: the library is never closed, so its functions stay.
      guard let library = unsafe dlopen(path, RTLD_LAZY) else { return nil }
      func find<Function>(_ name: String, _ type: Function.Type) -> Function? {
        // SAFETY: see the types above.
        unsafe dlsym(library, name).map { unsafe unsafeBitCast($0, to: type) }
      }
      guard let create = unsafe find("NStatManagerCreate", Create.self),
        let addTCP = unsafe find("NStatManagerAddAllTCPWithFilter", Add.self),
        let addUDP = unsafe find("NStatManagerAddAllUDPWithFilter", Add.self),
        let setDescription = unsafe find("NStatSourceSetDescriptionBlock", SetUpdate.self),
        let setCounts = unsafe find("NStatSourceSetCountsBlock", SetUpdate.self),
        let setRemoved = unsafe find("NStatSourceSetRemovedBlock", SetRemoved.self),
        let ask = unsafe find("NStatSourceQueryDescription", Ask.self),
        let askAll = unsafe find("NStatManagerQueryAllSourcesUpdate", AskAll.self)
      else { return nil }
      unsafe self.create = create
      unsafe self.addTCP = addTCP
      unsafe self.addUDP = addUDP
      unsafe self.setDescription = setDescription
      unsafe self.setCounts = setCounts
      unsafe self.setRemoved = setRemoved
      unsafe self.ask = ask
      unsafe self.askAll = askAll
    }
  }

  private struct State {
    var sockets: [UInt64: RawSocket] = [:]
    var next: UInt64 = 0
    /// Until the first answer about all sockets, each one is older than we are.
    var isStarting = true
  }

  private let queue = DispatchQueue(
    label: "io.github.umpty.whogoes.statistics",
    // Without it the dictionaries of the framework stay until the queue rests, and that can take forever.
    autoreleaseFrequency: .workItem)
  private let functions: Functions
  // SAFETY: written once in `init`, and used on `queue` only.
  private nonisolated(unsafe) var manager: Source?
  private let state = Mutex(State())
  private let tell: @Sendable (Event) -> Void

  private let parts: Undocumented

  init?(using parts: Undocumented = Undocumented(), tell: @escaping @Sendable (Event) -> Void) {
    guard let functions = unsafe Functions() else { return nil }
    unsafe self.functions = functions
    self.tell = tell
    self.parts = parts
    let created = unsafe functions.create(nil, queue) { [weak self] source in
      unsafe self?.follow(source)
    }
    guard let created = unsafe created else { return nil }
    unsafe manager = created
    unsafe _ = functions.addTCP(created, 0, 0)
    unsafe _ = functions.addUDP(created, 0, 0)
  }

  private func follow(_ source: Source) {
    let number = state.withLock { state in
      state.next += 1
      return state.next
    }
    unsafe functions.setDescription(source) { [weak self] facts in
      self?.update(number, facts as NSDictionary)
    }
    unsafe functions.setCounts(source) { [weak self] facts in
      self?.update(number, facts as NSDictionary)
    }
    unsafe functions.setRemoved(source) { [weak self] in
      guard let self, let last = state.withLock({ $0.sockets.removeValue(forKey: number) }) else {
        return
      }
      tell(.closed(last))
    }
    unsafe _ = functions.ask(source)
  }

  private func update(_ number: UInt64, _ facts: NSDictionary) {
    let changed: RawSocket? = state.withLock { state in
      let known = state.sockets[number]
      guard
        let socket = Self.socket(
          facts, number, known, isOlder: state.isStarting, using: parts)
      else {
        return nil
      }
      state.sockets[number] = socket
      return known == nil || known?.remote != socket.remote ? socket : nil
    }
    if let changed { tell(.changed(changed)) }
  }

  private static func socket(
    _ facts: NSDictionary, _ number: UInt64, _ known: RawSocket?, isOlder: Bool,
    using parts: Undocumented
  ) -> RawSocket? {
    let amount: Amount? =
      if let received = facts["rxBytes"] as? UInt64, let sent = facts["txBytes"] as? UInt64 {
        Amount(received: received, sent: sent)
      } else { known?.amount }
    guard let provider = facts["provider"] as? String, let process = facts["processID"] as? Int32
    else {
      guard var known else { return nil }
      known.amount = amount
      return known
    }
    return RawSocket(
      id: "statistics \(number)", process: process,
      name: facts["processName"] as? String ?? known?.name ?? "",
      transport: provider == "UDP" ? .udp : .tcp,
      local: end(facts["localAddress"] as? Data), remote: end(facts["remoteAddress"] as? Data),
      isListening: facts["TCPState"] as? String == "Listen", amount: amount,
      isOlder: known?.isOlder ?? isOlder,
      origin: known?.origin ?? Processes.origin(of: process, using: parts))
  }

  /// Reads a `sockaddr_in` or a `sockaddr_in6`.
  static func end(_ data: Data?) -> RawSocket.End {
    let nobody = RawSocket.End(address: nil, port: 0)
    guard let bytes = data.map(Array.init), bytes.count >= 16 else { return nobody }
    func number(_ range: Range<Int>) -> UInt64 {
      bytes[range].reduce(0) { $0 << 8 | UInt64($1) }
    }
    let port = UInt16(number(2..<4))
    let address: Address
    switch Int32(bytes[1]) {
    case AF_INET: address = Address(v4: UInt32(number(4..<8)))
    case AF_INET6 where bytes.count >= 24:
      var high = number(8..<16)
      // The kernel keeps the number of the interface inside of an address that only counts there.
      if high >> 54 == 0x3fa || high >> 56 == 0xff { high &= 0xffff_0000_ffff_ffff }
      address = Address(high: high, low: number(16..<24))
    default: return nobody
    }
    let isEmpty = address == Address(v4: 0) || (address.high == 0 && address.low == 0)
    return RawSocket.End(address: isEmpty ? nil : address, port: port)
  }

  /// Reads the counters of every socket, and then tells about all of them.
  func refresh() {
    queue.async { [weak self] in
      guard let self, let manager = unsafe manager else { return }
      unsafe functions.askAll(manager) { [weak self] in
        guard let self else { return }
        tell(
          .all(
            state.withLock { state in
              state.isStarting = false
              return Array(state.sockets.values)
            }))
      }
    }
  }
}
