package import SwiftUI
import WhogoesCore
import WhogoesStorage

package struct ProgramList: View {
  @Bindable private var monitor: Monitor
  private let actions: Actions
  private let words: Words

  package init(monitor: Monitor, actions: Actions, words: Words) {
    self.monitor = monitor
    self.actions = actions
    self.words = words
  }

  /// A list cannot select nothing on purpose, so all programs have a name here.
  private static let all = ""

  private var selection: Binding<String?> {
    Binding {
      monitor.selection ?? Self.all
    } set: { chosen in
      monitor.selection = chosen == Self.all ? nil : chosen
    }
  }

  package var body: some View {
    List(selection: selection) {
      HStack(spacing: Theme.Space.small) {
        Image(systemName: "square.grid.2x2")
          .frame(width: Theme.Size.icon, height: Theme.Size.icon)
          .foregroundStyle(.secondary)
        Text("All Programs")
      }
      .tag(Self.all)
      ForEach(monitor.programs) { row in
        HStack(spacing: Theme.Space.small) {
          ProgramIcon(program: row.program, size: Theme.Size.icon, actions: actions)
          ProgramName(row: row)
          Spacer(minLength: Theme.Space.small)
          Text(words.total(row.total)).font(Theme.smallFigures).foregroundStyle(.secondary)
        }
        .tag(row.id)
        .contextMenu {
          Button("Show in Finder") { actions.reveal(row.program) }
            .disabled(row.program.path == nil)
        }
      }
    }
    .listStyle(.sidebar)
    .onHover { monitor.isPointed = $0 }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let warning = monitor.warning {
        Problem(text: warning)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(Theme.Space.medium)
          .background(.bar)
      }
    }
  }
}

