package import Foundation

/// What can be seen at the moment.
package enum Sight: String, Sendable, Equatable {
  /// Nothing was read yet.
  case starting
  /// All programs, also those of the system.
  case everything
  /// Only what the exact source tells: programs of this user, without those that have a network stack of their own.
  case partly
  case nothing
}

/// Something that sees connections and tells what was added.
package protocol Watching: Sendable {
  func start() async
  func stop() async
  /// What was added since the last call.
  func take(at date: Date) async -> Watched
}

package struct Watched: Sendable {
  package var entries: [Entry]
  package var open: [Ledger.Key: Int]
  package var sight: Sight
  /// Lines of the last look that could not be read, so that a connection may be missing.
  package var unread: Int

  package init(
    entries: [Entry] = [], open: [Ledger.Key: Int] = [:], sight: Sight, unread: Int = 0
  ) {
    self.entries = entries
    self.open = open
    self.sight = sight
    self.unread = unread
  }
}
