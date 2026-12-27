import AppKit
package import SwiftUI
package import WhogoesCore
import WhogoesStorage

/// What a view asks of the Mac.
@MainActor
package struct Actions {
  package var icon: (Program) -> NSImage
  package var openWindow: () -> Void
  package var openSettings: () -> Void
  package var quit: () -> Void
  package var reveal: (Program) -> Void
  package var copy: (String) -> Void

  package init(
    icon: @escaping (Program) -> NSImage, openWindow: @escaping () -> Void = {},
    openSettings: @escaping () -> Void = {}, quit: @escaping () -> Void = {},
    reveal: @escaping (Program) -> Void = { _ in }, copy: @escaping (String) -> Void = { _ in }
  ) {
    self.icon = icon
    self.openWindow = openWindow
    self.openSettings = openSettings
    self.quit = quit
    self.reveal = reveal
    self.copy = copy
  }
}

struct ProgramIcon: View {
  let program: Program
  let size: CGFloat
  let actions: Actions

  var body: some View {
    Image(nsImage: actions.icon(program))
      .resizable()
      .interpolation(.high)
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

/// A program with a mark when nobody vouches for it.
struct ProgramName: View {
  let program: Program

  var body: some View {
    HStack(spacing: Theme.Space.tiny) {
      Text(program.name).lineLimit(1).truncationMode(.middle)
      if program.signer == .nobody {
        Image(systemName: "exclamationmark.triangle")
          .foregroundStyle(Theme.warning)
          .imageScale(.small)
          .help(Words.signer(program.signer))
          .accessibilityLabel(Words.signer(program.signer))
      }
    }
  }
}

/// Received and sent, with the direction as a symbol and in words for a screen reader.
struct RateLabel: View {
  let rate: Rate
  let words: Words

  var body: some View {
    HStack(spacing: Theme.Space.medium) {
      part("arrow.down", rate.received, "Receiving")
      part("arrow.up", rate.sent, "Sending")
    }
    .font(Theme.smallFigures)
  }

  private func part(_ symbol: String, _ count: UInt64, _ label: String) -> some View {
    HStack(spacing: Theme.Space.tiny) {
      Image(systemName: symbol).imageScale(.small).foregroundStyle(.secondary)
      Text(words.rate(count))
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
    .accessibilityValue(words.rate(count))
  }
}

struct Problem: View {
  let text: String

  var body: some View {
    Label(text, systemImage: "exclamationmark.triangle")
      .font(.callout)
      .foregroundStyle(Theme.warning)
      .accessibilityAddTraits(.updatesFrequently)
  }
}

extension Monitor {
  /// What is wrong, the worst first.
  var warning: String? { problem ?? Words.sight(sight) }
}
