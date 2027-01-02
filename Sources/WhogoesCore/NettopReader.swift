/// Reads what `nettop -L 1 -n -x -J bytes_in,bytes_out,interface,state` writes: a line with the names of the columns,
/// then a line for each process, followed by one for each of its sockets. The reader stays the same for all looks.
package struct NettopReader: Sendable {
  package struct Sample: Sendable, Equatable {
    package var sockets: [RawSocket] = []
    /// Lines that could not be read. What they said is unknown.
    package var unread = 0

    package init() {}
  }

  private struct Columns {
    let count: Int
    let received: Int
    let sent: Int
    let state: Int?
    let interface: Int?
  }

  private var columns: Columns?
  private var sample = Sample()
  private var process: (id: Int32, name: String)?
  private var isFirst = true
  private var opened: Set<String> = []

  package init() {}

  /// What was seen in one look. Nothing when it wrote no columns, which is not the same as no sockets.
  package mutating func finish() -> Sample? {
    defer {
      if columns != nil { isFirst = false }
      (columns, process, sample, opened) = (nil, nil, Sample(), [])
    }
    return columns == nil ? nil : sample
  }

  package mutating func read(_ line: String) {
    let line = line.last == "\r" ? line.dropLast() : line[...]
    let fields = line.split(separator: ",", omittingEmptySubsequences: false)
    if line.first == ",", fields.contains("bytes_in"), fields.contains("bytes_out") {
      columns = Columns(
        count: fields.count, received: fields.firstIndex(of: "bytes_in") ?? 0,
        sent: fields.firstIndex(of: "bytes_out") ?? 0, state: fields.firstIndex(of: "state"),
        interface: fields.firstIndex(of: "interface"))
      return
    }
    guard !line.isEmpty else { return }
    guard let columns, fields.count >= columns.count else {
      sample.unread += 1
      return
    }
    // A name can have commas in it, so the columns are counted from the end.
    let extra = fields.count - columns.count
    let title = fields[...extra].joined(separator: ",")
    let values = Array(fields[extra...])
    // A program can have a name like a socket. But only sockets have an interface, unless they wait
    // for anybody.
    let isPlaced = columns.interface.map { !values[$0].isEmpty } ?? true
    if let (transport, local, remote) = Self.ends(title),
      isPlaced || remote == .init(address: nil, port: 0)
    {
      add(transport, local, remote, title, values, columns)
    } else if title.contains("<->") {
      // A socket of a kind that is not known here, or a program whose sockets would count for the one before it.
      if !isPlaced { process = nil }
      sample.unread += 1
    } else if let dot = title.lastIndex(of: "."), let id = Int32(title[title.index(after: dot)...])
    {
      process = (id, String(title[..<dot]))
    } else {
      process = nil
      sample.unread += 1
    }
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
        amount: amount, isOlder: isFirst))
  }

  /// `tcp4 192.0.2.1:50000<->198.51.100.7:443`, or with dots before the ports in `tcp6`.
  private static func ends(_ title: String) -> (Transport, RawSocket.End, RawSocket.End)? {
    let kinds: [(String, Transport, Character)] = [
      ("tcp4 ", .tcp, ":"), ("udp4 ", .udp, ":"), ("quic4 ", .quic, ":"),
      ("tcp6 ", .tcp, "."), ("udp6 ", .udp, "."), ("quic6 ", .quic, "."),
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
