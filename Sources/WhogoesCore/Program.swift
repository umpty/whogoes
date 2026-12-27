/// Who vouches for a program.
package enum Signer: Hashable, Sendable {
  case apple
  /// A developer that Apple knows, by the identifier of the team.
  case team(String)
  /// Signed by nobody that can be checked, or not signed.
  case nobody
  /// The file could not be read, because the program had ended or is not on the disk any more.
  case unknown

  package init(_ text: String) {
    switch text {
    case "apple": self = .apple
    case "nobody": self = .nobody
    case let team where team.hasPrefix("team:"): self = .team(String(team.dropFirst(5)))
    default: self = .unknown
    }
  }

  package var text: String {
    switch self {
    case .apple: "apple"
    case .team(let team): "team:\(team)"
    case .nobody: "nobody"
    case .unknown: "unknown"
    }
  }
}

/// A program that uses the network. What belongs to one application counts as that application.
package struct Program: Hashable, Sendable, Identifiable {
  /// Made of the signature where there is one, so that another program with the same name is another program.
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
    let id =
      switch (signer, identifier, path) {
      case (.apple, let identifier?, _): "apple:\(identifier)"
      case (.team(let team), let identifier?, _): "team:\(team):\(identifier)"
      case (_, _, let path?): "path:\(path)"
      default: "name:\(name)"
      }
    self.init(id: id, name: name.printable, path: path, signer: signer)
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
