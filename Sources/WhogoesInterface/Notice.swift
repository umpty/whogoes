package import Foundation
package import WhogoesCore
package import WhogoesStorage

/// One message about what is new, however much that is.
package struct Notice: Equatable, Sendable {
  package let title: String
  package let text: String
  /// The program to show when somebody clicks. Missing when there are more.
  package let program: Program.ID?

  /// In the first day everything is new, so nothing is worth a message.
  private static let learning: TimeInterval = 86_400
  private static let named = 3

  package init?(_ news: News, entries: [Entry], began: Date?, now: Date) {
    let changed = news.programs.filter { news.changes[$0.id] != nil }
    if let program = changed.first {
      let former = news.changes[program.id].map(Words.signer) ?? ""
      self.init(
        title: "\(program.name) has another signer",
        text: "Was \(former), now \(Words.signer(program.signer))",
        program: changed.count == 1 ? program.id : nil)
      return
    }
    guard let began, now.timeIntervalSince(began) > Self.learning else { return nil }
    // Who only talks to this network, or listens, is no news to anybody.
    let outside = news.programs.filter { program in
      entries.contains {
        $0.program.id == program.id && !$0.isIncoming
          && $0.peer.address.map { Reach($0) == .internet } ?? false
      }
    }
    guard let first = outside.first else { return nil }
    guard outside.count > 1 else {
      let peers = entries.filter { $0.program.id == first.id }.compactMap(\.peer.address)
      self.init(
        title: "\(first.name) is new",
        text: "\(Words.signer(first.signer))\nConnects to \(peers.first.map { "\($0)" } ?? "")",
        program: first.id)
      return
    }
    let more = outside.count > Self.named ? " and \(outside.count - Self.named) more" : ""
    self.init(
      title: "\(outside.count) programs are new",
      text: outside.prefix(Self.named).map(\.name).joined(separator: ", ") + more, program: nil)
  }

  private init(title: String, text: String, program: Program.ID?) {
    self.title = title
    self.text = text
    self.program = program
  }
}
