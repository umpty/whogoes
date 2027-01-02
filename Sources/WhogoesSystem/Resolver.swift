import Darwin
package import Foundation
package import WhogoesCore

/// Finds the program behind a process, and remembers it.
package final class Resolver {
  package struct Found: Sendable, Equatable {
    package let program: Program
    package let via: String?
  }

  /// What a finding is about, so that a program that was replaced is looked at again. An application is looked at
  /// through the files that its signature begins with.
  private struct File: Hashable {
    let path: String
    let marks: [Mark]
  }

  /// The date of the content can be set by anybody. The one of the change cannot.
  private struct Mark: Hashable {
    let device: Int32
    let number: UInt64
    let size: Int64
    let changed: [Int]

    init?(_ path: String) {
      var facts = stat()
      // SAFETY: the call fills the structure, and it is only used after that.
      guard unsafe stat(path, &facts) == 0 else { return nil }
      device = facts.st_dev
      number = facts.st_ino
      size = facts.st_size
      let (content, change) = (facts.st_mtimespec, facts.st_ctimespec)
      changed = [content.tv_sec, content.tv_nsec, change.tv_sec, change.tv_nsec]
    }
  }

  private struct Known {
    let name: String
    let origin: RawSocket.Origin
    let found: Found
  }

  private struct Look {
    let finding: Signatures.Finding
    let date: Date
  }

  /// How long a finding counts that may be about a file which is just being replaced.
  private static let again: TimeInterval = 30
  private static let most = 2000

  private var known: [Int32: Known] = [:]
  private var signatures: [File: Look] = [:]
  private var names: [String: String] = [:]
  /// Code that was once compared with its file. It stays proven when the file is replaced.
  private var proven: [[UInt8]: Signatures.Finding] = [:]
  /// Who an application was when its signature was whole, for the moment in which it is being replaced.
  private var wholes: [String: Signatures.Finding] = [:]

  private let parts: Undocumented

  package init(using parts: Undocumented = Undocumented()) { self.parts = parts }

  package func find(_ socket: RawSocket, at date: Date = Date()) -> Found {
    let before = known[socket.process]
    let origin = socket.origin ?? Processes.origin(of: socket.process, using: parts)
    if let before, before.name == socket.name {
      // A process that ended keeps what was known of it.
      let isSame = before.origin == origin || origin.path == nil
      if isSame, before.found.program.signer != .unknown, before.found.program.signer != .broken {
        return before.found
      }
    }
    let found = look(origin, process: socket.process, name: socket.name, at: date)
    known[socket.process] = Known(name: socket.name, origin: origin, found: found)
    return found
  }

  /// Forgets processes that have no socket any more.
  package func keep(only processes: Set<Int32>) {
    known = known.filter { processes.contains($0.key) }
    if signatures.count > Self.most { signatures = [:] }
    if proven.count > Self.most { proven = [:] }
  }

  private func look(_ origin: RawSocket.Origin, process: Int32, name: String, at date: Date)
    -> Found
  {
    guard let path = origin.path else {
      let program = Program(
        name: name.isEmpty ? "Process \(process)" : name, path: nil, signer: .unknown,
        identifier: nil)
      return Found(program: program, via: nil)
    }
    let own = program(at: path, origin.code, date)
    let starter = origin.starter.map { program(at: $0, origin.starterCode, date) }
    // What a program says about its arguments counts only when it really is an interpreter.
    if let script = origin.script, own.signer.isProven || own.signer == .homebrew {
      let program = Program(
        name: Self.name(of: script), path: script, signer: .nobody, identifier: nil)
      return Found(program: program, via: own.name)
    }
    guard let starter, starter.id != own.id else { return Found(program: own, via: nil) }
    // A service of macOS that works for an application, such as the one that loads its pages.
    if Self.isService(path), own.signer == .apple, Self.application(of: starter.path ?? "") != nil {
      return Found(program: starter, via: own.name)
    }
    return Found(program: own, via: starter.name)
  }

  private static func isService(_ path: String) -> Bool {
    path.hasPrefix("/System/") && path.contains(".xpc/Contents/MacOS/")
  }

  /// The outermost application that holds `path`.
  package static func application(of path: String) -> String? {
    guard let end = path.firstRange(of: ".app/")?.lowerBound else {
      return path.hasSuffix(".app") ? path : nil
    }
    return "\(path[..<end]).app"
  }

  private func program(at path: String, _ code: RawSocket.Code, _ date: Date) -> Program {
    let own = judge(code, at: path, date)
    guard let place = Self.application(of: path) else { return program(place: path, finding: own) }
    var whole = label(finding(of: place, date), place)
    if whole.isFinal { wholes[place] = whole } else { whole = wholes[place] ?? whole }
    // Something that others put into an application, or that was changed, does not speak for it.
    return Self.isOne(own.signer, with: whole.signer)
      ? program(place: place, finding: whole) : program(place: path, finding: own)
  }

  private static func isOne(_ helper: Signer, with application: Signer) -> Bool {
    switch helper {
    case .unknown, .broken: false
    default:
      helper == application || (helper.team != nil && helper.team == application.team)
    }
  }

  /// Who signed the code that runs. The file at its path may be another one by now, so it only counts when it has the
  /// hash that the kernel names. In every other case the kernel itself has to know, or nobody does.
  private func judge(_ code: RawSocket.Code, at path: String, _ date: Date) -> Signatures.Finding {
    let hash = code.hash ?? (code.signer == .nobody ? nil : code.process.flatMap(Signatures.hash))
    if let hash, let known = proven[hash] { return known }
    let file = finding(of: path, date)
    if let hash, file.hashes.contains(hash) {
      if file.signer.isProven { proven[hash] = file }
      return label(file, path)
    }
    switch code.signer {
    case .nobody where file.signer == .nobody: return label(file, path)
    case .developer(let team, _):
      return .init(signer: .developer(team: team, name: names[team]), identifier: code.identifier)
    case .apple, .store: return .init(signer: code.signer, identifier: code.identifier)
    default: return .init(signer: .unknown, identifier: nil)
    }
  }

  private func label(_ found: Signatures.Finding, _ path: String) -> Signatures.Finding {
    found.signer == .nobody && Self.isHomebrew(path)
      ? .init(signer: .homebrew, identifier: found.identifier) : found
  }

  private func program(place: String, finding: Signatures.Finding) -> Program {
    Program(
      name: Self.name(of: place, identifier: finding.identifier), path: place,
      signer: finding.signer, identifier: finding.identifier)
  }

  private static func name(of place: String, identifier: String? = nil) -> String {
    let file = place.split(separator: "/").last.map(String.init) ?? place
    if file.hasSuffix(".app") { return String(file.dropLast(4)) }
    // Some programs lie under their version, such as `versions/2.1.353`.
    if file.contains("."), file.allSatisfy({ $0.isNumber || $0 == "." }),
      let last = identifier?.split(separator: ".").last
    {
      return String(last)
    }
    return file
  }

  /// `/opt/homebrew/Cellar/<formula>/<version>/` with the receipt that Homebrew leaves there.
  package static func isHomebrew(
    _ path: String, homes: [String] = ["/opt/homebrew", "/usr/local"]
  ) -> Bool {
    let parts = path.split(separator: "/")
    guard let cellar = parts.firstIndex(of: "Cellar"), cellar + 3 < parts.count,
      homes.contains("/" + parts[..<cellar].joined(separator: "/"))
    else { return false }
    let folder = "/" + parts[...(cellar + 2)].joined(separator: "/")
    return FileManager.default.fileExists(atPath: "\(folder)/INSTALL_RECEIPT.json")
  }

  private static func parts(of path: String) -> [String] {
    guard path.hasSuffix(".app") else { return [path] }
    let inner = "\(path)/Contents"
    let facts = NSDictionary(contentsOfFile: "\(inner)/Info.plist")
    let main = facts?["CFBundleExecutable"] as? String ?? ""
    return [
      path, "\(inner)/Info.plist", "\(inner)/_CodeSignature/CodeResources",
      "\(inner)/MacOS/\(main)",
    ]
  }

  private func finding(of path: String, _ date: Date) -> Signatures.Finding {
    let file = File(path: path, marks: Self.parts(of: path).compactMap(Mark.init))
    if let look = signatures[file],
      look.finding.isFinal || date.timeIntervalSince(look.date) < Self.again
    {
      return look.finding
    }
    let finding = Signatures.find(path)
    if case .developer(let team, let name?) = finding.signer { names[team] = name }
    signatures[file] = Look(finding: finding, date: date)
    return finding
  }
}
