import Foundation
import Testing
import WhogoesCore

struct RuleTests {
  private func rule(
    _ action: Rule.Action, _ target: String, _ ports: String? = nil, _ transport: Transport? = nil
  ) throws -> Rule {
    Rule(
      action: action, target: try #require(Target(target)),
      ports: try ports.map { try #require(Ports($0)) } ?? .all, transport: transport)
  }

  private func contact(
    _ address: String? = nil, host: String? = nil, _ port: UInt16 = 443,
    _ transport: Transport = .tcp
  ) -> Contact {
    Contact(
      address: address.flatMap { Address($0) }, host: host.flatMap { Domain($0) }, port: port,
      transport: transport)
  }

  @Test func the_narrowest_rule_decides() throws {
    let made = Enforcement(rules: [
      try rule(.block, "203.0.113.0/24"), try rule(.allow, "203.0.113.7"),
      try rule(.block, "203.0.113.7", "25"), try rule(.block, "example.com"),
      try rule(.allow, "good.example.com"), try rule(.block, "bad.good.example.com"),
    ])
    #expect(made.blocks(contact("203.0.113.8")))
    #expect(!made.blocks(contact("203.0.113.7")))
    #expect(made.blocks(contact("203.0.113.7", 25)))
    #expect(!made.blocks(contact("198.51.100.1")))
    #expect(made.blocks(contact(host: "www.example.com")))
    #expect(!made.blocks(contact(host: "a.good.example.com")))
    #expect(made.blocks(contact(host: "a.bad.good.example.com")))
    #expect(!made.blocks(contact(host: "notexample.com")))
  }

  @Test func of_two_equal_rules_the_one_that_blocks_wins() throws {
    let made = Enforcement(rules: [
      try rule(.allow, "203.0.113.7"), try rule(.block, "203.0.113.7"),
      try rule(.allow, "example.com"), try rule(.block, "example.com"),
    ])
    #expect(made.blocks(contact("203.0.113.7")))
    #expect(made.blocks(contact(host: "example.com")))
  }

  @Test func a_list_is_weaker_than_any_rule() throws {
    let list = Blocklist(
      "203.0.113.0/28\n203.0.113.200\n198.51.100.9\nads.example.com\ntrack.example.net")
    let made = Enforcement(
      rules: [try rule(.allow, "203.0.113.0/24"), try rule(.allow, "example.com")], list: list)
    #expect(!made.blocks(contact("203.0.113.3")))
    #expect(!made.blocks(contact("203.0.113.200")))
    #expect(made.blocks(contact("198.51.100.9")))
    #expect(!made.blocks(contact(host: "ads.example.com")))
    #expect(made.blocks(contact(host: "a.track.example.net")))
  }

  @Test func what_nothing_can_enforce_is_refused_and_not_silently_wide() throws {
    var one = try rule(.block, "example.com")
    one.program = "path:/opt/letters"
    let made = Enforcement(rules: [one, try rule(.block, "example.net", "80")])
    #expect(made.refused.count == 2)
    #expect(!made.blocks(contact(host: "example.com")))
    #expect(made.names.isEmpty)
  }

  /// Compares what is compiled with the definition: of all rules that match, the strongest one decides.
  @Test func compiled_rules_decide_like_the_definition() throws {
    var random = SplitMix(seed: 42)
    let lengths = [0, 8, 24, 25, 26, 30, 32]
    let ports = ["80", "443", "1-1023", "400-500", "443-9000", "1-65535"]
    var blocked = 0
    for _ in 0..<1500 {
      func address() -> Address {
        Address(v4: 0xcb00_7100 | UInt32.random(in: 0...255, using: &random))
      }
      let rules = try (0..<Int.random(in: 1...7, using: &random)).map { _ in
        Rule(
          action: Bool.random(using: &random) ? .block : .allow,
          target: .network(
            try #require(
              Network(address(), length: lengths.randomElement(using: &random) ?? 32))),
          ports: Bool.random(using: &random)
            ? .all : try #require(Ports(ports.randomElement(using: &random) ?? "80")),
          transport: [nil, nil, .tcp, .udp].randomElement(using: &random) ?? nil)
      }
      let listed = [
        try #require(Network(address(), length: 28)), try #require(Network(address(), length: 32)),
      ]
      let made = Enforcement(
        rules: rules, list: Blocklist(listed.map(\.description).joined(separator: "\n")))
      for _ in 0..<40 {
        let contact = Contact(
          address: address(),
          port: [0, 80, 399, 400, 443, 500, 501, 9000, 9001, 65535]
            .randomElement(using: &random) ?? 1,
          transport: Bool.random(using: &random) ? .tcp : .udp)
        let strongest = rules.filter { $0.matches(contact) }
          .max { $1.isStronger(than: $0) }
        let isListed = contact.address.map { address in listed.contains { $0.contains(address) } }
        let expected = strongest.map { $0.action == .block } ?? (isListed == true)
        blocked += expected ? 1 : 0
        #expect(made.blocks(contact) == expected, "\(rules) \(listed) \(contact)")
      }
    }
    #expect(blocked > 10_000)
  }

  @Test func the_packet_filter_gets_no_line_that_passes() throws {
    let text = try PacketFilter.text(
      Enforcement(
        rules: [
          try rule(.block, "203.0.113.0/24"), try rule(.allow, "203.0.113.7", "443", .tcp),
          try rule(.block, "2001:db8::/32", "6881-6889", .udp),
        ], list: Blocklist("198.51.100.9")))
    #expect(!text.contains("pass"))
    #expect(text.contains("! 203.0.113.7"))
    #expect(text.contains("proto udp from any to"))
    #expect(text.contains("port 6881:6889"))
    #expect(try PacketFilter.text(Enforcement(rules: [])).split(separator: "\n").count == 1)
  }

  @Test func too_many_networks_are_refused_before_loading() {
    let text = (0..<90_001).map { "\(Address(v4: 0x0b00_0000 + UInt32($0)))" }
    let list = Blocklist(text.joined(separator: "\n"))
    #expect(list.networks.count == 90_001)
    #expect(throws: PacketFilter.TooMany.self) {
      try PacketFilter.text(Enforcement(rules: [], list: list))
    }
  }

