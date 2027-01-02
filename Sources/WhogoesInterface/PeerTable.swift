import AppKit
import SwiftUI
import WhogoesCore
import WhogoesStorage

/// The connections as a table of AppKit. It follows a list that changes all the time by touching only the rows that are
/// in sight and changed. The table of SwiftUI made all of them again, and kept a little each time.
struct PeerTable: NSViewRepresentable {
  let rows: [PeerRow]
  /// Which column stands beside the address: the program, or its helper when one program is chosen.
  let showsProgram: Bool
  let words: Words
  let copy: (String) -> Void

  enum Column: String, CaseIterable {
    case address, program, received, sent, last, owner, port, first

    var width: (least: CGFloat, usual: CGFloat) {
      switch self {
      case .address: (108, 168)
      case .program: (72, 136)
      case .owner: (72, 152)
      case .port: (72, 88)
      case .received, .sent: (60, 76)
      case .last, .first: (80, 104)
      }
    }

    var isFigure: Bool { [.received, .sent, .last, .first].contains(self) }

    func title(showsProgram: Bool) -> String {
      switch self {
      case .address: "Address"
      case .program: showsProgram ? "Program" : "Via"
      case .owner: "Owner"
      case .port: "Port"
      case .received: "Received"
      case .sent: "Sent"
      case .last: "Last Seen"
      case .first: "First Seen"
      }
    }

    func isBefore(_ first: PeerRow, _ second: PeerRow, showsProgram: Bool) -> Bool {
      switch self {
      case .address: first.address < second.address
      case .program:
        showsProgram ? first.program < second.program : first.via < second.via
      case .owner: first.owner < second.owner
      case .port: first.port < second.port
      case .received: first.received < second.received
      case .sent: first.sent < second.sent
      case .last: first.order < second.order
      case .first: first.peer.first < second.peer.first
      }
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(copy: copy) }

  func makeNSView(context: Context) -> NSScrollView { context.coordinator.makeView() }

  func updateNSView(_ view: NSScrollView, context: Context) {
    context.coordinator.update(rows, showsProgram: showsProgram, words: words)
  }

  @MainActor
  final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private let table = CopyingTable()
    private let copy: (String) -> Void
    private var rows: [PeerRow] = []
    private var latest: [PeerRow] = []
    private var order = SteadyOrder<Int64>()
    private var showsProgram = true
    private var words = Words()

    init(copy: @escaping (String) -> Void) {
      self.copy = copy
      super.init()
    }

