import AppKit
import Foundation

@main
enum Main {
  /// Without an argument it is the application. macOS adds some of its own when it starts one.
  @MainActor
  static func main() async {
    guard CommandLine.arguments.count > 1 else {
      guard Bundle.main.bundleIdentifier != nil else {
        // The program alone, out of the archive, has no name that macOS could give a permission to.
        Command.refuse("Open whogoes.app, or give a command")
      }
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
