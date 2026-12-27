package import Foundation

package enum DamagedHistory {
  /// Gives a history that cannot be read another name, so that it is not lost and a new one can begin.
  package static func putAside(_ file: URL, at date: Date) throws {
    let mark = date.formatted(.iso8601.timeSeparator(.omitted).dateSeparator(.omitted))
    for ending in ["", "-wal", "-shm"] {
      let part = file.path + ending
      guard FileManager.default.fileExists(atPath: part) else { continue }
      try FileManager.default.moveItem(
        atPath: part, toPath: "\(file.path).damaged-\(mark)\(ending)")
    }
  }
}
