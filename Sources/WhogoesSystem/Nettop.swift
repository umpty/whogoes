import Darwin
import Foundation
import Synchronization
import WhogoesCore

/// The sockets of all programs, also those of the system, from the `nettop` of macOS. It may read them, and we may
/// not. It looks every few seconds, so a connection that lasts shorter can be missed.
final class Nettop: Sendable {
  static let interval = 5

  private struct State {
    var reader = NettopReader()
    var rest = Data()
  }

  private let state = Mutex(State())
  private let process = Process()

  /// `tell` gets every sample, and nil when nettop ended.
  init(tell: @escaping @Sendable (NettopReader.Sample?) -> Void) throws {
    process.executableURL = URL(filePath: "/usr/bin/nettop")
    process.arguments = [
      "-L", "0", "-s", "\(Self.interval)", "-n", "-x", "-c", "-J",
      "bytes_in,bytes_out,interface,state",
    ]
    let pipe = Pipe()
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
      let data = handle.availableData
      guard !data.isEmpty, let self else {
        handle.readabilityHandler = nil
        if data.isEmpty { tell(nil) }
        return
      }
      for sample in take(data) { tell(sample) }
    }
    try process.run()
  }

  private func take(_ data: Data) -> [NettopReader.Sample] {
    state.withLock { state in
      state.rest += data
      var samples: [NettopReader.Sample] = []
      while let end = state.rest.firstIndex(of: UInt8(ascii: "\n")) {
        let line = String(decoding: state.rest[..<end], as: UTF8.self)
        state.rest = Data(state.rest[(end + 1)...])
        if let sample = state.reader.read(line) { samples.append(sample) }
      }
      return samples
    }
  }

  func stop() {
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
  }

  deinit { stop() }
}
