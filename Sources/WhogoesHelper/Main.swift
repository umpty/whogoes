import Darwin
import Foundation
import WhogoesCore
import WhogoesGuard

@main
enum Main {
  private static let usage = """
    USAGE: whogoes-helper <command>

    The part of whogoes that blocks. The application installs it.

    COMMANDS:
      install <user> <application>  Put the helper of this file into its place and start it
      off                           Turn everything off, also when the helper hangs
      remove                        Remove the helper and all of its rules
      run, resolve                  What macOS and the helper itself start

    Example: sudo whogoes-helper off

    Exit codes: 0 success, 1 failure, 2 wrong usage.
    """

  static func main() {
    let arguments = Array(CommandLine.arguments.dropFirst())
    do {
      switch arguments {
      case ["--version"]: say(Keeper.version)
      case ["--help"], ["-h"]: say(usage)
      case ["run"]: try run()
      case ["resolve"]: try NamesProcess.answer()
      case ["off"]:
        try Installer.turnOff()
        say("Everything is off")
      case ["remove"]:
        try Installer.remove()
        say("Removed")
      case let words where words.count == 3 && words[0] == "install":
        guard let user = UInt32(words[1]) else { fail("No user: \(words[1])", 2) }
        let own = Bundle.main.executablePath ?? CommandLine.arguments[0]
        try Installer.install(from: own, user: user, application: words[2])
        say("Installed")
      default: fail(usage, 2)
      }
    } catch { fail("whogoes-helper: \(error)", 1) }
  }

  private static func say(_ text: String) {
    do { try FileHandle.standardOutput.write(contentsOf: Data("\(text)\n".utf8)) } catch { exit(1) }
  }

  private static func fail(_ text: String, _ status: Int32) -> Never {
    try? FileHandle.standardError.write(contentsOf: Data("\(text)\n".utf8))
    exit(status)
  }

  private static func run() throws {
    guard getuid() == 0 else { fail("whogoes-helper: macOS starts this", 1) }
    let store = PolicyStore()
    guard let user = store.user else { fail("whogoes-helper: nobody installed this", 1) }
    let keeper = Keeper(store: store)
    signal(SIGTERM, SIG_IGN)
    let end = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
    end.setEventHandler {
      keeper.stop()
      exit(0)
    }
    end.resume()
    keeper.start()
    try GuardChannel.serve(for: user) { keeper.answer($0) }
    let start = Date()
    while true {
      Thread.sleep(forTimeInterval: 5)
      if keeper.tick(at: Date(), since: start) == .remove { try Installer.remove(fromInside: true) }
    }
  }
}
