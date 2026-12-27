import Foundation
import Security
import WhogoesCore

/// Who signed a file, checked and not only read.
enum Signatures {
  struct Finding: Sendable, Equatable {
    let signer: Signer
    let identifier: String?
  }

  static func find(_ path: String) -> Finding {
    var found: SecStaticCode?
    // SAFETY: the calls of Security fill a reference that they retain for us.
    guard
      unsafe SecStaticCodeCreateWithPath(URL(filePath: path) as CFURL, [], &found) == errSecSuccess,
      let code = found
    else { return Finding(signer: .unknown, identifier: nil) }
    // The resources of an application can take seconds to read, and are no code. Every architecture counts, because
    // the one that does not belong to this Mac can run as well.
    let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources | kSecCSCheckAllArchitectures)
    func fulfills(_ text: String) -> Bool {
      var requirement: SecRequirement?
      // SAFETY: as above.
      guard
        unsafe SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess
      else { return false }
      return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
    var information: CFDictionary?
    // SAFETY: as above.
    unsafe _ = SecCodeCopySigningInformation(
      code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
    let facts = information as? [String: Any]
    let identifier = facts?[kSecCodeInfoIdentifier as String] as? String
    if fulfills("anchor apple") { return Finding(signer: .apple, identifier: identifier) }
    if let team = facts?[kSecCodeInfoTeamIdentifier as String] as? String,
      fulfills(
        "anchor apple generic and certificate leaf[subject.OU] = \"\(team.filter(\.isLetterOrDigit))\""
      )
    {
      return Finding(signer: .team(team), identifier: identifier)
    }
    return Finding(signer: .nobody, identifier: identifier)
  }
}

extension Character {
  fileprivate var isLetterOrDigit: Bool { isASCII && (isLetter || isNumber) }
}
