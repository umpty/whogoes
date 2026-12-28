/// Who vouches for a program.
package enum Signer: Hashable, Sendable {
  case apple
  /// Apple signed it for a developer, who is only known by the identifier of the team.
  case store(team: String)
  /// A developer that Apple knows. The name is the one in the certificate.
  case developer(team: String, name: String?)
  /// It lies where Homebrew puts programs, and has its receipt. That is a place and no proof.
  case homebrew
  /// Signed by nobody that can be checked, as own programs and scripts are.
  case nobody
  /// Signed, and changed since.
  case broken
  /// It could not be read, because the program had ended or its file was gone or being replaced.
  case unknown

  /// The form in which it is kept.
  package init(_ text: String) {
    let parts = text.split(separator: ":", maxSplits: 2).map(String.init)
    switch (parts.first, parts.count) {
    case ("apple", 1): self = .apple
    case ("store", 2): self = .store(team: parts[1])
    case ("developer", 2): self = .developer(team: parts[1], name: nil)
    case ("developer", 3): self = .developer(team: parts[1], name: parts[2])
    case ("homebrew", 1): self = .homebrew
    case ("nobody", 1): self = .nobody
    case ("broken", 1): self = .broken
    default: self = .unknown
    }
  }

  package var text: String {
    switch self {
    case .apple: "apple"
    case .store(let team): "store:\(team)"
    case .developer(let team, let name): "developer:\(team)" + (name.map { ":\($0)" } ?? "")
    case .homebrew: "homebrew"
    case .nobody: "nobody"
    case .broken: "broken"
    case .unknown: "unknown"
    }
  }

  package var team: String? {
    switch self {
    case .store(let team), .developer(let team, _): team
    default: nil
    }
  }

  /// Somebody whose name was checked.
  package var isProven: Bool { self == .apple || team != nil }

  /// Whether a program in the same place that `self` signed before may now be signed by `other`.
  package func isFollowed(by other: Signer) -> Bool {
    guard isProven, other != .unknown else { return true }
    return self == .apple ? other == .apple : team == other.team
  }
}

/// A program that uses the network. What belongs to one application counts as that application.
package struct Program: Hashable, Sendable, Identifiable {
  /// Made of the signature and the place, so that another program with the same name is another program.
  package let id: String
  package let name: String
  /// The application or the file.
  package let path: String?
  package let signer: Signer

  package init(id: String, name: String, path: String?, signer: Signer) {
    self.id = id
    self.name = name
    self.path = path
    self.signer = signer
  }

  /// `identifier` is the one in the signature.
  package init(name: String, path: String?, signer: Signer, identifier: String?) {
    let word = identifier ?? ""
    let id =
      switch (signer, signer.team, path) {
      case (_, _, nil): "name:\(name)"
      case (.apple, _, let path?): Self.id("apple:\(word)", at: path)
      case (_, let team?, let path?): Self.id("team:\(team):\(word)", at: path)
      // Nobody knows who it is, so it is never the same as one that is known.
      case (.unknown, _, let path?): "unknown:\(path)"
      case (_, _, let path?): "path:\(Self.lasting(path))"
      }
    self.init(id: id, name: name.printable, path: path, signer: signer)
  }
}

extension Program {
  /// An application is the same one wherever it lies. The name of anything else says little, and a copy of it is
  /// another program.
  package static func id(_ signature: String, at path: String) -> String {
    if path.hasSuffix(".app") { return signature }
    let parts = lasting(path).split(separator: "/", omittingEmptySubsequences: false)
    // `versions/2.1.353` is the same program after its update.
    let lasting = parts.map { part in
      part.contains(".") && part.allSatisfy { $0.isNumber || $0 == "." } ? "*" : part
    }
    return "\(signature):\(lasting.joined(separator: "/"))"
  }

  /// Homebrew puts each version in a folder of its own. An update is still the same program.
  private static func lasting(_ path: String) -> String {
    var parts = path.split(separator: "/", omittingEmptySubsequences: false)
    guard let cellar = parts.firstIndex(of: "Cellar"), cellar + 3 < parts.count else { return path }
    parts.remove(at: cellar + 2)
    return parts.joined(separator: "/")
  }
}

extension StringProtocol {
  /// Without what can deceive a reader: control characters, line breaks and characters that change the direction or
  /// cannot be seen.
  package var printable: String {
    var result = ""
    for scalar in unicodeScalars {
      switch scalar.properties.generalCategory {
      case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse,
        .unassigned:
        result += "?"
      default: result.unicodeScalars.append(scalar)
      }
    }
    return result
  }
}
