/// The rules as macOS can hold everybody to them: networks for the packet filter and names for the resolver.
package struct Enforcement: Sendable, Equatable {
  /// Packets to `networks` are blocked, except those to `holes`. The narrowest network decides.
  package struct Block: Sendable, Equatable {
    package var networks: Set<Network>
    package var holes: Set<Network>
    package let ports: Ports
    package let transport: Transport?
  }

  package private(set) var blocks: [Block] = []
  package private(set) var names: Names
  /// Rules that nothing on this Mac can hold a program to.
  package private(set) var refused: [Rule] = []

  /// `rules` are those that count now. `list` has less to say than any rule.
  package init(rules: [Rule], list: Blocklist = Blocklist()) {
    refused = rules.filter { !Self.isPossible($0) }
    let rules = rules.filter(Self.isPossible)
    names = Names(rules: rules, list: list)
    let network = rules.compactMap { rule -> (Rule, Network)? in
      if case .network(let network) = rule.target { (rule, network) } else { nil }
    }
    let allowing = network.filter { $0.0.action == .allow }
    for (rule, target) in network where rule.action == .block {
      let stronger = allowing.filter { $0.0.isStronger(than: rule) }
      add([target], ports: rule.ports, transport: rule.transport, except: stronger)
    }
    if !list.networks.isEmpty {
      add(list.networks, ports: .all, transport: nil, except: allowing)
    }
  }

  /// The resolver knows no ports, so a domain can only be blocked as a whole.
  package static func isPossible(_ rule: Rule) -> Bool {
    guard rule.program == nil else { return false }
    if case .domain = rule.target { return rule.ports == .all && rule.transport == nil }
    return true
  }

  /// Cuts the ports into parts for which the same exceptions count. A rule that passes packets is never made, because
  /// it would also open what another firewall on this Mac has closed.
  private mutating func add(
    _ networks: Set<Network>, ports: Ports, transport: Transport?, except: [(Rule, Network)]
  ) {
    let transports: [Transport?] =
      transport == nil && except.contains { $0.0.transport != nil } ? [.tcp, .udp] : [transport]
    for transport in transports {
      let except = except.filter { rule, _ in
        (rule.transport == nil || rule.transport == transport)
          && rule.ports.first <= ports.last && ports.first <= rule.ports.last
      }
      var starts: Set<Int> = [Int(ports.first)]
      for (rule, _) in except {
        starts.insert(max(Int(ports.first), Int(rule.ports.first)))
        if rule.ports.last < ports.last { starts.insert(Int(rule.ports.last) + 1) }
      }
      let sorted = starts.sorted()
      for (place, start) in sorted.enumerated() {
        let end = place + 1 < sorted.count ? sorted[place + 1] - 1 : Int(ports.last)
        guard let part = Ports(UInt16(start), UInt16(end)) else { continue }
        let holes = Set(except.filter { $0.0.ports.contains(part) }.map(\.1))
        let left = networks.filter { network in !holes.contains { $0.contains(network) } }
        guard !left.isEmpty else { continue }
        // A list is long and the holes are few, so each hole is only kept where it cuts something.
        let useful = holes.filter { hole in left.contains { $0.contains(hole) } }
        append(Block(networks: left, holes: useful, ports: part, transport: transport))
      }
    }
  }

  private mutating func append(_ block: Block) {
    let same = blocks.firstIndex {
      $0.ports == block.ports && $0.transport == block.transport && $0.holes.isEmpty
        && block.holes.isEmpty
    }
    if let same { blocks[same].networks.formUnion(block.networks) } else { blocks.append(block) }
  }

  package func blocks(_ contact: Contact) -> Bool {
    if let host = contact.host, names.blocks(host) { return true }
    guard let address = contact.address else { return false }
    return blocks.contains { block in
      guard block.ports.contains(contact.port),
        block.transport == nil || block.transport == contact.transport
      else { return false }
      let width = block.networks.filter { $0.contains(address) }.map(\.length).max()
      let hole = block.holes.filter { $0.contains(address) }.map(\.length).max()
      return width.map { $0 > hole ?? -1 } ?? false
    }
  }
}

/// Which names are not answered. The longest name that a rule has decides, and lists come after all rules.
package struct Names: Sendable, Equatable {
  private var rules: [String: Rule.Action] = [:]
  private var list: Set<Domain> = []

  package init(rules: [Rule] = [], list: Blocklist = Blocklist()) {
    for rule in rules {
      guard case .domain(let domain) = rule.target else { continue }
      if self.rules[domain.description] != .block { self.rules[domain.description] = rule.action }
    }
    self.list = list.domains
  }

  /// What a rule says about the name. Missing when there is none for it.
  package func rule(for name: Domain) -> Rule.Action? {
    for parent in name.parents {
      if let action = rules[String(parent)] { return action }
    }
    return nil
  }

  package func blocks(_ name: Domain) -> Bool {
    if let action = rule(for: name) { return action == .block }
    guard !list.isEmpty else { return false }
    return name.parents.contains { parent in Domain(parent).map(list.contains) ?? false }
  }

  package var isEmpty: Bool { !rules.values.contains(.block) && list.isEmpty }
}
