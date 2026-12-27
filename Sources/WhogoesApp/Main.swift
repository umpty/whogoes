import AppKit

@main
enum Main {
  /// Without an argument it is the application. macOS adds some of its own when it starts one.
  @MainActor
  static func main() async {
    guard CommandLine.arguments.count > 1 else {
      let delegate = ApplicationDelegate()
      let application = NSApplication.shared
      application.setActivationPolicy(.accessory)
      application.delegate = delegate
      withExtendedLifetime(delegate) { application.run() }
      return
    }
    await Command.start()
  }
}
