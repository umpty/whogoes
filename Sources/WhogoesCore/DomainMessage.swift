/// A message of DNS, read as far as a resolver needs that passes questions on. Every length in it comes from somebody
/// else.
package struct DomainMessage: Sendable {
  package static let least = 12
  package static let most = 65_535

  package let bytes: [UInt8]
  /// Where the first question ends.
  private let end: Int
  /// The name that is asked for. Missing when it is none that a rule could be about.
  package let name: Domain?
  package let kind: UInt16

  /// Fails unless it is one ordinary question or an answer to one.
  package init?(_ bytes: [UInt8]) {
    guard (Self.least...Self.most).contains(bytes.count),
      Self.number(bytes, 4) == 1, bytes[2] & 0x78 == 0,
      let (labels, end) = Self.labels(bytes, at: Self.least), end + 4 <= bytes.count
    else { return nil }
    self.bytes = bytes
    self.end = end + 4
    name = Self.name(labels)
    kind = Self.number(bytes, end)
  }

  package var isAnswer: Bool { bytes[2] & 0x80 != 0 }
  package var identifier: UInt16 { Self.number(bytes, 0) }
  package var question: ArraySlice<UInt8> { bytes[Self.least..<end] }

  /// Whether this can be the answer to `question`: a stranger could send one for something else.
  package func answers(_ question: DomainMessage) -> Bool {
    isAnswer && !question.isAnswer && identifier == question.identifier
      && self.question.elementsEqual(question.question)
  }

  package enum Refusal: Sendable {
    /// There is no such name.
    case missing
    /// The question could not be passed on, so that the program can ask again.
    case failed

    fileprivate var code: UInt8 { self == .missing ? 3 : 2 }
  }

  /// An answer that names nothing. A missing name may be remembered for a minute, so that a rule that is taken back
  /// works soon.
  package func refused(_ reason: Refusal) -> [UInt8] {
    var answer = Array(bytes[..<end])
    answer[2] = 0x80 | bytes[2] & 0x01
    answer[3] = 0x80 | reason.code
    for place in 6..<12 { answer[place] = 0 }
    guard reason == .missing else { return answer }
    answer[9] = 1
    // The name of the question again, then an SOA whose names are the root, with a minute as its lowest time.
    answer += [0xc0, 0x0c, 0, 6, 0, 1, 0, 0, 0, 60, 0, 22, 0, 0]
    answer += [0, 0, 0, 1] + [UInt8](repeating: 0, count: 12) + [0, 0, 0, 60]
    return answer
  }

  /// An answer with one address, for a question about addresses, and with none for any other.
  package func answered(with address: Address) -> [UInt8] {
    var answer = refused(.failed)
    answer[3] = 0x80
    guard kind == 1, address.family == .v4 else { return answer }
    answer[7] = 1
    answer += [0xc0, 0x0c, 0, 1, 0, 1, 0, 0, 0, 0, 0, 4]
    return answer + (0..<4).map { UInt8(truncatingIfNeeded: address.high >> (56 - 8 * $0)) }
  }

  package static func question(for name: String, identifier: UInt16) -> DomainMessage? {
    let parts = name.split(separator: ".").flatMap { [UInt8($0.utf8.count)] + Array($0.utf8) }
    let head = [UInt8(identifier >> 8), UInt8(truncatingIfNeeded: identifier)]
    return DomainMessage(head + [1, 0, 0, 1, 0, 0, 0, 0, 0, 0] + parts + [0, 0, 1, 0, 1])
  }

  package struct Answers: Sendable, Equatable {
    package var addresses: [Address] = []
    /// Other names that the name stands for. A tracker hides behind one of the site that uses it.
    package var aliases: [Domain] = []
  }

  package var answers: Answers {
    var found = Answers()
    var place = end
    for _ in 0..<Self.number(bytes, 6) {
      guard let (_, next) = Self.labels(bytes, at: place), next + 10 <= bytes.count else { break }
      let length = Int(Self.number(bytes, next + 8))
      let start = next + 10
      guard start + length <= bytes.count else { break }
      switch (Self.number(bytes, next), length) {
      case (1, 4):
        found.addresses.append(
          Address(v4: bytes[start..<start + 4].reduce(0) { $0 << 8 | UInt32($1) }))
      case (28, 16):
        func half(_ from: Int) -> UInt64 {
          bytes[from..<from + 8].reduce(0) { $0 << 8 | UInt64($1) }
        }
        found.addresses.append(Address(high: half(start), low: half(start + 8)))
      case (5, _):
        if let (labels, _) = Self.labels(bytes, at: start), let name = Self.name(labels) {
          found.aliases.append(name)
        }
      default: break
      }
      place = start + length
    }
    return found
  }

  private static func number(_ bytes: [UInt8], _ place: Int) -> UInt16 {
    UInt16(bytes[place]) << 8 | UInt16(bytes[place + 1])
  }

  private static func name(_ labels: [ArraySlice<UInt8>]) -> Domain? {
    let dot = UInt8(ascii: ".")
    guard labels.allSatisfy({ !$0.contains(dot) }) else { return nil }
    return Domain(String(decoding: Array(labels.joined(separator: [dot])), as: UTF8.self))
  }

  /// The parts of the name at `place`, and where what follows it begins. A name can go on at an earlier place, and
  /// only at an earlier one, so it ends.
  private static func labels(_ bytes: [UInt8], at place: Int) -> ([ArraySlice<UInt8>], Int)? {
    var labels: [ArraySlice<UInt8>] = []
    var (place, end, limit, total) = (place, Int?.none, place, 0)
    while place < bytes.count {
      let length = Int(bytes[place])
      switch length {
      case 0: return (labels, end ?? place + 1)
      case 1..<64:
        total += length + 1
        guard place + 1 + length < bytes.count, total < 255 else { return nil }
        labels.append(bytes[place + 1...place + length])
        place += length + 1
      case 192...:
        guard place + 1 < bytes.count else { return nil }
        let earlier = (length & 0x3f) << 8 | Int(bytes[place + 1])
        guard earlier < limit, earlier >= least else { return nil }
        end = end ?? place + 2
        (place, limit) = (earlier, earlier)
      default: return nil
      }
    }
    return nil
  }
}
