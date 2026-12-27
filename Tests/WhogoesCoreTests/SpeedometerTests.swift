import Foundation
import Testing
import WhogoesCore

struct SpeedometerTests {
  private let start = Date(timeIntervalSince1970: 1_800_000_000)

  /// Runs `seconds` with a call every `pause`, and returns each value that was shown.
  private func shown(
    _ meter: inout Speedometer, from: Double, seconds: Double, pause: Double,
    _ amount: (Double) -> UInt64
  ) -> [Double] {
    var values: [Double] = []
    for number in 1...Int(seconds / pause) {
      let time = from + Double(number) * pause
      meter.add(Amount(received: amount(time), sent: 0), at: start + time)
      values.append(meter.rate.received)
    }
    return values
  }

  @Test func bursts_every_five_seconds_look_like_one_speed() {
    var meter = Speedometer()
    meter.add(.zero, at: start)
    let values = shown(&meter, from: 0, seconds: 60, pause: 1) {
      Int($0) % 5 == 0 ? 5_000_000 : 0
    }
    #expect(values.dropFirst(5).allSatisfy { $0 == 1_000_000 })
  }

  @Test func the_value_changes_at_most_once_a_second() {
    var random = SplitMix(seed: 5)
    var meter = Speedometer()
    meter.add(.zero, at: start)
    let values = shown(&meter, from: 0, seconds: 30, pause: 0.05) { _ in
      UInt64.random(in: 0...3, using: &random) == 0 ? 900_000 : 0
    }
    let changes = zip(values, values.dropFirst()).count { $0 != $1 }
    #expect(changes > 10)
    #expect(changes <= 34)
  }

  @Test func it_falls_slowly_to_zero_and_stays_there() throws {
    var meter = Speedometer()
    meter.add(.zero, at: start)
    _ = shown(&meter, from: 0, seconds: 10, pause: 1) { _ in 2_000_000 }
    let values = shown(&meter, from: 10, seconds: 40, pause: 1) { _ in 0 }
    #expect(zip(values, values.dropFirst()).allSatisfy { $0 >= $1 })
    #expect(zip(values, values.dropFirst()).allSatisfy { $0 - $1 <= 2_000_000 * 0.41 })
    #expect(values[4] > 0)
    #expect(try #require(values.last) == 0)
    // 52 bytes now and then are nothing that anybody has to see.
    #expect(shown(&meter, from: 50, seconds: 20, pause: 1) { _ in 52 }.allSatisfy { $0 == 0 })
  }

  @Test func a_long_pause_does_not_make_a_peak() {
    var meter = Speedometer()
    meter.add(.zero, at: start)
    meter.add(Amount(received: 10_000_000, sent: 0), at: start + 10)
    #expect(meter.rate.received == 1_000_000)
  }

  private struct Row: Identifiable, Equatable { let id: String }

  @Test func rows_stay_where_they_are_under_the_pointer() {
    func rows(_ text: String) -> [Row] { text.map { Row(id: String($0)) } }
    var order = SteadyOrder<String>()
    #expect(order.arrange(rows("abc"), isHeld: false) == rows("abc"))
    #expect(order.arrange(rows("dcba"), isHeld: true) == rows("abcd"))
    #expect(order.arrange(rows("edca"), isHeld: true) == rows("acde"))
    #expect(order.arrange(rows("edca"), isHeld: false) == rows("edca"))
  }
}
