package import Foundation

/// Which organisation an address was given to, and in which country that is registered. Where the machine stands is
/// something else, and nobody knows it from the address.
package struct Owner: Hashable, Sendable {
  package let name: String
  package let country: String
}

/// The table that `tools/owners.py` packs. It is looked up on this Mac, and nobody is asked.
package struct Owners: Sendable {
  package struct Damaged: Error, CustomStringConvertible {
    package var description: String { "The table of owners cannot be read" }
  }

  private struct Family: Sendable {
    var starts: [UInt64] = []
    var owners: [UInt32] = []
  }

  /// The day of the table.
  package let date: String
  private let text: [UInt8]
  /// Where each line of `text` begins, and at the end where the last one ends.
  private var lines: [Int] = [0]
  private var v4 = Family()
  private var v6 = Family()

  package init(packed: Data) throws {
    guard let whole = try? (packed as NSData).decompressed(using: .lzma) else { throw Damaged() }
    try self.init(Array(whole as Data))
  }

  package init(_ bytes: [UInt8]) throws {
    let newline = UInt8(ascii: "\n")
    let start = Array("whogoes owners 1 ".utf8)
    guard bytes.starts(with: start), let end = bytes.firstIndex(of: newline) else {
      throw Damaged()
    }
    date = String(decoding: bytes[start.count..<end], as: UTF8.self)
    var reader = Reader(bytes: bytes, place: end + 1)
    text = Array(try reader.part())
    for (place, byte) in text.enumerated() where byte == newline { lines.append(place + 1) }
    lines.append(text.count + 1)
    v4 = try Self.family(&reader, unit: 256, most: UInt64(UInt32.max), owners: lines.count - 1)
    v6 = try Self.family(&reader, unit: 65_536, most: .max, owners: lines.count - 1)
  }

  private struct Reader {
    let bytes: [UInt8]
    var place: Int

    mutating func number(before end: Int? = nil) throws -> UInt64 {
      var (value, shift) = (UInt64(0), UInt64(0))
      while place < end ?? bytes.count, shift < 64 {
        let byte = bytes[place]
        place += 1
        value |= UInt64(byte & 127) << shift
        if byte < 128 { return value }
        shift += 7
      }
      throw Damaged()
    }

    mutating func part() throws -> ArraySlice<UInt8> {
      let count = try number()
      guard count <= UInt64(bytes.count - place) else { throw Damaged() }
      defer { place += Int(count) }
      return bytes[place..<place + Int(count)]
    }
  }

  private static func family(_ reader: inout Reader, unit: UInt64, most: UInt64, owners: Int) throws
    -> Family
  {
    var family = Family()
    let count = try reader.number()
    let starts = try reader.part()
    guard count <= UInt64(starts.count) else { throw Damaged() }
    family.starts.reserveCapacity(Int(count))
    family.owners.reserveCapacity(Int(count))
    var inner = Reader(bytes: reader.bytes, place: starts.startIndex)
    var before: UInt64 = 0
    for _ in 0..<count {
      let step = try inner.number(before: starts.endIndex)
      let (size, isTooLarge) = (step >> 1).multipliedReportingOverflow(by: step & 1 == 0 ? unit : 1)
      let (next, isBeyond) = before.addingReportingOverflow(size)
      guard !isTooLarge, !isBeyond, next <= most else { throw Damaged() }
      family.starts.append(next)
      before = next
    }
    guard try reader.number() == count else { throw Damaged() }
    let places = try reader.part()
    inner.place = places.startIndex
    for _ in 0..<count {
      let owner = try inner.number(before: places.endIndex)
      guard owner < UInt64(owners) else { throw Damaged() }
      family.owners.append(UInt32(owner))
    }
    return family
  }

  package func owner(of address: Address) -> Owner? {
    guard Reach(address) == .internet else { return nil }
    let (family, bits) =
      address.family == .v4 ? (v4, address.high >> 32) : (v6, address.high)
    var (low, high) = (0, family.starts.count)
    while low < high {
      let middle = (low + high) / 2
      if family.starts[middle] <= bits { low = middle + 1 } else { high = middle }
    }
    guard low > 0 else { return nil }
    let line = Int(family.owners[low - 1])
    let words = text[lines[line]..<lines[line + 1] - 1].split(
      separator: UInt8(ascii: "\t"), maxSplits: 1, omittingEmptySubsequences: false)
    guard words.count == 2, !words[1].isEmpty else { return nil }
    return Owner(
      name: String(decoding: words[1], as: UTF8.self).printable,
      country: String(decoding: words[0], as: UTF8.self))
  }
}
