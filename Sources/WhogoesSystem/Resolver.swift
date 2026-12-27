import Foundation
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

  private var known: [Int32: Known] = [:]
  private var signatures: [File: Signatures.Finding] = [:]

  package init() {}

  package func find(_ socket: RawSocket) -> Found {
    let before = known[socket.process]
    let origin = socket.origin ?? Processes.origin(of: socket.process)
    if let before, before.name == socket.name {
      // A process that ended keeps what was known of it.
      if before.origin == origin || origin.path == nil { return before.found }
    }
    let found = look(origin, process: socket.process, name: socket.name)
    known[socket.process] = Known(name: socket.name, origin: origin, found: found)
    return found
  }

  /// Forgets processes that have no socket any more.
  package func keep(only processes: Set<Int32>) {
    known = known.filter { processes.contains($0.key) }
  }

  private func look(_ origin: RawSocket.Origin, process: Int32, name: String) -> Found {
    guard let path = origin.path else {
      let program = Program(
        name: name.isEmpty ? "Process \(process)" : name, path: nil, signer: .unknown,
        identifier: nil)
      return Found(program: program, via: nil)
    }
    let own = program(at: path)
    guard let starter = origin.starter.map(program(at:)), starter.id != own.id else {
      return Found(program: own, via: nil)
    }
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

  package func program(at path: String) -> Program {
    let place = Self.application(of: path) ?? path
    let signature = signature(of: place)
    return Program(
      name: Self.name(of: place), path: place, signer: signature.signer,
      identifier: signature.identifier)
  }

  private static func name(of place: String) -> String {
    let file = place.split(separator: "/").last.map(String.init) ?? place
    guard file.hasSuffix(".app") else { return file }
    return String(file.dropLast(4))
  }

  private func signature(of path: String) -> Signatures.Finding {
    let facts = try? FileManager.default.attributesOfItem(atPath: path)
    let file = File(
      path: path, number: (facts?[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0,
      changed: facts?[.modificationDate] as? Date)
    if let known = signatures[file] { return known }
    let finding = Signatures.find(path)
    signatures[file] = finding
    return finding
  }
}
