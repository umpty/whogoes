import AppKit
import SwiftUI
import Testing
import WhogoesCore
import WhogoesInterface

@MainActor
struct ViewTests {
  @Test(arguments: [false, true]) func panel(isDark: Bool) async throws {
    let monitor = try await Made.monitor()
    let view = PanelView(monitor: monitor, actions: Made.actions, words: Made.words)
    #expect(try Pictures.draw(view, "panel", isDark: isDark).size.width == 320)
  }

  @Test func panel_without_connections() async throws {
    let empty = try await Made.monitor([])
    try Pictures.draw(
      PanelView(monitor: empty, actions: Made.actions, words: Made.words), "panel-empty",
      isDark: false)
    let blind = try await Made.monitor([], sight: .nothing)
    try Pictures.draw(
      PanelView(monitor: blind, actions: Made.actions, words: Made.words), "panel-blind",
      isDark: true)
  }

  @Test(arguments: [false, true]) func window(isDark: Bool) async throws {
    let monitor = try await Made.monitor()
    let window = MonitorWindow(monitor: monitor, actions: Made.actions, words: Made.words)
    try Pictures.draw(window.window, "window", isDark: isDark)
    try Pictures.draw(
      ProgramList(monitor: monitor, actions: Made.actions, words: Made.words).listStyle(.inset),
      "programs", size: CGSize(width: 264, height: 480), isDark: isDark)
    monitor.selection = Made.program("Tidemark Browser").id
    await monitor.load(at: Made.noon)
    window.window.setContentSize(NSSize(width: 1320, height: 480))
    try Pictures.draw(window.window, "window-program", isDark: isDark)
    #expect(window.window.title == "Tidemark Browser")
    window.window.setContentSize(window.window.minSize)
    try Pictures.draw(window.window, "window-small", isDark: isDark)
  }

  private func table(in view: NSView) -> NSTableView? {
    if let table = view as? NSTableView, table.numberOfColumns == 8 { return table }
    return view.subviews.lazy.compactMap { self.table(in: $0) }.first
  }

  private func texts(_ table: NSTableView, _ column: Int) -> [String] {
    (0..<table.numberOfRows).compactMap {
      let cell = table.view(atColumn: column, row: $0, makeIfNecessary: true) as? NSTableCellView
      // SAFETY: the cell holds its label.
      return unsafe cell?.textField?.stringValue
    }
  }

  @Test func the_table_sorts_copies_and_follows() async throws {
    let monitor = try await Made.monitor()
    var copied: [String] = []
    var actions = Made.actions
    actions.copy = { copied.append($0) }
    let window = MonitorWindow(monitor: monitor, actions: actions, words: Made.words)
    try Pictures.draw(window.window, "table", isDark: false)
    let table = try #require(window.window.contentView.flatMap(table))
    #expect(table.numberOfRows == Made.day.count)
    table.sortDescriptors = [NSSortDescriptor(key: "received", ascending: false)]
    #expect(texts(table, 4).prefix(2) == ["1.8 GB", "312 MB"])
    table.selectRowIndexes([0, 1], byExtendingSelection: false)
    #expect(table.tryToPerform(#selector(NSText.copy(_:)), with: nil))
    #expect(copied == ["198.51.100.7\n203.0.113.140"])
    monitor.search = "songbird"
    await monitor.load(at: Made.noon)
    try Pictures.draw(window.window, "table", isDark: false)
    #expect(texts(table, 1) == ["Songbird Station"])
    #expect(table.selectedRowIndexes == [0])
  }

  /// Each new view costs time, and AppKit never gives back all of it.
  @Test func a_new_order_makes_no_new_views() async throws {
    let monitor = try await Made.monitor()
    let window = MonitorWindow(monitor: monitor, actions: Made.actions, words: Made.words)
    try Pictures.draw(window.window, "table", isDark: false)
    let table = try #require(window.window.contentView.flatMap(table))
    func cells() -> [ObjectIdentifier] {
      (0..<table.numberOfRows).flatMap { row in
        (0..<8).compactMap {
          table.view(atColumn: $0, row: row, makeIfNecessary: false).map(ObjectIdentifier.init)
        }
      }
    }
    let before = cells()
    let names = texts(table, 1)
    #expect(before.count >= 8 * 13)
    table.selectRowIndexes([0], byExtendingSelection: false)
    for key in ["received", "address", "program", "sent"] {
      table.sortDescriptors = [NSSortDescriptor(key: key, ascending: true)]
      try Pictures.draw(window.window, "table", isDark: false)
    }
    #expect(cells() == before)
    #expect(texts(table, 1) != names)
    #expect(texts(table, 1).sorted() == names.sorted())
    #expect(table.selectedRowIndexes.count == 1)
    #expect(table.selectedRowIndexes.first.map { texts(table, 1)[$0] } == names[0])
  }

  @Test(arguments: [false, true]) func settings(isDark: Bool) throws {
    let defaults = try #require(UserDefaults(suiteName: "whogoes-\(UUID().uuidString)"))
    let preferences = Preferences(defaults: defaults, login: FakeLogin())
    try Pictures.draw(SettingsView(preferences: preferences) {}, "settings", isDark: isDark)
  }
}
