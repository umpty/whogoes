package import AppKit
import SwiftUI

/// The list of SwiftUI keeps the tab key among its own, so the window makes the step from one half to the other.
private final class Frame: NSWindow {
  override func sendEvent(_ event: NSEvent) {
    let keys = event.modifierFlags.intersection([.command, .control, .option, .shift])
    guard event.type == .keyDown, event.charactersIgnoringModifiers == "\t", keys.isEmpty,
      let list = firstResponder as? NSTableView, !(list is CopyingTable),
      let table = contentView.flatMap(Self.table)
    else {
      super.sendEvent(event)
      return
    }
    makeFirstResponder(table)
  }

  private static func table(in view: NSView) -> CopyingTable? {
    view as? CopyingTable ?? view.subviews.lazy.compactMap { table(in: $0) }.first
  }
}

/// The window: programs on the left, whom they talk to on the right. Its frame and its toolbar are those of AppKit,
/// which keeps their distances the same on every version of macOS.
@MainActor
package final class MonitorWindow: NSObject, NSToolbarDelegate, NSSearchFieldDelegate {
  package static let usual = NSSize(width: 1320, height: 680)
  private static let span = NSToolbarItem.Identifier("span")
  private static let search = NSToolbarItem.Identifier("search")

  package let window: NSWindow
  private let monitor: Monitor
  private let spans = NSSegmentedControl(
    labels: Span.allCases.map(\.rawValue), trackingMode: .selectOne, target: nil, action: nil)
  private let searchItem = NSSearchToolbarItem(itemIdentifier: search)

  package init(monitor: Monitor, actions: Actions, words: Words = Words()) {
    self.monitor = monitor
    let split = NSSplitViewController()
    let list = NSHostingController(
      rootView: ProgramList(monitor: monitor, actions: actions, words: words))
    let table = NSHostingController(
      rootView: PeerList(monitor: monitor, actions: actions, words: words))
    // The window decides how large they are, not what is in them.
    list.sizingOptions = []
    table.sizingOptions = []
    let sidebar = NSSplitViewItem(sidebarWithViewController: list)
    sidebar.minimumThickness = Theme.Size.sidebar.least
    sidebar.maximumThickness = Theme.Size.sidebar.most
    let content = NSSplitViewItem(viewController: table)
    content.minimumThickness = Theme.Size.least.width - Theme.Size.sidebar.usual
    split.addSplitViewItem(sidebar)
    split.addSplitViewItem(content)
    window = Frame(contentViewController: split)
    super.init()
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
    window.toolbarStyle = .unified
    window.minSize = Theme.Size.least
    window.isReleasedWhenClosed = false
    window.setContentSize(Self.usual)
    split.splitView.setPosition(Theme.Size.sidebar.usual, ofDividerAt: 0)
    let toolbar = NSToolbar(identifier: "monitor")
    toolbar.delegate = self
    toolbar.displayMode = .iconOnly
    toolbar.allowsUserCustomization = false
    window.toolbar = toolbar
    spans.target = self
    spans.action = #selector(chooseSpan)
    searchItem.searchField.delegate = self
    follow()
  }

  /// Shows in the title and the toolbar what the monitor shows.
  private func follow() {
    withObservationTracking {
      window.title = monitor.title
      spans.selectedSegment = Span.allCases.firstIndex(of: monitor.span) ?? 0
      let field = searchItem.searchField
      if field.stringValue != monitor.search { field.stringValue = monitor.search }
    } onChange: { [weak self] in
      Task { @MainActor in self?.follow() }
    }
  }

  @objc private func chooseSpan() { monitor.span = Span.allCases[spans.selectedSegment] }

  package func controlTextDidChange(_ notification: Notification) {
    monitor.search = searchItem.searchField.stringValue
  }

  package func find() { searchItem.beginSearchInteraction() }

  package func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, Self.span, .space, Self.search]
  }

  package func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    toolbarDefaultItemIdentifiers(toolbar)
  }

  package func toolbar(
    _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar: Bool
  ) -> NSToolbarItem? {
    switch identifier {
    case Self.span:
      let item = NSToolbarItem(itemIdentifier: identifier)
      item.label = "Time"
      item.view = spans
      // In a small window the search becomes its symbol before anything else goes.
      item.visibilityPriority = .high
      return item
    case Self.search:
      searchItem.label = "Search"
      searchItem.searchField.placeholderString = "Search"
      searchItem.preferredWidthForSearchField = Theme.Size.search
      return searchItem
    default: return nil
    }
  }
}
