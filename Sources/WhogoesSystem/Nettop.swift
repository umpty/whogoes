import Darwin
import Foundation
import Synchronization
import WhogoesCore

/// The sockets of all programs, also those of the system, from the `nettop` of macOS. It may read them, and we may
/// not. A connection that begins and ends between two looks is not seen.
///
/// Each look is a process of its own. One that goes on keeps what it writes until a block is full, and on a quiet Mac
/// that takes a minute.
final class Nettop: Sendable {
  private static let patience: TimeInterval = 15
  private static let most = 32 << 20

  private struct State {
    var reader = NettopReader()
    var running: Int32?
  }

  private let state = Mutex(State())

  /// Starts a look, unless one goes on. `tell` gets nil when it could not be read.
  func look(tell: @escaping @Sendable (NettopReader.Sample?) -> Void) -> Bool {
    let isFree = state.withLock { state in
      guard state.running == nil else { return false }
      state.running = 0
      return true
    }
    guard isFree else { return false }
    // A process tells its end to the thread that started it. On one that never listens it is never let go of, and
    // without a pool of its own the thread leaves the pipe behind.
    Thread.detachNewThread { [self] in tell(autoreleasepool { run() }) }
    return true
  }

  private func run() -> NettopReader.Sample? {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/nettop")
    process.arguments = ["-L", "1", "-n", "-x", "-c", "-J", "bytes_in,bytes_out,interface,state"]
    let pipe = Pipe()
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    let output = pipe.fileHandleForReading
    defer { try? output.close() }
    do { try process.run() } catch {
      state.withLock { $0.running = nil }
      return nil
    }
    state.withLock { $0.running = process.processIdentifier }
    return read(output, of: process)
  }

  private func read(_ output: FileHandle, of process: Process) -> NettopReader.Sample? {
    // One that hangs is ended, and what it wrote is not believed.
    let number = process.processIdentifier
    let alarm = DispatchWorkItem { [weak process] in
      if process?.isRunning == true { kill(number, SIGKILL) }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + Self.patience, execute: alarm)
    let data = (try? output.read(upToCount: Self.most)) ?? Data()
    process.waitUntilExit()
    alarm.cancel()
    let isWhole = process.terminationReason == .exit && process.terminationStatus == 0
    return state.withLock { state in
      state.running = nil
      for line in data.split(separator: UInt8(ascii: "\n")) where isWhole {
        state.reader.read(String(decoding: line, as: UTF8.self))
      }
      return state.reader.finish()
    }
  }

  func stop() {
    if let running = state.withLock({ $0.running }), running > 0 { kill(running, SIGKILL) }
  }
}
