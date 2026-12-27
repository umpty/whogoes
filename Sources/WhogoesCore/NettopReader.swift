/// Reads what `nettop -L 0 -n -x -J bytes_in,bytes_out,interface,state` writes: a line with the names of the columns,
/// then a line for each process, followed by one for each of its sockets.
package struct NettopReader: Sendable {
  package struct Sample: Sendable, Equatable {
    package var sockets: [RawSocket] = []
    /// Lines that could not be read. What they said is unknown.
    package var unread = 0
  }

  private struct Columns {
    let count: Int
    let received: Int
    let sent: Int
    let state: Int?
  }

  private var columns: Columns?
  private var sample = Sample()
  private var process: (id: Int32, name: String)?
  private var isFirst = true
  private var seen: Set<String> = []
  private var opened: Set<String> = []

  package init() {}

  /// Returns a sample when `line` is the start of the next one.
  package mutating func read(_ line: String) -> Sample? {
    let line = line.last == "\r" ? line.dropLast() : line[...]
    let fields = line.split(separator: ",", omittingEmptySubsequences: false)
    if line.first == ",", fields.contains("bytes_in"), fields.contains("bytes_out") {
      return begin(fields)
    }
    guard !line.isEmpty else { return nil }
    guard let columns, fields.count >= columns.count else {
      sample.unread += 1
      return nil
    }
    // A name can have commas in it, so the columns are counted from the end.
    let extra = fields.count - columns.count
    let title = fields[...extra].joined(separator: ",")
    let values = Array(fields[extra...])
    if let (transport, local, remote) = Self.ends(title) {
      add(transport, local, remote, title, values, columns)
    } else if let dot = title.lastIndex(of: "."), let id = Int32(title[title.index(after: dot)...])
    {
      process = (id, String(title[..<dot]))
    } else {
      process = nil
      sample.unread += 1
    }
    return nil
  }

  private mutating func begin(_ fields: [Substring]) -> Sample? {
    defer {
      columns = Columns(
        count: fields.count, received: fields.firstIndex(of: "bytes_in") ?? 0,
        sent: fields.firstIndex(of: "bytes_out") ?? 0, state: fields.firstIndex(of: "state"))
      sample = Sample()
      process = nil
      opened = []
    }
    guard columns != nil else { return nil }
    (seen, isFirst) = (opened, false)
    return sample
  }

  private mutating func add(
    _ transport: Transport, _ local: RawSocket.End, _ remote: RawSocket.End, _ title: String,
    _ values: [Substring], _ columns: Columns
  ) {
    guard let process else {
      sample.unread += 1
      return
    }
    var id = "nettop \(process.id) \(title)"
    // Two sockets can look the same, such as two that wait on the same port.
    while opened.contains(id) { id += "+" }
    opened.insert(id)
    let amount: Amount? =
      if let received = UInt64(values[columns.received]), let sent = UInt64(values[columns.sent]) {
        Amount(received: received, sent: sent)
      } else { nil }
    sample.sockets.append(
      RawSocket(
        id: id, process: process.id, name: process.name, transport: transport, local: local,
        remote: remote, isListening: columns.state.map { values[$0] == "Listen" } ?? false,
        amount: amount, isOlder: isFirst && !seen.contains(id)))
  }

  /// `tcp4 192.0.2.1:50000<->198.51.100.7:443`, or with dots before the ports in `tcp6`.
  private static func ends(_ title: String) -> (Transport, RawSocket.End, RawSocket.End)? {
    let kinds: [(String, Transport, Character)] = [
      ("tcp4 ", .tcp, ":"), ("udp4 ", .udp, ":"), ("tcp6 ", .tcp, "."), ("udp6 ", .udp, "."),
    ]
    guard let (prefix, transport, mark) = kinds.first(where: { title.hasPrefix($0.0) }),
      let middle = title.firstRange(of: "<->"),
      let local = end(title[..<middle.lowerBound].dropFirst(prefix.count), mark),
      let remote = end(title[middle.upperBound...], mark)
    else { return nil }
    return (transport, local, remote)
  }

  private static func end(_ text: Substring, _ mark: Character) -> RawSocket.End? {
    guard let place = text.lastIndex(of: mark) else { return nil }
    let host = text[..<place].prefix { $0 != "%" }
    let port = text[text.index(after: place)...]
    guard let number = port == "*" ? 0 : UInt16(port) else { return nil }
    if host == "*" { return RawSocket.End(address: nil, port: number) }
    guard let address = Address(host) else { return nil }
    return RawSocket.End(address: address, port: number)
  }
}