    func makeView() -> NSScrollView {
      for column in Column.allCases {
        let made = NSTableColumn(identifier: .init(column.rawValue))
        made.minWidth = column.width.least
        made.width = column.width.usual
        made.headerCell.alignment = column.isFigure ? .right : .left
        made.sortDescriptorPrototype = NSSortDescriptor(
          key: column.rawValue, ascending: !column.isFigure)
        table.addTableColumn(made)
      }
      table.style = .inset
      table.usesAlternatingRowBackgroundColors = true
      table.allowsMultipleSelection = true
      table.columnAutoresizingStyle = .noColumnAutoresizing
      table.rowHeight = Theme.Space.wide
      table.sortDescriptors = [NSSortDescriptor(key: Column.last.rawValue, ascending: false)]
      table.dataSource = self
      table.delegate = self
      table.copies = { [weak self] in self?.copyChosen() }
      table.setAccessibilityLabel("Connections")
      let menu = NSMenu()
      let item = NSMenuItem(
        title: "Copy Address", action: #selector(copyClicked), keyEquivalent: "")
      item.target = self
      menu.addItem(item)
      table.menu = menu
      table.intercellSpacing.width = Theme.Space.medium
      let scroll = FittingScroll()
      scroll.fit = { [weak self] in self?.fit($0) }
      scroll.documentView = table
      scroll.hasVerticalScroller = true
      scroll.hasHorizontalScroller = true
      scroll.autohidesScrollers = true
      return scroll
    }

    /// In a narrow window the columns up to the time shrink, so that the amounts need no scrolling.
    private func fit(_ room: CGFloat) {
      let shown = Array(zip(table.tableColumns, Column.allCases).prefix { $0.1 != .owner })
      guard let end = shown.indices.last else { return }
      let taken = shown.reduce(0) { $0 + $1.0.width }
      let free = room - (table.rect(ofColumn: end).maxX - taken) - Theme.Space.small
      let least = shown.reduce(0) { $0 + $1.1.width.least }
      let usual = shown.reduce(0) { $0 + $1.1.width.usual }
      let share = min(1, max(0, (free - least) / (usual - least)))
      for (made, column) in shown {
        made.width = (column.width.least + share * (column.width.usual - column.width.least))
          .rounded(.down)
      }
    }

    func update(_ latest: [PeerRow], showsProgram: Bool, words: Words) {
      self.latest = latest
      self.words = words
      self.showsProgram = showsProgram
      for (made, column) in zip(table.tableColumns, Column.allCases) {
        let title = column.title(showsProgram: showsProgram)
        if made.title != title { made.title = title }
      }
      show(isHeld: isPointed)
    }

    /// Rows do not run away from somebody who points at them.
    private var isPointed: Bool {
      // SAFETY: the window is asked for and used in one turn, while it holds the table.
      guard let window = unsafe table.window, window.isVisible else { return false }
      let place = table.convert(window.mouseLocationOutsideOfEventStream, from: nil)
      return table.visibleRect.contains(place)
    }

    /// The views of the rows are places that stay, and what is in them changes. A table that is loaded again makes new
    /// ones each time, which took a fifth of a core, and AppKit keeps a little of every text field that it ever made.
    private func show(isHeld: Bool) {
      let next = order.arrange(sorted(latest), isHeld: isHeld)
      let before = rows
      rows = next
      let chosen = Set(table.selectedRowIndexes.compactMap { before[safe: $0]?.id })
      if before.count != next.count { table.noteNumberOfRowsChanged() }
      let places = IndexSet(next.indices.filter { chosen.contains(next[$0].id) })
      if places != table.selectedRowIndexes {
        table.selectRowIndexes(places, byExtendingSelection: false)
      }
      table.enumerateAvailableRowViews { _, row in
        guard let content = next[safe: row], before[safe: row] != content else { return }
        for (place, column) in Column.allCases.enumerated() {
          guard
            let cell = table.view(atColumn: place, row: row, makeIfNecessary: false) as? Cell
          else { continue }
          fill(cell, column, content)
        }
      }
    }

    private func sorted(_ rows: [PeerRow]) -> [PeerRow] {
      guard let wish = table.sortDescriptors.first, let column = wish.key.flatMap(Column.init)
      else { return rows }
      return rows.sorted { first, second in
        if column.isBefore(first, second, showsProgram: showsProgram) { return wish.ascending }
        if column.isBefore(second, first, showsProgram: showsProgram) { return !wish.ascending }
        return first.id < second.id
      }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
      // A click on a head is a wish for another order, also under the pointer.
      show(isHeld: false)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int)
      -> NSView?
    {
      guard let identifier = tableColumn?.identifier,
        let column = Column(rawValue: identifier.rawValue),
        let content = rows[safe: row]
      else { return nil }
      let cell =
        tableView.makeView(withIdentifier: identifier, owner: nil) as? Cell
        ?? Cell(identifier: identifier, isFigure: column.isFigure)
      fill(cell, column, content)
      return cell
    }

    private func fill(_ cell: Cell, _ column: Column, _ row: PeerRow) {
      let peer = row.peer
      switch column {
      case .address:
        cell.show(
          row.words, isQuiet: peer.peer.address == nil,
          symbol: peer.host == nil ? nil : ("magnifyingglass", "Looked up"), help: Words.whole(peer)
        )
      case .program: cell.show(showsProgram ? row.program : row.via)
      case .owner:
        let country = peer.country.flatMap { $0.isEmpty ? nil : $0 }
        cell.show(
          row.owner, note: country,
          help: row.owner + (country.map { "\n\(words.country($0))" } ?? ""))
      case .port:
        cell.show(
          Words.port(peer.peer), symbol: peer.isIncoming ? ("arrow.down.left", "Incoming") : nil)
      case .received: cell.show(words.amount(peer.total, \.received))
      case .sent: cell.show(words.amount(peer.total, \.sent))
      case .last: cell.show(row.open > 0 ? "Now" : words.time(peer.last))
      case .first: cell.show(words.time(peer.first))
      }
    }

    private func addresses(_ places: IndexSet) -> String {
      places.compactMap { rows[safe: $0]?.peer.peer.address?.description }.joined(separator: "\n")
    }

    private func copyChosen() { copyAddresses(table.selectedRowIndexes) }

    /// The row under the pointer, or all chosen ones when it is one of them.
    @objc private func copyClicked() {
      let clicked = table.clickedRow
      copyAddresses(
        clicked < 0 || table.selectedRowIndexes.contains(clicked)
          ? table.selectedRowIndexes : [clicked])
    }

    /// Rows without an address leave the clipboard as it is.
    private func copyAddresses(_ places: IndexSet) {
      let text = addresses(places)
      if !text.isEmpty { copy(text) }
    }
  }
}

/// Says when the room for the table gets another width, and only then, so that a column that the user sized stays.
private final class FittingScroll: NSScrollView {
  var fit: (CGFloat) -> Void = { _ in }
  private var fitted: CGFloat = 0

