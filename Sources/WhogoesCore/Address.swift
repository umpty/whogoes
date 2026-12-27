/// An IPv4 or IPv6 address.
package struct Address: Hashable, Sendable {
  package enum Family: Sendable { case v4, v6 }

  package let family: Family
  /// The bits from the left. IPv4 uses only the first 32 of `high`.
  package let high: UInt64
  package let low: UInt64

  package init(v4 bits: UInt32) {
    family = .v4
    high = UInt64(bits) << 32
    low = 0
  }

  /// An IPv4 address that was written as an IPv6 one, `::ffff:a.b.c.d`, is the IPv4 address.
  package init(high: UInt64, low: UInt64) {
    if high == 0, low >> 32 == 0xffff {
      self.init(v4: UInt32(truncatingIfNeeded: low))
    } else {
      self.init(unmapped: high, low)
    }
  }

  /// Stays IPv6, also when it is the start of a network that holds the addresses that stand for IPv4.
  fileprivate init(unmapped high: UInt64, _ low: UInt64) {
    family = .v6
    self.high = high
    self.low = low
  }

  package init?(_ text: some StringProtocol) {
    let text = text.utf8
    if text.contains(UInt8(ascii: ":")) {
      guard let (high, low) = Self.v6(Array(text)) else { return nil }
      self.init(high: high, low: low)
    } else {
      guard let bits = Self.v4(text) else { return nil }
      self.init(v4: bits)
    }
  }

  private static func v4(_ text: some Collection<UInt8>) -> UInt32? {
    var bits: UInt32 = 0
    var part: UInt32 = 0
    var digits = 0
    var parts = 0
    for byte in text {
      if byte == UInt8(ascii: ".") {
        guard digits > 0, parts < 3 else { return nil }
        bits = bits << 8 | part
        (part, digits, parts) = (0, 0, parts + 1)
      } else {
        guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
        // A leading zero means octal to some programs, so it has no certain meaning.
        guard digits == 0 || part > 0 else { return nil }
        part = part * 10 + UInt32(byte - UInt8(ascii: "0"))
        digits += 1
        guard part < 256 else { return nil }
      }
    }
    return parts == 3 && digits > 0 ? bits << 8 | part : nil
  }

  private static func v6(_ text: [UInt8]) -> (UInt64, UInt64)? {
    let colon = UInt8(ascii: ":")
    var groups: [UInt16] = []
    var gap: Int?
    var position = 0
    if text.starts(with: [colon, colon]) {
      gap = 0
      position = 2
    }
    while position < text.count {
      guard groups.count < 8 else { return nil }
      let end = text[position...].firstIndex(of: colon) ?? text.count
      let part = text[position..<end]
      if part.contains(UInt8(ascii: ".")) {
        guard end == text.count, let bits = v4(part) else { return nil }
        groups += [UInt16(bits >> 16), UInt16(truncatingIfNeeded: bits)]
        break
      }
      guard (1...4).contains(part.count), let group = hex(part) else { return nil }
      groups.append(group)
      guard end < text.count else { break }
      position = end + 1
      guard position < text.count else { return nil }
      if text[position] == colon {
        guard gap == nil else { return nil }
        gap = groups.count
        position += 1
      }
    }
    if let gap {
      guard groups.count < 8 else { return nil }
      groups.insert(contentsOf: repeatElement(0, count: 8 - groups.count), at: gap)
    }
    guard groups.count == 8 else { return nil }
    func half(_ part: ArraySlice<UInt16>) -> UInt64 { part.reduce(0) { $0 << 16 | UInt64($1) } }
    return (half(groups[..<4]), half(groups[4...]))
  }

  private static func hex(_ text: ArraySlice<UInt8>) -> UInt16? {
    var value: UInt16 = 0
    for byte in text {
      let digit: UInt8
      switch byte {
      case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = byte - UInt8(ascii: "0")
      case UInt8(ascii: "a")...UInt8(ascii: "f"): digit = byte - UInt8(ascii: "a") + 10
      case UInt8(ascii: "A")...UInt8(ascii: "F"): digit = byte - UInt8(ascii: "A") + 10
      default: return nil
      }
      value = value << 4 | UInt16(digit)
    }
    return value
  }

  package var bitCount: Int { family == .v4 ? 32 : 128 }
}

extension Address: Comparable {
  package static func < (first: Address, second: Address) -> Bool {
    if first.family != second.family { return first.family == .v4 }
    return (first.high, first.low) < (second.high, second.low)
  }
}

extension Address: CustomStringConvertible {
  /// The usual way to write it, for IPv6 that of RFC 5952.
  package var description: String {
    guard family == .v6 else {
      return (0..<4).map { String(high >> (56 - 8 * $0) & 0xff) }.joined(separator: ".")
    }
    let groups = (0..<8).map { place in
      UInt16(truncatingIfNeeded: (place < 4 ? high : low) >> (48 - 16 * (place % 4)))
    }
    var longest = 0..<0
    var start = 0
    while start < 8 {
      let end = groups[start...].firstIndex { $0 != 0 } ?? 8
      if end - start > max(1, longest.count) { longest = start..<end }
      start = max(end, start) + 1
    }
    func written(_ part: some Sequence<UInt16>) -> String {
      part.map { String($0, radix: 16) }.joined(separator: ":")
    }
    guard !longest.isEmpty else { return written(groups) }
    return "\(written(groups[..<longest.lowerBound]))::\(written(groups[longest.upperBound...]))"
  }
}

/// All addresses that begin with the same bits, such as `192.0.2.0/24`.
package struct Network: Hashable, Sendable, CustomStringConvertible {
  package let address: Address
  package let length: Int

  /// Fails when `length` is longer than the address. Bits behind the prefix are cleared.
  package init?(_ address: Address, length: Int) {
    guard (0...address.bitCount).contains(length) else { return nil }
    self.length = length
    let (high, low) = Self.masks(length)
    self.address =
      address.family == .v4
      ? Address(v4: UInt32((address.high & high) >> 32))
      : Address(unmapped: address.high & high, address.low & low)
  }

  /// An address alone is the network that holds only that address.
  package init?(_ text: some StringProtocol) {
    let parts = text.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
    guard let first = parts.first, let address = Address(first) else { return nil }
    guard parts.count == 2 else {
      self.init(address, length: address.bitCount)
      return
    }
    let digits = parts[1].utf8
    guard (1...3).contains(digits.count), digits.allSatisfy({ (48...57).contains($0) }),
      let length = Int(parts[1])
    else { return nil }
    self.init(address, length: length)
  }

  private static func masks(_ length: Int) -> (UInt64, UInt64) {
    (
      length == 0 ? 0 : ~0 << UInt64(max(0, 64 - length)),
      length <= 64 ? 0 : ~0 << UInt64(128 - length)
    )
  }

  package func contains(_ other: Address) -> Bool {
    guard other.family == address.family else { return false }
    let (high, low) = Self.masks(length)
    return (other.high ^ address.high) & high == 0 && (other.low ^ address.low) & low == 0
  }

  package func contains(_ other: Network) -> Bool {
    other.length >= length && contains(other.address)
  }

  package var description: String {
    length == address.bitCount ? "\(address)" : "\(address)/\(length)"
  }
}
