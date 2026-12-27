/// Programs that run the program of somebody else.
package enum Interpreter {
  private static let names = [
    "python", "node", "ruby", "perl", "php", "bash", "sh", "zsh", "dash", "ksh", "fish", "deno",
    "bun", "lua", "tclsh", "osascript",
  ]
  /// Options that take the next word, so that it is not taken for the script.
  private static let taking: Set<String> = [
    "-W", "-X", "-r", "--require", "--import", "-I", "-o", "-O", "--loader", "-C", "--conditions",
    "-d",
  ]
  private static let inline: Set<String> = ["-c", "-e", "-p", "-E", "--eval", "--print"]
  private static let commands: Set<String> = ["run", "x", "exec"]

  package static func isOne(_ path: String) -> Bool {
    let file = (path.split(separator: "/").last ?? "").lowercased()
    // `python3.14` and `ruby-3.4` too.
    let name = file.prefix { $0.isLetter }
    return names.contains(String(name))
      && file.dropFirst(name.count).allSatisfy {
        $0.isNumber || $0 == "." || $0 == "-"
      }
  }

  /// The file in `arguments`, of which the first one is the interpreter. The rest of them is not kept: there can be a
  /// password in it.
  package static func script(in arguments: [String]) -> String? {
    var rest = arguments.dropFirst()
    while let word = rest.popFirst() {
      if word == "--" { return rest.first }
      if inline.contains(word) || word == "-" { return nil }
      // A module has no path here, and its name says as much.
      if word == "-m" { return nil }
      if taking.contains(word) {
        _ = rest.popFirst()
      } else if !word.hasPrefix("-"), !commands.contains(word) {
        return word
      }
    }
    return nil
  }
}
