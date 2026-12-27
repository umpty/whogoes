import Testing
import WhogoesCore

struct DomainMessageTests {
  private func name(_ text: String) -> [UInt8] {
    text.split(separator: ".").flatMap { [UInt8($0.utf8.count)] + Array($0.utf8) } + [0]
  }

  private func question(_ text: String, kind: UInt8 = 1) -> [UInt8] {
    [0x12, 0x34, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0] + name(text) + [0, kind, 0, 1]
  }

  private func answer(_ text: String, _ records: [[UInt8]]) -> [UInt8] {
    var bytes = question(text)
    bytes[2] = 0x81
    bytes[3] = 0x80
    bytes[7] = UInt8(records.count)
    return bytes + records.flatMap { $0 }
  }

  private func record(_ kind: UInt8, _ data: [UInt8]) -> [UInt8] {
    [0xc0, 12, 0, kind, 0, 1, 0, 0, 0, 60, 0, UInt8(data.count)] + data
  }

  @Test func reads_a_question() throws {
    let message = try #require(DomainMessage(question("Ads.Example.COM", kind: 65)))
    #expect(message.name?.description == "ads.example.com")
    #expect(message.kind == 65)
    #expect(!message.isAnswer)
  }

  @Test func a_refusal_is_an_answer_to_the_question() throws {
    let message = try #require(
      DomainMessage(question("ads.example.com") + [0, 0, 41, 4, 0, 0, 0, 0, 0, 0, 0]))
    let refused = try #require(DomainMessage(message.refused(.missing)))
    #expect(refused.answers(message))
    #expect(refused.bytes[3] & 0x0f == 3)
    #expect(refused.answers.addresses.isEmpty)
    #expect(DomainMessage(message.refused(.failed))?.bytes[3] == 0x82)
  }

  @Test func reads_addresses_and_other_names() throws {
    let bytes = answer(
      "www.example.com",
      [
        record(5, [7] + Array("tracker".utf8) + [0xc0, 16]), record(1, [203, 0, 113, 9]),
        record(28, [0x20, 1, 0xd, 0xb8] + [UInt8](repeating: 0, count: 11) + [1]),
        record(1, [1, 2]),
      ])
    let message = try #require(DomainMessage(bytes))
    #expect(message.answers.addresses.map(\.description) == ["203.0.113.9", "2001:db8::1"])
    #expect(message.answers.aliases.map(\.description) == ["tracker.example.com"])
    #expect(message.answers(try #require(DomainMessage(question("www.example.com")))))
    #expect(!message.answers(try #require(DomainMessage(question("www.example.net")))))
  }

  @Test func a_name_that_points_at_itself_is_refused() {
    var bytes = question("a.b")
    bytes.replaceSubrange(12..<17, with: [0xc0, 12, 0, 1, 0])
    #expect(DomainMessage(bytes) == nil)
  }

  @Test func a_dot_inside_of_a_part_is_no_name() throws {
    var bytes = question("adsxexample.com")
    bytes[16] = UInt8(ascii: ".")
    #expect(try #require(DomainMessage(bytes)).name == nil)
  }

  @Test func survives_any_bytes() {
    var random = SplitMix(seed: 3)
    let good = answer("www.example.com", [record(5, [1, 97, 0xc0, 16]), record(1, [1, 2, 3, 4])])
    var read = 0
    for _ in 0..<50_000 {
      var bytes = Array(good.prefix(Int.random(in: 0...good.count, using: &random)))
      for _ in 0..<Int.random(in: 0...4, using: &random) where !bytes.isEmpty {
        bytes[Int.random(in: 0..<bytes.count, using: &random)] = UInt8.random(
          in: 0...255, using: &random)
      }
      guard let message = DomainMessage(bytes) else { continue }
      read += 1
      _ = message.answers
      _ = message.refused(.missing)
    }
    #expect(read > 1000)
  }
}