package struct PeerList: View {
  private let monitor: Monitor
  private let actions: Actions
  private let words: Words
  @State private var order = [KeyPathComparator(\PeerRow.order, order: .reverse)]
  @State private var chosen: Set<Int64> = []
  @State private var steady = Steady()

  /// Holds the rows in their order while the pointer is on them. A class, because it is no reason to draw again.
  private final class Steady {
    var order = SteadyOrder<Int64>()
    var isHeld = false
    var sorting: [KeyPathComparator<PeerRow>] = []

    func arrange(_ rows: [PeerRow], by sorting: [KeyPathComparator<PeerRow>]) -> [PeerRow] {
      // A click on a head is a wish for another order, also under the pointer.
      let isHeld = isHeld && sorting == self.sorting
      self.sorting = sorting
      return order.arrange(rows.sorted(using: sorting), isHeld: isHeld)
    }
  }

  package init(monitor: Monitor, actions: Actions, words: Words) {
    self.monitor = monitor
    self.actions = actions
    self.words = words
  }

  package var body: some View {
    VStack(spacing: 0) {
      if let program = monitor.chosen {
        header(program)
        Divider()
      }
      if monitor.peers.isEmpty {
        ContentUnavailableView(
          monitor.search.isEmpty ? "No Connections" : "No Results",
          systemImage: monitor.search.isEmpty ? "network" : "magnifyingglass")
      } else {
        table
        if monitor.peerCount > monitor.peers.count {
          Divider()
          Text("Last \(monitor.peers.count) of \(monitor.peerCount)")
            .font(Theme.smallFigures)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(Theme.Space.small)
        }
      }
    }
  }

  private func header(_ row: ProgramTotal) -> some View {
    HStack(spacing: Theme.Space.medium) {
      ProgramIcon(program: row.program, size: Theme.Size.largeIcon, actions: actions)
      VStack(alignment: .leading, spacing: Theme.Space.tiny) {
        HStack(spacing: Theme.Space.small) {
          if let alarm = Words.alarm(row) {
            Problem(text: alarm)
          } else {
            Text(Words.signer(row.program.signer))
          }
          if let team = row.program.signer.team {
            Text(team).font(.callout.monospaced()).foregroundStyle(.secondary).help("Team")
          }
        }
        .lineLimit(1)
        Text(row.program.path ?? "Path unknown")
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
          .textSelection(.enabled)
          .help(row.program.path ?? "")
      }
      Spacer(minLength: Theme.Space.large)
      Grid(
        alignment: .trailing, horizontalSpacing: Theme.Space.wide, verticalSpacing: Theme.Space.tiny
      ) {
        GridRow {
          fact("Received")
          fact("Sent")
          fact("First Seen")
        }
        GridRow {
          Text(words.amount(row.total, \.received))
          Text(words.amount(row.total, \.sent))
          Text(words.time(row.first))
        }
        .font(Theme.figures)
      }
      .fixedSize()
    }
    .padding(.horizontal, Theme.Space.large)
    .padding(.vertical, Theme.Space.medium)
  }

  private func fact(_ name: String) -> some View {
    Text(name).font(.callout).foregroundStyle(.secondary)
  }

  private var table: some View {
    Table(steady.arrange(monitor.peers, by: order), selection: $chosen, sortOrder: $order) {
      TableColumn("Address", value: \.address) { row in
        HStack(spacing: Theme.Space.tiny) {
          Text(row.words).foregroundStyle(row.peer.peer.address == nil ? .secondary : .primary)
            .lineLimit(1).truncationMode(.middle)
          if row.peer.host != nil {
            Image(systemName: "magnifyingglass").imageScale(.small).foregroundStyle(.secondary)
              .accessibilityLabel("Looked up")
          }
        }
        .help(Words.whole(row.peer))
      }
      .width(min: 112, ideal: 168)
      TableColumn(
        monitor.selection == nil ? "Program" : "Via",
        value: monitor.selection == nil ? \.program : \.via
      ) { row in
        Text(monitor.selection == nil ? row.program : row.via).lineLimit(1)
      }
      .width(min: 72, ideal: 136)
      TableColumn("Owner", value: \.owner) { row in
        HStack(spacing: Theme.Space.tiny) {
          Text(row.owner).lineLimit(1).help(row.owner)
          if let country = row.peer.country, !country.isEmpty {
            Text(country).font(.callout).foregroundStyle(.secondary)
              .help(words.country(country))
          }
        }
      }
      .width(min: 72, ideal: 152)
      TableColumn("Port", value: \.port) { row in
        HStack(spacing: Theme.Space.tiny) {
          Text(Words.port(row.peer.peer)).font(Theme.figures).lineLimit(1)
          if row.peer.isIncoming {
            Image(systemName: "arrow.down.left").foregroundStyle(.secondary).help("Incoming")
              .accessibilityLabel("Incoming")
          }
        }
      }
      .width(min: 72, ideal: 88)
      TableColumn("Received", value: \.received) { row in
        figure(words.amount(row.peer.total, \.received))
      }
      .width(min: Theme.Size.amount, ideal: 76)
      .alignment(.trailing)
      TableColumn("Sent", value: \.sent) { row in
        figure(words.amount(row.peer.total, \.sent))
      }
      .width(min: Theme.Size.amount, ideal: 76)
      .alignment(.trailing)
      TableColumn("Last Seen", value: \.order) { row in
        figure(row.open > 0 ? "Now" : words.time(row.peer.last))
      }
      .width(min: Theme.Size.amount, ideal: 104)
      .alignment(.trailing)
      TableColumn("First Seen", value: \.peer.first) { row in
        figure(words.time(row.peer.first))
      }
      .width(min: Theme.Size.amount, ideal: 104)
      .alignment(.trailing)
    }
    .contextMenu(forSelectionType: Int64.self) { rows in
      Button("Copy Address") { copy(rows) }.disabled(rows.isEmpty)
    }
    .onHover { steady.isHeld = $0 }
    .onCopyCommand { [NSItemProvider(object: text(chosen) as NSString)] }
  }

  private func figure(_ text: String) -> some View {
    Text(text).font(Theme.figures).lineLimit(1)
  }

  private func text(_ rows: Set<Int64>) -> String {
    monitor.peers.sorted(using: order).filter { rows.contains($0.id) }
      .compactMap { $0.peer.peer.address?.description }.joined(separator: "\n")
  }

  private func copy(_ rows: Set<Int64>) { actions.copy(text(rows)) }
}
