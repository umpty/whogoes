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
  private var window: NSWindow?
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
      return try History(file: History.file)
    } catch let error as StorageError where error.isDamaged {
      do {
        try DamagedHistory.putAside(History.file, at: Date())
        return try History(file: History.file)
      } catch {
        tell("The history cannot be read", "\(error)")
      }
    } catch {
      tell("The history cannot be opened", "\(error)")
    }
    return nil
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

  /// Shows the speed next to the icon for as long as the user wants it.
  private func showRate() {
    guard let monitor else { return }
    let words = Words()
    withObservationTracking {
      statusItem?.button?.title =
        preferences.showsRates
        ? " \(words.rate(monitor.rate.received)) \u{2193} \(words.rate(monitor.rate.sent)) \u{2191}"
        : ""
    } onChange: { [weak self] in
      Task { @MainActor in self?.showRate() }
    }
  }

  private func showTitle() {
    withObservationTracking {
      window?.title = monitor?.title ?? ""
    } onChange: { [weak self] in
      Task { @MainActor in self?.showTitle() }
    }
  }

  @objc private func togglePanel() {
    if popover.isShown {
      popover.close()
    } else if let button = statusItem?.button {
      NSApp.activate()
      popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
      // SAFETY: the window is asked for and used in the same turn, while the popover holds it.
      unsafe popover.contentViewController?.view.window?.makeKey()
    }
  }

  func popoverWillShow(_ notification: Notification) { monitor?.viewers += 1 }
  func popoverDidClose(_ notification: Notification) { monitor?.viewers -= 1 }

  @objc func openWindow() {
    guard let monitor else { return }
    popover.close()
    if window == nil {
      let controller = NSHostingController(
        rootView: MonitorView(monitor: monitor, actions: actions))
      let window = NSWindow(contentViewController: controller)
      window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
      window.toolbarStyle = .unified
      window.setContentSize(NSSize(width: 1168, height: 680))
      window.center()
      window.setFrameAutosaveName("monitor")
      window.isReleasedWhenClosed = false
      window.delegate = self
      self.window = window
      showTitle()
    }
    if window?.isVisible != true { monitor.viewers += 1 }
    show(window)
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
    let items = window?.toolbar?.items ?? []
    items.compactMap { $0 as? NSSearchToolbarItem }.first?.beginSearchInteraction()
  }

  private func show(_ window: NSWindow?) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate()
    window?.makeKeyAndOrderFront(nil)
  }

  func windowWillClose(_ notification: Notification) {
    guard let closed = notification.object as? NSWindow else { return }
    if closed === window { monitor?.viewers -= 1 }
    let others = [window, settings].compactMap { $0 }.filter { $0 !== closed && $0.isVisible }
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
