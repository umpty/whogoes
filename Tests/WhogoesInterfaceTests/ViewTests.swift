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

  @Test(arguments: [false, true]) func settings(isDark: Bool) throws {
    let defaults = try #require(UserDefaults(suiteName: "whogoes-\(UUID().uuidString)"))
    let preferences = Preferences(defaults: defaults, login: FakeLogin())
    try Pictures.draw(SettingsView(preferences: preferences) {}, "settings", isDark: isDark)
  }
}