  @Test func rules_are_the_same_after_writing_and_reading() throws {
    let rules = [
      try rule(.block, "203.0.113.0/24", "1-1023", .udp), try rule(.allow, "www.example.com"),
    ]
    let data = try JSONEncoder().encode(rules)
    #expect(try JSONDecoder().decode([Rule].self, from: data) == rules)
    let broken = String(decoding: data, as: UTF8.self).replacing(
      "203.0.113.0", with: "203.0.113")
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode([Rule].self, from: Data(broken.utf8))
    }
  }

  @Test func a_rule_ends_at_its_time() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var rule = try rule(.block, "example.com")
    #expect(rule.counts(at: now))
    rule.ends = now
    #expect(!rule.counts(at: now))
    rule.ends = now + 1
    #expect(rule.counts(at: now))
    rule.isOn = false
    #expect(!rule.counts(at: now))
  }

  @Test(arguments: ["0", "-1", "1-", "9-8", "65536", "a", "", "1-2-3", "+5", " 5"])
  func refuses_ports_that_are_none(_ text: String) { #expect(Ports(text) == nil) }
}

struct BlocklistTests {
  @Test func reads_the_usual_forms() {
    let list = Blocklist(
      """
      # a list
      ! another comment
      [Adblock Plus 2.0]
      0.0.0.0 ads.example.com   # why
      127.0.0.1 a.example.net b.example.net
      127.0.0.1 localhost
      ::1 ip6-loopback
      plain.example.org
      ||tracker.example.com^
      *.wild.example.com
      UPPER.Example.COM.
      203.0.113.9
      198.51.100.0/24
      2a00:db8::/32\r
      """)
    #expect(
      Set(list.domains.map(\.description)) == [
        "ads.example.com", "a.example.net", "b.example.net", "plain.example.org",
        "tracker.example.com", "wild.example.com", "upper.example.com",
      ])
    #expect(
      Set(list.networks.map(\.description)) == [
        "203.0.113.9", "198.51.100.0/24", "2a00:db8::/32",
      ])
    #expect(list.skipped == 0)
  }

  /// Each of these would leave a Mac without a network.
  @Test(arguments: [
    "0.0.0.0/0", "::/0", "0.0.0.0/1", "com", "||net^", "127.0.0.1", "192.168.0.0/16", "192.168.1.1",
    "10.0.0.0/7", "fe80::/10", "224.0.0.0/4", "::1", "2000::/3", "255.255.255.255",
    "100.100.100.100",
    "||example.com^$third-party", "203.0.113.1 example.com", "<html><head>", "example..com",
  ])
  func a_list_cannot_block_what_a_mac_needs(_ line: String) {
    let list = Blocklist(line)
    #expect(list.isEmpty)
    #expect(list.skipped > 0)
  }

  @Test func names_are_what_dns_can_ask_for() {
    for text in ["a.b", "xn--bcher-kva.example", "_dmarc.example.com", "a-b.c1", "3com.com"] {
      #expect(Domain(text) != nil, "\(text)")
    }
    let long = String(repeating: "a", count: 64)
    for text in [
      "", ".", "a..b", "-a.b", "a-.b", "a b", "b\u{fc}cher.example", "\(long).com", "1.2.3", "a.b/",
    ] {
      #expect(Domain(text) == nil, "\(text)")
    }
  }

  @Test func a_long_list_is_read_and_asked_quickly() {
    let text = (0..<300_000).map { "0.0.0.0 host\($0).ads\($0 % 977).example" }
    let clock = ContinuousClock()
    var list = Blocklist()
    let reading = clock.measure { list = Blocklist(text.joined(separator: "\n")) }
    #expect(list.domains.count == 300_000)
    let names = Names(list: list)
    #expect(Domain("www.host977.ads0.example").map(names.blocks) == true)
    #expect(Domain("host977.ads1.example").map(names.blocks) == false)
    #expect(reading < .seconds(60))
  }
}
