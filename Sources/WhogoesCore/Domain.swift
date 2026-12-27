/// The name of a host, in the form in which it is asked for: lower case, without the last dot.
package struct Domain: Hashable, Sendable, CustomStringConvertible {
  package let description: String

  /// Accepts what can be asked for in DNS. A name in another script has to be in its `xn--` form already.
  package init?(_ text: some StringProtocol) {
    var text = text[...]
    if text.hasSuffix(".") { text = text.dropLast() }
    let bytes = text.utf8
    guard (1...253).contains(bytes.count) else { return nil }
    var length = 0
    var last: UInt8 = 0
    var hasLetter = false
    var needsLower = false
    for byte in bytes {
      switch byte {
      case UInt8(ascii: "."):
        guard length > 0, last != UInt8(ascii: "-") else { return nil }
        (length, hasLetter) = (0, false)
        last = byte
        continue
      case UInt8(ascii: "A")...UInt8(ascii: "Z"): (hasLetter, needsLower) = (true, true)
      case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "_"): hasLetter = true
      case UInt8(ascii: "0")...UInt8(ascii: "9"): break
      case UInt8(ascii: "-"): guard length > 0 else { return nil }
      default: return nil
      }
      length += 1
      guard length < 64 else { return nil }
      last = byte
    }
    // The last part of a name is never a number, and that is what an address looks like.
    guard length > 0, hasLetter, last != UInt8(ascii: "-") else { return nil }
    description = needsLower ? text.lowercased() : String(text)
  }

  /// The name itself, then each one above it: `a.b.c`, `b.c`, `c`.
  package var parents: some Sequence<Substring> {
    sequence(first: description[...]) { name in
      name.firstIndex(of: ".").map { name[name.index(after: $0)...] }
    }
  }

  package var depth: Int { description.utf8.count { $0 == UInt8(ascii: ".") } + 1 }

  /// Whether `other` is this name or one below it.
  package func contains(_ other: Domain) -> Bool {
    other.parents.contains { $0 == description }
  }
}
