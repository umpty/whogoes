package enum CertificateName {
  /// The name between the kind of certificate and the team: `Example Works Ltd` in
  /// `Developer ID Application: Example Works Ltd (ABCDE12345)`.
  package static func developer(in text: String) -> String? {
    guard let colon = text.firstRange(of: ": ") else { return nil }
    var name = text[colon.upperBound...]
    if name.last == ")", let open = name.lastIndex(of: "("), open > name.startIndex {
      name = name[..<name.index(before: open)]
    }
    let result = String(name).printable
    return result.isEmpty ? nil : result
  }
}
