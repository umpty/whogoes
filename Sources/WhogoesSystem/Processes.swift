package import Darwin
import Foundation
package import WhogoesCore

/// What the system tells everybody about a process.
package enum Processes {
  package static func path(of process: Int32) -> String? {
    var buffer = [UInt8](repeating: 0, count: Int(4 * MAXPATHLEN))
    // SAFETY: the size is that of the buffer.
    let length = unsafe proc_pidpath(process, &buffer, UInt32(buffer.count))
    guard length > 0 else { return nil }
    return String(decoding: buffer[..<Int(length)], as: UTF8.self)
  }

  package static func user(of process: Int32) -> uid_t? {
    information(of: process)?.pbsi_uid
  }

  private static func information(of process: Int32) -> proc_bsdshortinfo? {
    var information = proc_bsdshortinfo()
    let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
    // SAFETY: the size is that of the structure, and it is only used when all of it was filled.
    let filled = unsafe proc_pidinfo(process, PROC_PIDT_SHORTBSDINFO, 0, &information, size)
    return filled == size ? information : nil
  }

  package static func origin(of process: Int32, using parts: Undocumented = Undocumented())
    -> RawSocket.Origin
  {
    let path = path(of: process)
    return RawSocket.Origin(
      path: path,
      starter: starter(of: process, asksWhoIsResponsible: parts.responsible).flatMap {
        Self.path(of: $0)
      },
      script: path.flatMap { Interpreter.isOne($0) ? script(of: process) : nil },
      kernel: parts.signer ? signer(of: process) : .unknown)
  }

  private typealias Responsible = @convention(c) (Int32) -> Int32
  private static let responsible: Responsible? = {
    // SAFETY: the function takes and returns a process identifier. It is not in the headers, so it can be missing.
    unsafe find("responsibility_get_pid_responsible_for_pid").map {
      unsafe unsafeBitCast($0, to: Responsible.self)
    }
  }()

  private static func find(_ name: String) -> UnsafeMutableRawPointer? {
    // SAFETY: -2 stands for everything that is loaded already.
    unsafe dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
  }

  /// The process that macOS holds responsible for `process`: the application behind a service, the terminal behind a
  /// command. Without one, its parent.
  private static func starter(of process: Int32, asksWhoIsResponsible: Bool) -> Int32? {
    if asksWhoIsResponsible, let found = responsible?(process), found > 1, found != process {
      return found
    }
    guard let parent = information(of: process)?.pbsi_ppid, parent > 1 else { return nil }
    return Int32(parent)
  }

  private typealias Ask = @convention(c) (Int32, UInt32, UnsafeMutableRawPointer, Int) -> Int32
  private static let ask: Ask? = {
    // SAFETY: the kernel call about signatures, which Security uses as well. It is not in the headers.
    unsafe find("csops").map { unsafe unsafeBitCast($0, to: Ask.self) }
  }()

  private enum Question {
    static let status: UInt32 = 0
    static let team: UInt32 = 14
    static let isValid: UInt32 = 0x1
    static let isPlatform: UInt32 = 0x400_0000
  }

  /// The kernel only knows the team when the chain of certificates leads to Apple. About processes of others it may
  /// say nothing.
  private static func signer(of process: Int32) -> Signer {
    guard let ask = unsafe ask else { return .unknown }
    var flags: UInt32 = 0
    // SAFETY: the size is that of the number.
    guard unsafe ask(process, Question.status, &flags, 4) == 0, flags & Question.isValid != 0 else {
      return .unknown
    }
    if flags & Question.isPlatform != 0 { return .apple }
    var bytes = [UInt8](repeating: 0, count: 128)
    // SAFETY: the size is that of the buffer.
    guard unsafe ask(process, Question.team, &bytes, bytes.count) == 0 else { return .unknown }
    // Eight bytes with the kind and the length come first.
    let team = String(decoding: bytes.dropFirst(8).prefix { $0 != 0 }, as: UTF8.self)
    return team.isEmpty ? .unknown : .developer(team: team, name: nil)
  }

  private static func script(of process: Int32) -> String? {
    guard let word = arguments(of: process).flatMap(Interpreter.script), !word.isEmpty else {
      return nil
    }
    let path = word.hasPrefix("/") ? word : folder(of: process).map { "\($0)/\(word)" }
    guard let path else { return nil }
    let whole = URL(filePath: path).resolvingSymlinksInPath().path
    return FileManager.default.fileExists(atPath: whole) ? whole : nil
  }

  private static func folder(of process: Int32) -> String? {
    var places = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    // SAFETY: the size is that of the structure, and it is only used when all of it was filled.
    guard unsafe proc_pidinfo(process, PROC_PIDVNODEPATHINFO, 0, &places, size) == size else {
      return nil
    }
    // SAFETY: the kernel ends the path with a zero, inside of its array.
    return withUnsafeBytes(of: &places.pvi_cdir.vip_path) { bytes in
      unsafe String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
  }

  /// Only processes of the same user tell their arguments.
  private static func arguments(of process: Int32) -> [String]? {
    var name = [CTL_KERN, KERN_PROCARGS2, process]
    var size = 0
    // SAFETY: the number of names is that of the array, and the second call gets a buffer of the size it asked for.
    guard unsafe sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4, size < 4 << 20 else {
      return nil
    }
    var bytes = [UInt8](repeating: 0, count: size)
    guard unsafe sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return nil }
    let count = Int(bytes[0]) | Int(bytes[1]) << 8
    // The number of arguments, the path, zeros to fill up, then the arguments.
    let rest = bytes[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
    return rest.split(separator: 0, maxSplits: count, omittingEmptySubsequences: false)
      .prefix(count).map { String(decoding: $0, as: UTF8.self) }
  }
}
