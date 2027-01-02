import Foundation

// download <bytes>: fetches that many bytes of a large file over TCP, and the front page of a host that speaks HTTP/3 a hundred times
// over QUIC, with URLSession. Prints how many bytes of content arrived each way, then stays a while so that nettop
// sees the connections.
let arguments = CommandLine.arguments
guard arguments.count == 2, let size = Int(arguments[1]) else {
  FileHandle.standardError.write(Data("usage: download <bytes>\n".utf8))
  exit(2)
}

let session = URLSession(configuration: .default)

func fetch(_ address: String, first: Int? = nil) -> Int {
  var request = URLRequest(url: URL(string: address)!)
  request.assumesHTTP3Capable = true
  request.cachePolicy = .reloadIgnoringLocalCacheData
  request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
  if let first { request.setValue("bytes=0-\(first - 1)", forHTTPHeaderField: "Range") }
  let done = DispatchSemaphore(value: 0)
  var got = 0
  session.dataTask(with: request) { data, _, _ in
    got = data?.count ?? 0
    done.signal()
  }.resume()
  _ = done.wait(timeout: .now() + 60)
  return got
}

let tcp = fetch("https://nbg1-speed.hetzner.com/100MB.bin", first: size)
var quic = 0
for _ in 0..<100 { quic += fetch("https://www.google.com/") }
print(tcp, quic)
sleep(15)
exit(tcp == size && quic > 1_000_000 ? 0 : 1)
