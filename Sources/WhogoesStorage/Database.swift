import Foundation
import SQLite3

/// A value in a row.
enum Value: Equatable {
  case null
  case integer(Int64)
  case text(String)

  var integer: Int64? { if case .integer(let value) = self { value } else { nil } }
  var text: String? { if case .text(let value) = self { value } else { nil } }

  init(_ text: String?) { self = text.map { .text($0) } ?? .null }
  init(_ number: UInt64) { self = .integer(Int64(clamping: number)) }
  init(_ date: Date) { self = .integer(Int64(date.timeIntervalSince1970)) }
}

package struct StorageError: Error, CustomStringConvertible {
  package let description: String
  /// Whether the file is not a history that can ever be read.
  package let isDamaged: Bool
}

/// The part of SQLite that is needed.
///
/// SAFETY: the handle never leaves this class, and an actor owns the class.
@safe
final class Database {
  private var handle: OpaquePointer?

  init(path: String, isReadOnly: Bool) throws {
    let flags =
      isReadOnly
      ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
    // SAFETY: SQLite copies the path, and gives back a handle that is closed in deinit, also after an error.
    let code = unsafe sqlite3_open_v2(path, &handle, flags, nil)
    guard code == SQLITE_OK else { throw failure(code) }
    // SAFETY: the handle is open.
    unsafe sqlite3_busy_timeout(handle, 5000)
  }

  deinit { close() }

  /// SQLite removes files by their name when it closes, so this comes before another file gets that name.
  func close() {
    // SAFETY: every statement was finished in `run`. Without a handle the call does nothing.
    unsafe sqlite3_close_v2(handle)
    unsafe handle = nil
  }

  /// Runs one statement and returns its rows.
  @discardableResult
  func run(_ sql: String, _ values: [Value] = []) throws -> [[Value]] {
    // SAFETY: only compared.
    guard unsafe handle != nil else {
      throw StorageError(description: "History: closed", isDamaged: false)
    }
    var statement: OpaquePointer?
    // SAFETY: SQLite copies the text. The statement is finished before this function returns.
    let code = unsafe sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
    guard code == SQLITE_OK else { throw failure(code) }
    // SAFETY: as above.
    defer { unsafe sqlite3_finalize(statement) }
    for (place, value) in values.enumerated() {
      let place = Int32(place + 1)
      let code: Int32
      switch value {
      // SAFETY: the statement is valid, and the marker of -1 makes SQLite copy the text.
      case .null: code = unsafe sqlite3_bind_null(statement, place)
      case .integer(let number): code = unsafe sqlite3_bind_int64(statement, place, number)
      case .text(let text):
        code = unsafe sqlite3_bind_text(
          statement, place, text, Int32(text.utf8.count),
          unsafeBitCast(-1, to: sqlite3_destructor_type.self))
      }
      guard code == SQLITE_OK else { throw failure(code) }
    }
    var rows: [[Value]] = []
    while true {
      // SAFETY: the statement is valid.
      let code = unsafe sqlite3_step(statement)
      if code == SQLITE_DONE { return rows }
      guard code == SQLITE_ROW else { throw failure(code) }
      // SAFETY: the statement stands on a row, and texts are copied before the next step.
      rows.append(
        (0..<(unsafe sqlite3_column_count(statement))).map { column in
          switch unsafe sqlite3_column_type(statement, column) {
          case SQLITE_INTEGER: .integer(unsafe sqlite3_column_int64(statement, column))
          case SQLITE_NULL: .null
          default:
            Value(unsafe sqlite3_column_text(statement, column).map { unsafe String(cString: $0) })
          }
        })
    }
  }

  /// All of `work` happens, or nothing.
  @discardableResult
  func transaction<Result>(_ work: () throws -> Result) throws -> Result {
    try run("BEGIN IMMEDIATE")
    do {
      let result = try work()
      try run("COMMIT")
      return result
    } catch {
      _ = try? run("ROLLBACK")
      throw error
    }
  }

  private func failure(_ code: Int32) -> StorageError {
    // SAFETY: the text belongs to the handle and is copied. Without a handle SQLite explains the code.
    let text = unsafe String(cString: sqlite3_errmsg(handle))
    return StorageError(
      description: "History: \(text)",
      isDamaged: code & 0xff == SQLITE_CORRUPT || code & 0xff == SQLITE_NOTADB)
  }
}
