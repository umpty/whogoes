package import SwiftUI
import WhogoesCore
import WhogoesStorage

/// What opens below the icon in the menu bar.
package struct PanelView: View {
  private let monitor: Monitor
  private let actions: Actions
  private let words: Words

  package init(monitor: Monitor, actions: Actions, words: Words = Words()) {
    self.monitor = monitor
    self.actions = actions
    self.words = words
  }

  package var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Today").font(.headline)
        Spacer()
        RateLabel(rate: monitor.rate, words: words)
      }
      .padding(.horizontal, Theme.Space.large)
      .frame(height: Theme.Size.largeIcon)
      Divider()
      content
      if let warning = monitor.warning {
        Problem(text: warning)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, Theme.Space.large)
          .padding(.bottom, Theme.Space.small)
      }
      Divider()
      HStack(spacing: Theme.Space.small) {
        Button("Open whogoes", action: actions.openWindow).keyboardShortcut("o")
        Spacer()
        Button("Settings", systemImage: "gearshape", action: actions.openSettings)
          .labelStyle(.iconOnly)
          .keyboardShortcut(",")
          .help("Settings")
        Button("Quit", systemImage: "power", action: actions.quit)
          .labelStyle(.iconOnly)
          .keyboardShortcut("q")
          .help("Quit")
      }
      .padding(.horizontal, Theme.Space.large)
      .frame(height: Theme.Size.largeIcon + Theme.Space.small)
    }
    .frame(width: Theme.Size.panel)
  }

  @ViewBuilder private var content: some View {
    if monitor.recent.isEmpty {
      Text(monitor.sight == .starting ? "Starting" : "No connections")
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .frame(height: Theme.Size.row * 3)
    } else {
      VStack(spacing: 0) {
        ForEach(monitor.recent.prefix(Theme.Size.panelRows)) { row in
          PanelRow(row: row, actions: actions, words: words) {
            monitor.span = .today
            monitor.search = ""
            monitor.selection = row.id
            actions.openWindow()
          }
        }
      }
      .padding(Theme.Space.small)
      .onHover { monitor.isPointed = $0 }
    }
  }
}

private struct PanelRow: View {
  let row: ProgramTotal
  let actions: Actions
  let words: Words
  let open: () -> Void
  @State private var isUnderPointer = false

  var body: some View {
    Button(action: open) {
      HStack(spacing: Theme.Space.small) {
        ProgramIcon(program: row.program, size: Theme.Size.icon, actions: actions)
        ProgramName(row: row)
        Spacer(minLength: Theme.Space.small)
        Text(words.total(row.total)).font(Theme.smallFigures).foregroundStyle(.secondary)
      }
      .padding(.horizontal, Theme.Space.small)
      .frame(height: Theme.Size.row)
      .contentShape(.rect)
      .background(
        isUnderPointer ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
        in: .rect(cornerRadius: Theme.Space.small))
    }
    .buttonStyle(.plain)
    .onHover { isUnderPointer = $0 }
  }
}

extension Words {
  func total(_ total: Total) -> String {
    if total.isUnknown { return "Unknown" }
    return "\(total.isPartial ? "\u{2265} " : "")\(bytes(total.amount.total))"
  }
}
