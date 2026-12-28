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
      if !monitor.hasLoaded {
        Color.clear
      } else if monitor.peers.isEmpty {
        ContentUnavailableView(
          monitor.search.isEmpty ? "No Connections" : "No Results",
          systemImage: monitor.search.isEmpty ? "network" : "magnifyingglass")
      } else {
        PeerTable(
          rows: monitor.peers, showsProgram: monitor.selection == nil, words: words,
          copy: actions.copy)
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
}
