import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WhogoesCore
import WhogoesInterface
import WhogoesStorage
import WhogoesSystem

@MainActor
private struct MainLogin: LoginItem {
  var isEnabled: Bool { SystemLogin.isEnabled }
  func setEnabled(_ enabled: Bool) throws { try SystemLogin.setEnabled(enabled) }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate,
  NSPopoverDelegate
{
  private let preferences = Preferences(defaults: .standard, login: MainLogin())
  private let popover = NSPopover()
  private var statusItem: NSStatusItem?
  private var monitor: Monitor?
  private var running: Task<Void, Never>?
  private var window: MonitorWindow?
  private var settings: NSWindow?
  private var icons: [String: NSImage] = [:]

  func applicationDidFinishLaunching(_ notification: Notification) {
    endOtherCopies()
    NSApp.mainMenu = MainMenu.make(target: self)
    guard let history = openHistory() else {
      NSApp.terminate(nil)
      return
    }
    let monitor = Monitor(watching: Watcher(), history: history)
    monitor.keeps = { [preferences] in preferences.keeping }
    self.monitor = monitor
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.image = StatusIcon.make()
    item.button?.imagePosition = .imageLeading
    item.button?.font = .monospacedDigitSystemFont(ofSize: 0, weight: .regular)
    item.button?.setAccessibilityLabel("whogoes")
    item.button?.target = self
    item.button?.action = #selector(togglePanel)
    statusItem = item
    popover.behavior = .transient
    popover.delegate = self
    popover.contentViewController = NSHostingController(
      rootView: PanelView(monitor: monitor, actions: actions))
    showRate()
    followNames()
    followNotices()
    running = Task { await monitor.run() }
  }

  private var actions: Actions {
    Actions(
      icon: { [weak self] in self?.icon($0) ?? NSImage() },
      openWindow: { [weak self] in self?.openWindow() },
      openSettings: { [weak self] in self?.openSettings() },
      quit: { NSApp.terminate(nil) },
      reveal: { program in
        guard let path = program.path else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
      },
      copy: { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
      })
  }

  /// A history that cannot be read is put aside, never deleted.
  private func openHistory() -> History? {
    do {
      return try History(file: History.file, owners: Self.owners())
    } catch let error as StorageError where error.isDamaged {
      do {
        try DamagedHistory.putAside(History.file, at: Date())
        return try History(file: History.file, owners: Self.owners())
      } catch {
        tell("The history cannot be read", "\(error)")
      }
    } catch {
      tell("The history cannot be opened", "\(error)")
    }
    return nil
  }

  /// Without the table everything works, and nobody is named as the owner of an address.
  private static func owners() -> Owners? {
    guard let file = Bundle.main.url(forResource: "owners", withExtension: "xz"),
      let data = try? Data(contentsOf: file)
    else { return nil }
    return try? Owners(packed: data)
  }

  private let messages = Messages()

  /// macOS is only asked for the permission when the user wants messages.
  private func followNotices() {
    guard let monitor else { return }
    messages.open = { [weak self] program in
      self?.monitor?.show(program: program)
      self?.openWindow()
    }
    withObservationTracking {
      guard preferences.tellsAboutNew else {
        monitor.notify = nil
        preferences.messageProblem = nil
        return
      }
      monitor.notify = { [messages] notice in
        messages.send(title: notice.title, text: notice.text, program: notice.program)
      }
      Task {
        let isAllowed = await messages.ask()
        preferences.messageProblem = isAllowed ? nil : "Not allowed by macOS"
      }
    } onChange: { [weak self] in
      Task { @MainActor in self?.followNotices() }
    }
  }

  /// Names are only asked for as long as the user wants them, and are forgotten when he does not any more.
  private func followNames() {
    guard let monitor else { return }
    withObservationTracking {
      let wants = preferences.looksUpNames
      if !wants, monitor.lookUp != nil { Task { await monitor.forgetNames() } }
      monitor.lookUp = wants ? { @Sendable in await NameLookup.name(of: $0) } : nil
    } onChange: { [weak self] in
      Task { @MainActor in self?.followNames() }
    }
  }

  private func tell(_ text: String, _ reason: String) {
    let alert = NSAlert()
    alert.messageText = text
    alert.informativeText = reason
    NSApp.activate()
    alert.runModal()
  }

  private func icon(_ program: Program) -> NSImage {
    let path = program.path ?? ""
    if let known = icons[path] { return known }
    let icon =
      FileManager.default.fileExists(atPath: path)
      ? NSWorkspace.shared.icon(forFile: path) : NSWorkspace.shared.icon(for: UTType.unixExecutable)
    icons[path] = icon
    return icon
  }

  /// Shows the speed next to the icon for as long as the user wants it. The item keeps its width, so nothing beside it
  /// moves.
  private func showRate() {
    guard let monitor, let item = statusItem else { return }
    let words = Words()
    withObservationTracking {
      monitor.showsRate = preferences.showsRates
      guard preferences.showsRates else {
        item.length = NSStatusItem.variableLength
        item.button?.title = ""
        return
      }
      let text = { (rate: Rate) in
        "\(words.rate(rate.received)) \u{2193}  \(words.rate(rate.sent)) \u{2191}"
      }
      let font = item.button?.font ?? .menuBarFont(ofSize: 0)
      let widest = text(Rate(received: 88_800_000, sent: 88_800_000)) as NSString
      item.length = StatusIcon.size.width + 16 + widest.size(withAttributes: [.font: font]).width
      item.button?.alignment = .right
      item.button?.title = text(monitor.rate)
    } onChange: { [weak self] in
      Task { @MainActor in self?.showRate() }
    }
  }

  @objc private func togglePanel() {
    if popover.isShown {
      popover.close()
    } else if let button = statusItem?.button {
      NSApp.activate()
      popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
      // SAFETY: the window is asked for and used in the same turn, while the popover holds it.
      let panel = unsafe popover.contentViewController?.view.window
      panel?.makeKey()
      // Tab still reaches every button, but none of them looks chosen from the start.
      panel?.makeFirstResponder(nil)
    }
  }

  func popoverWillShow(_ notification: Notification) { monitor?.show(.panel) }
  func popoverDidClose(_ notification: Notification) { monitor?.hide(.panel) }

  @objc func openWindow() {
    guard let monitor else { return }
    popover.close()
    if window == nil {
      let window = MonitorWindow(monitor: monitor, actions: actions)
      window.window.center()
      window.window.setFrameAutosaveName("monitor")
      window.window.delegate = self
      self.window = window
    }
    monitor.show(.window)
    show(window?.window)
  }

  @objc func openSettings() {
    popover.close()
    if settings == nil {
      let view = SettingsView(preferences: preferences) { [weak self] in
        Task { await self?.monitor?.removeAll() }
      }
      let window = NSWindow(contentViewController: NSHostingController(rootView: view))
      window.styleMask = [.titled, .closable]
      window.title = "Settings"
      window.center()
      window.isReleasedWhenClosed = false
      window.delegate = self
      settings = window
    }
    show(settings)
  }

  @objc func find() {
    openWindow()
    window?.find()
  }

  private func show(_ window: NSWindow?) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate()
    window?.makeKeyAndOrderFront(nil)
  }

  func windowWillClose(_ notification: Notification) {
    guard let closed = notification.object as? NSWindow else { return }
    if closed === window?.window { monitor?.hide(.window) }
    let others = [window?.window, settings].compactMap { $0 }.filter {
      $0 !== closed && $0.isVisible
    }
    if others.isEmpty { NSApp.setActivationPolicy(.accessory) }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    openWindow()
    return false
  }

  /// What was counted since the last time is written before the end.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let monitor else { return .terminateNow }
    running?.cancel()
    Task {
      await monitor.tick(at: Date())
      await monitor.end()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  /// The copy that was opened last stays, so that a new version takes over from the old one.
  private func endOtherCopies() {
    guard let identifier = Bundle.main.bundleIdentifier else { return }
    for copy in NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
    where copy.processIdentifier != getpid() {
      copy.terminate()
    }
  }
}
