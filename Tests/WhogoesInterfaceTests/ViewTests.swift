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
    let view = MonitorView(monitor: monitor, actions: Made.actions, words: Made.words)
    try Pictures.draw(
      view, "window", size: CGSize(width: 1168, height: 680), isDark: isDark, title: monitor.title)
    try Pictures.draw(
      ProgramList(monitor: monitor, actions: Made.actions, words: Made.words).listStyle(.inset),
      "programs", size: CGSize(width: 264, height: 480), isDark: isDark)
    monitor.selection = Made.program("Tidemark Browser").id
    await monitor.load(at: Made.noon)
    try Pictures.draw(
      view, "window-program", size: CGSize(width: 1120, height: 480), isDark: isDark,
      title: monitor.title)
    try Pictures.draw(
      view, "window-small", size: CGSize(width: 720, height: 400), isDark: isDark,
      title: monitor.title)
  }

  @Test(arguments: [false, true]) func settings(isDark: Bool) throws {
    let defaults = try #require(UserDefaults(suiteName: "whogoes-\(UUID().uuidString)"))
    let preferences = Preferences(defaults: defaults, login: FakeLogin())
    try Pictures.draw(SettingsView(preferences: preferences) {}, "settings", isDark: isDark)
  }
}
