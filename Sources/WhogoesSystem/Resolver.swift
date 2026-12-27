package import Foundation
package import WhogoesCore

/// Finds the program behind a process, and remembers it.
package final class Resolver {
  package struct Found: Sendable, Equatable {
    package let program: Program
    package let via: String?
  }

  /// Which file it was, so that a program that was replaced is looked at again.
  private struct File: Hashable {
    let path: String
    let number: UInt64
    let changed: Date?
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
  }

  private func look(_ origin: RawSocket.Origin, process: Int32, name: String, at date: Date)
    -> Found
  {
    guard let path = origin.path else {
      let program = Program(
        name: name.isEmpty ? "Process \(process)" : name, path: nil, signer: origin.kernel,
        identifier: nil)
      return Found(program: program, via: nil)
    }
    var own = program(at: path, kernel: origin.kernel, date)
    let starter = origin.starter.map { program(at: $0, kernel: .unknown, date) }
    if let script = origin.script {
      let interpreter = own.name
      own = Program(
        name: Self.name(of: script), path: script,
        signer: Self.isHomebrew(script) ? .homebrew : .nobody,
        identifier: nil)
      return Found(program: own, via: interpreter)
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

  private func program(at path: String, kernel: Signer, _ date: Date) -> Program {
    guard let place = Self.application(of: path) else {
      return program(place: path, finding: settle(finding(of: path, date), kernel, path))
    }
    let whole = finding(of: place, date)
    // Something that others put into an application does not speak for it.
    if case .developer(let team, _) = kernel, let owner = whole.signer.team, owner != team {
      return program(place: path, finding: settle(finding(of: path, date), kernel, path))
    }
    return program(place: place, finding: settle(whole, kernel, place))
  }

  /// A file that is gone or half replaced says nothing about the process that still runs. The kernel does.
  private func settle(_ found: Signatures.Finding, _ kernel: Signer, _ path: String)
    -> Signatures.Finding
  {
    switch found.signer {
    case .unknown, .broken:
      guard kernel != .unknown else { return found }
      if case .developer(let team, _) = kernel {
        return .init(
          signer: .developer(team: team, name: names[team]), identifier: found.identifier)
      }
      return .init(signer: kernel, identifier: found.identifier)
    case .nobody where Self.isHomebrew(path):
      return .init(signer: .homebrew, identifier: found.identifier)
    default: return found
    }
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

  private func finding(of path: String, _ date: Date) -> Signatures.Finding {
    let facts = try? FileManager.default.attributesOfItem(atPath: path)
    // The folder of an application stays the same when something inside of it is replaced.
    let inner = try? FileManager.default.attributesOfItem(
      atPath: "\(path)/Contents/_CodeSignature/CodeResources")
    let file = File(
      path: path, number: (facts?[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0,
      changed: (inner ?? facts)?[.modificationDate] as? Date)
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
