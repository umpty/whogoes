import Darwin
import Foundation
import Security
import WhogoesCore

/// Who signed a file, checked and not only read.
package enum Signatures {
  struct Finding: Sendable, Equatable {
    let signer: Signer
    let identifier: String?
    /// Those of the file, one for each architecture. The kernel names the one that a process runs.
    var hashes: Set<[UInt8]> = []
    /// Whether another look later can find something else: a file that is just being replaced looks broken.
    var isFinal: Bool { signer != .unknown && signer != .broken }
  }

  /// Every architecture counts, because the one that does not belong to this Mac can run as well. The resources of an
  /// application can take seconds to read, and are no code. Nobody is asked over the network whether a certificate was
  /// withdrawn.
  private static let flags = SecCSFlags(
    rawValue: kSecCSDoNotValidateResources | kSecCSCheckAllArchitectures | noNetwork)
  /// `kSecCSNoNetworkAccess`, which Swift does not get from the header.
  private static let noNetwork: UInt32 = 1 << 29

  static func find(_ path: String) -> Finding {
    var found: SecStaticCode?
    // SAFETY: the calls of Security fill a reference that they retain for us.
    guard
      unsafe SecStaticCodeCreateWithPath(URL(filePath: path) as CFURL, [], &found) == errSecSuccess,
      let code = found
    else { return Finding(signer: .unknown, identifier: nil) }
    var information: CFDictionary?
    // SAFETY: as above.
    unsafe _ = SecCodeCopySigningInformation(
      code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
    let facts = information as? [String: Any] ?? [:]
    let identifier = facts[kSecCodeInfoIdentifier as String] as? String
    let hashes = hashes(of: path)
    func finding(_ signer: Signer) -> Finding {
      Finding(signer: signer, identifier: identifier, hashes: hashes)
    }

    switch SecStaticCodeCheckValidity(code, flags, nil) {
    case errSecSuccess: break
    case errSecCSUnsigned: return finding(.nobody)
    case errSecCSSignatureFailed, errSecCSSignatureInvalid, errSecCSBadObjectFormat,
      errSecCSInfoPlistFailed, errSecCSBadNestedCode:
      return finding(.broken)
    // A certificate that is not trusted belongs to somebody that Apple does not know.
    case errSecCSReqFailed: return finding(.nobody)
    case let code where code == errSecCSUnsignedNestedCode: return finding(.nobody)
    case let code where isCertificate(code): return finding(.nobody)
    default: return finding(.unknown)
    }
    if holds(code, "anchor apple") { return finding(.apple) }
    guard let team = facts[kSecCodeInfoTeamIdentifier as String] as? String,
      team.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
      holds(code, "anchor apple generic")
    else { return finding(.nobody) }
    // Apple signs what comes from the App Store and TestFlight itself, so the team is not in the certificate.
    if holds(code, "certificate leaf[field.1.2.840.113635.100.6.1.9] exists")
      || holds(code, "certificate leaf[subject.CN] = \"TestFlight Beta Distribution\"")
    {
      return finding(.store(team: team))
    }
    guard holds(code, "certificate leaf[subject.OU] = \"\(team)\"") else { return finding(.nobody) }
    let certificates = facts[kSecCodeInfoCertificates as String] as? [SecCertificate]
    return finding(.developer(team: team, name: certificates?.first.flatMap(name)))
  }

  /// The hashes of the code in a file, one for each architecture.
  package static func hashes(of path: String) -> Set<[UInt8]> {
    let kinds = [CPU_TYPE_ARM64, CPU_TYPE_X86_64]
    return kinds.reduce(into: []) { found, kind in
      let wanted = [kSecCodeAttributeArchitecture: Int(kind)] as CFDictionary
      var code: SecStaticCode?
      var information: CFDictionary?
      // SAFETY: as above.
      guard
        unsafe SecStaticCodeCreateWithPathAndAttributes(
          URL(filePath: path) as CFURL, [], wanted, &code) == errSecSuccess, let code,
        unsafe SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
        let facts = information as? [String: Any]
      else { return }
      for hash in facts[kSecCodeInfoCdHashes as String] as? [Data] ?? [] {
        found.insert([UInt8](hash))
      }
    }
  }

  /// The hash of the code that `process` runs, from the documented interface. It only works while the process runs.
  static func hash(of process: Int32) -> [UInt8]? {
    var (running, file): (SecCode?, SecStaticCode?)
    var information: CFDictionary?
    let wanted = [kSecGuestAttributePid: Int(process)] as CFDictionary
    // SAFETY: as above.
    guard unsafe SecCodeCopyGuestWithAttributes(nil, wanted, [], &running) == errSecSuccess,
      let running, SecCodeCheckValidity(running, [], nil) == errSecSuccess,
      unsafe SecCodeCopyStaticCode(running, [], &file) == errSecSuccess, let file,
      unsafe SecCodeCopySigningInformation(file, [], &information) == errSecSuccess,
      let hash = (information as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
    else { return nil }
    return [UInt8](hash)
  }

  private static func holds(_ code: SecStaticCode, _ text: String) -> Bool {
    var requirement: SecRequirement?
    // SAFETY: as above.
    guard unsafe SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess
    else { return false }
    return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
  }

  private static func isCertificate(_ code: OSStatus) -> Bool {
    // The range of errors about trust, which `Security/cssmapple.h` calls CSSMERR_TP.
    (-2_147_409_920 ... -2_147_409_600).contains(code) || code == errSecNotTrusted
  }

  /// `Developer ID Application: Example Works Ltd (ABCDE12345)` is Example Works Ltd.
  private static func name(_ certificate: SecCertificate) -> String? {
    var text: CFString?
    // SAFETY: as above.
    guard unsafe SecCertificateCopyCommonName(certificate, &text) == errSecSuccess,
      let whole = text as String?
    else { return nil }
    return CertificateName.developer(in: whole)
  }
}
