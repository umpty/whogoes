package import Foundation

/// Bytes per second.
package struct Rate: Sendable, Equatable {
  package var received: Double
  package var sent: Double

  package init(received: Double = 0, sent: Double = 0) {
    self.received = received
    self.sent = sent
  }
}

/// A speed that can be read: the mean over the last seconds, which falls slowly when the traffic stops.
package struct Speedometer: Sendable {
  /// Programs of the system are looked at every five seconds. A shorter mean would show each look as a peak.
  package static let window: TimeInterval = 5
  package static let step: TimeInterval = 1
  /// What is left of a speed after each second without traffic, and what is too little to show.
  private static let fall = 0.6
  private static let least = 500.0

  private struct Sample {
    let from: Date
    let to: Date
    let amount: Amount
  }

  private var samples: [Sample] = []
  private var last: Date?
  private var shownAt: Date?
  package private(set) var rate = Rate()

  package init() {}

  /// Takes what was carried since the last call. The rate changes at most once a second.
  package mutating func add(_ amount: Amount, at now: Date) {
    defer { last = now }
    guard let last, now > last else { return }
    samples.append(Sample(from: last, to: now, amount: amount))
    samples.removeAll { now.timeIntervalSince($0.to) >= Self.window }
    let passed = shownAt.map(now.timeIntervalSince) ?? Self.step
    // Timers come a little early or late.
    guard passed >= Self.step * 0.9 else { return }
    shownAt = now
    let start = samples.first?.from ?? now
    let seconds = max(Self.window, now.timeIntervalSince(start))
    let total = samples.reduce(Amount.zero) { $0 + $1.amount }
    let left = pow(Self.fall, passed)
    func next(_ bytes: UInt64, _ before: Double) -> Double {
      let speed = max(Double(bytes) / seconds, before * left)
      return speed < Self.least ? 0 : speed
    }
    rate = Rate(
      received: next(total.received, rate.received), sent: next(total.sent, rate.sent))
  }
}

/// Keeps rows where they are while somebody points at them.
package struct SteadyOrder<ID: Hashable & Sendable>: Sendable {
  private var order: [ID] = []

  package init() {}

  /// Returns `rows` as they come, or when `isHeld` in the order of the last time, with new ones at the end.
  package mutating func arrange<Row: Identifiable>(_ rows: [Row], isHeld: Bool) -> [Row]
  where Row.ID == ID {
    defer { if !isHeld { order = rows.map(\.id) } }
    guard isHeld else { return rows }
    let places = Dictionary(order.enumerated().map { ($1, $0) }) { first, _ in first }
    let known = rows.filter { places[$0.id] != nil }.sorted {
      places[$0.id, default: 0] < places[$1.id, default: 0]
    }
    let new = rows.filter { places[$0.id] == nil }
    order += new.map(\.id)
    return known + new
  }
}