  override func tile() {
    super.tile()
    let width = contentView.bounds.width
    guard width > 0, width != fitted else { return }
    fitted = width
    fit(width)
  }
}

final class CopyingTable: NSTableView {
  var copies: () -> Void = {}
  @objc func copy(_ sender: Any?) { copies() }

  /// With the tab key, nobody would see without a chosen row where the keys go. A click chooses its own.
  override func becomeFirstResponder() -> Bool {
    if NSApp?.currentEvent?.type == .keyDown, selectedRow < 0, numberOfRows > 0 {
      selectRowIndexes([max(0, row(at: visibleRect.origin))], byExtendingSelection: false)
    }
    return super.becomeFirstResponder()
  }
}

/// One line of text, with a symbol or a quiet word behind it.
private final class Cell: NSTableCellView {
  private let label = NSTextField(labelWithString: "")
  private let note = NSTextField(labelWithString: "")
  private let symbol = NSImageView()

  init(identifier: NSUserInterfaceItemIdentifier, isFigure: Bool) {
    super.init(frame: .zero)
    self.identifier = identifier
    // SAFETY: the label is a part of this cell.
    unsafe textField = label
    label.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    note.textColor = .secondaryLabelColor
    symbol.contentTintColor = .secondaryLabelColor
    symbol.symbolConfiguration = .init(scale: .small)
    let stack = NSStackView(views: [label, note, symbol])
    stack.spacing = Theme.Space.tiny
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      isFigure
        ? stack.trailingAnchor.constraint(equalTo: trailingAnchor)
        : stack.leadingAnchor.constraint(equalTo: leadingAnchor),
      stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
    ])
  }

  @available(*, unavailable) required init?(coder: NSCoder) { nil }

  func show(
    _ text: String, note word: String? = nil, isQuiet: Bool = false,
    symbol sign: (name: String, meaning: String)? = nil, help: String? = nil
  ) {
    if label.stringValue != text { label.stringValue = text }
    let color: NSColor = isQuiet ? .secondaryLabelColor : .labelColor
    if label.textColor != color { label.textColor = color }
    if note.stringValue != word ?? "" { note.stringValue = word ?? "" }
    if note.isHidden != (word == nil) { note.isHidden = word == nil }
    if symbol.isHidden != (sign == nil) || symbol.image == nil {
      symbol.isHidden = sign == nil
      symbol.image = sign.flatMap {
        NSImage(systemSymbolName: $0.name, accessibilityDescription: $0.meaning)
      }
      symbol.toolTip = sign?.meaning
    }
    let tip = help ?? text
    if toolTip != tip { toolTip = tip }
  }
}

extension Array {
  subscript(safe place: Int) -> Element? { indices.contains(place) ? self[place] : nil }
}
