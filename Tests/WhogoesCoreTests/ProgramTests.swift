import Testing
import WhogoesCore

struct ProgramTests {
  @Test(arguments: [
    (["python3", "fetch.py", "--token", "secret"], "fetch.py"),
    (["python3", "-u", "-W", "ignore", "/opt/a.py"], "/opt/a.py"),
    (["node", "--require", "./hook.js", "server.js"], "server.js"),
    (["bash", "--", "-odd.sh"], "-odd.sh"), (["deno", "run", "main.ts"], "main.ts"),
  ])
  func the_script_is_the_first_file(_ arguments: [String], _ script: String) {
    #expect(Interpreter.script(in: arguments) == script)
  }

  @Test(arguments: [
    ["python3"], ["python3", "-c", "print()", "x"], ["python3", "-m", "http.server"],
    ["bash", "-"],
    ["node", "-e", "1"], [], ["python3", "-W"],
  ])
  func without_a_file_there_is_no_script(_ arguments: [String]) {
    #expect(Interpreter.script(in: arguments) == nil)
  }

  @Test func interpreters_are_known_with_their_version() {
    for path in ["/usr/bin/python3", "/opt/homebrew/bin/python3.14", "/a/Python", "/bin/zsh"] {
      #expect(Interpreter.isOne(path), "\(path)")
    }
    for path in ["/a/pythonista", "/a/shell", "/a/node-red", "/a/", ""] {
      #expect(!Interpreter.isOne(path), "\(path)")
    }
  }

  @Test func the_name_of_a_developer_is_in_the_certificate() {
    #expect(
      CertificateName.developer(in: "Developer ID Application: Example Works Ltd (ABCDE12345)")
        == "Example Works Ltd")
    #expect(
      CertificateName.developer(in: "Developer ID Application: A (B) C (ABCDE12345)") == "A (B) C")
    #expect(CertificateName.developer(in: "Apple Mac OS Application Signing") == nil)
    #expect(CertificateName.developer(in: "Kind: a\u{202e}b (X)") == "a?b")
  }

  @Test func an_update_by_homebrew_is_the_same_program() {
    func id(_ path: String) -> String {
      Program(name: "tool", path: path, signer: .homebrew, identifier: "tool-1234").id
    }
    #expect(
      id("/opt/homebrew/Cellar/tool/1.2/bin/tool") == id("/opt/homebrew/Cellar/tool/1.3_1/bin/tool")
    )
    #expect(
      id("/opt/homebrew/Cellar/tool/1.2/bin/tool") != id("/opt/homebrew/Cellar/other/1.2/bin/tool"))
  }

  @Test func outside_an_application_the_path_is_a_part_of_who_it_is() {
    func id(_ path: String, _ signer: Signer) -> String {
      Program(name: "tool", path: path, signer: signer, identifier: "example.tool").id
    }
    let team = Signer.developer(team: "ABCDE12345", name: "Example Works")
    #expect(id("/usr/bin/curl", .apple) != id("/tmp/zzz", .apple))
    #expect(id("/opt/a/tool", team) != id("/opt/b/tool", team))
    #expect(id("/opt/versions/2.1.353", team) == id("/opt/versions/2.1.354", team))
    #expect(id("/Applications/A.app", team) == id("/Users/a/A.app", team))
    #expect(id("/opt/tool", .unknown) != id("/opt/tool", .nobody))
  }

  @Test func only_a_proven_signer_can_be_missed() {
    let one = Signer.developer(team: "A", name: "One")
    #expect(one.isFollowed(by: .developer(team: "A", name: nil)))
    #expect(one.isFollowed(by: .store(team: "A")))
    #expect(one.isFollowed(by: .unknown))
    #expect(!one.isFollowed(by: .developer(team: "B", name: "One")))
    #expect(!one.isFollowed(by: .nobody))
    #expect(!Signer.apple.isFollowed(by: one))
    #expect(Signer.nobody.isFollowed(by: one))
  }
}
