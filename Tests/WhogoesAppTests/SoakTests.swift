import AppKit
import Darwin
import Foundation
import Testing
import WhogoesCore
import WhogoesInterface
import WhogoesStorage
import WhogoesSystem

/// The real connections of this Mac, and hundreds of invented ones every second.
private actor Crowd: Watching {
  private let watcher = Watcher()
  private var random = SystemRandomNumberGenerator()

  func start() async { await watcher.start() }
  func stop() async { await watcher.stop() }

  func take(at date: Date) async -> Watched {
    var watched = await watcher.take(at: date)
    let programs = (0..<40).map {
      Program(name: "program \($0)", path: "/opt/\($0)", signer: .nobody, identifier: nil)
    }
    watched.entries += (0..<300).map { _ in
      Entry(
        program: programs.randomElement(using: &random) ?? programs[0],
        peer: Peer(
          address: Address(v4: 0xc633_0000 + UInt32.random(in: 0..<5000, using: &random)),
          port: 443, transport: .tcp), connections: 1,
        amount: Amount(received: .random(in: 0...90_000, using: &random), sent: 400), first: date,
        last: date)
    }
    return watched
  }
}

/// Runs for the minutes in `WHOGOES_SOAK` and measures this process, so never two at the same time. Takes too long for
/// every change.
@MainActor
@Suite(.serialized)
struct SoakTests {
  nonisolated private static let minutes = ProcessInfo.processInfo.environment["WHOGOES_SOAK"]
    .flatMap(Double.init)

  private struct Use {
    let memory: Double
    let processor: Double
  }

  private static func use() -> Use {
    var info = rusage_info_v4()
    // SAFETY: the version is that of the structure.
    withUnsafeMutablePointer(to: &info) { pointer in
      unsafe pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
        unsafe _ = proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
      }
    }
    var base = mach_timebase_info()
    // SAFETY: the structure is filled in place.
    unsafe mach_timebase_info(&base)
    let time =
      Double(info.ri_user_time + info.ri_system_time) * Double(base.numer) / Double(base.denom)
    return Use(memory: Double(info.ri_phys_footprint) / 1e6, processor: time / 1e9)
  }

  @Test(.enabled(if: minutes != nil)) func memory_stays_flat_with_the_window_open() async throws {
    let minutes = try #require(Self.minutes)
    let folder = FileManager.default.temporaryDirectory.appending(path: "whogoes-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let table = URL(filePath: #filePath).deletingLastPathComponent()
      .appending(path: "../../data/owners.xz")
    let history = try History(
      file: folder.appending(path: "history.sqlite"),
      owners: Owners(packed: Data(contentsOf: table)))
    let monitor = Monitor(watching: Crowd(), history: history)
    let actions = Actions(icon: { _ in NSImage(size: NSSize(width: 20, height: 20)) })
    let window = MonitorWindow(monitor: monitor, actions: actions)
    let view = try #require(window.window.contentView)
    monitor.show(.panel)
    monitor.show(.window)
    let task = Task { await monitor.run() }
    var uses: [Use] = []
    for step in 0..<Int(minutes * 4) {
      try await Task.sleep(for: .seconds(15))
      // The window is never on a screen, so somebody has to ask it to draw.
      view.layoutSubtreeIfNeeded()
      view.displayIfNeeded()
      if step % 20 == 7 { monitor.show(.panel) }
      let now = Self.use()
      let share = uses.last.map { (now.processor - $0.processor) / 15 * 100 } ?? 0
      uses.append(now)
      if step % 4 == 3 {
        print(
          "soak: minute \((step + 1) / 4), \(Int(now.memory)) MB, \(share.formatted(.number.precision(.fractionLength(1)))) percent, \(monitor.peers.count) of \(monitor.peerCount) rows"
        )
      }
    }
    task.cancel()
    await task.value
    // The first third is for caches and for the history to reach its size.
    let settled = uses.dropFirst(uses.count / 3)
    let (first, last) = (try #require(settled.first), try #require(settled.last))
    let share = (last.processor - first.processor) / (Double(settled.count - 1) * 15) * 100
    print("soak: \(Int(first.memory)) MB to \(Int(last.memory)) MB, \(share) percent of a core")
    #expect(last.memory - first.memory < 15)
    #expect(last.memory < 250)
    #expect(share < 25)
  }

  /// Answers of macOS once piled up behind a slow reader, and what they were made of was never freed. That took 13 MB
  /// a second.
  @Test(.enabled(if: minutes != nil)) func a_watcher_that_is_asked_without_a_pause()
    async throws
  {
    let watcher = Watcher()
    await watcher.start()
    let before = Self.use().memory
    let began = ContinuousClock.now
    var asked = 0
    while began.duration(to: .now) < .seconds(15), Self.use().memory < before + 1000 {
      _ = await watcher.take(at: Date())
      asked += 1
    }
    let after = Self.use().memory
    await watcher.stop()
    print("flood: asked \(asked) times, \(Int(before)) MB to \(Int(after)) MB")
    #expect(after - before < 30)
  }
}
