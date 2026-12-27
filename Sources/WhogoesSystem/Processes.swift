package import Darwin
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

  private typealias Responsible = @convention(c) (Int32) -> Int32
  private static let responsible: Responsible? = {
    // SAFETY: the function takes and returns a process identifier. It is not in the headers, so it can be missing.
    guard
      let symbol = unsafe dlsym(
        UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
    else { return nil }
    return unsafe unsafeBitCast(symbol, to: Responsible.self)
  }()

  package static func origin(of process: Int32) -> RawSocket.Origin {
    RawSocket.Origin(
      path: path(of: process), starter: starter(of: process).flatMap { path(of: $0) })
  }

  /// The process that macOS holds responsible for `process`: the application behind a service, the terminal behind a
  /// command. Without one, its parent.
  private static func starter(of process: Int32) -> Int32? {
    if let found = responsible?(process), found > 1, found != process { return found }
    guard let parent = information(of: process)?.pbsi_ppid, parent > 1 else { return nil }
    return Int32(parent)
  }
}
