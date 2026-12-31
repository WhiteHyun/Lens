import Darwin
import Foundation
import Testing
@testable import ProxyEngine

struct TrafficClientAppTests {
  @Test(arguments: [
    ("/Applications/Figma.app/Contents/MacOS/Figma", "/Applications/Figma.app"),
    (
      "/Applications/Figma.app/Contents/Frameworks/Figma Helper.app/Contents/MacOS/Figma Helper",
      "/Applications/Figma.app",
    ),
    (
      "/Applications/Browser.app/Contents/Frameworks/Core.framework/Versions/A/Helpers/Browser Helper.app/Contents/MacOS/Browser Helper",
      "/Applications/Browser.app",
    ),
    ("/Applications/Browser.app/Contents/Resources/agent-server-resources/dist/agent-server", "/Applications/Browser.app"),
    (
      "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator",
      "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app",
    ),
    (
      "/Users/me/Library/Developer/CoreSimulator/Devices/A1/data/Containers/Bundle/Application/B2/Orders.app/Orders",
      "/Users/me/Library/Developer/CoreSimulator/Devices/A1/data/Containers/Bundle/Application/B2/Orders.app",
    ),
  ])
  func `a process is the app its executable lives in`(executable: String, bundle: String) {
    #expect(TrafficClientApp.bundlePath(ofExecutable: executable) == bundle)
  }

  @Test
  func `a process outside any app has no bundle`() {
    #expect(TrafficClientApp.bundlePath(ofExecutable: "/usr/bin/curl") == nil)
    #expect(TrafficClientApp.bundlePath(ofExecutable: "/opt/homebrew/Cellar/node/26.1.0/bin/node") == nil)
    #expect(TrafficClientApp.bundlePath(ofExecutable: "/Users/me/tools.app") == nil)
  }

  @Test
  func `only a service outside any app answers for the app it works for`() {
    let webKit = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/"
      + "com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking"
    #expect(TrafficClientApp.isSharedService(executable: webKit))
    #expect(!TrafficClientApp.isSharedService(executable: "/usr/bin/curl"))
    #expect(
      !TrafficClientApp.isSharedService(
        executable: "/Applications/Xcode.app/Contents/SharedFrameworks/LLDBRPC.framework/Versions/A/Resources/lldb-rpc-server"
      )
    )
  }

  @Test
  func `an app is named by its Info.plist, then by its file`() {
    let figma = TrafficClientApp.make(
      executable: "/Applications/Figma.app/Contents/Frameworks/Figma Helper.app/Contents/MacOS/Figma Helper"
    ) { path in
      #expect(path == "/Applications/Figma.app")
      return ["CFBundleName": "Figma", "CFBundleIdentifier": "com.figma.Desktop"]
    }
    #expect(figma == TrafficClientApp(name: "Figma", bundleIdentifier: "com.figma.Desktop", path: "/Applications/Figma.app"))
    #expect(figma.id == "com.figma.Desktop")

    let displayName = TrafficClientApp.make(executable: "/Applications/Maps.app/Contents/MacOS/Maps") { _ in
      ["CFBundleDisplayName": "지도", "CFBundleName": "Maps"]
    }
    #expect(displayName.name == "지도")

    let unreadable = TrafficClientApp.make(executable: "/Applications/Old Tool.app/Contents/MacOS/tool") { _ in nil }
    #expect(unreadable == TrafficClientApp(name: "Old Tool", path: "/Applications/Old Tool.app"))
    #expect(unreadable.id == "/Applications/Old Tool.app")

    let curl = TrafficClientApp.make(executable: "/usr/bin/curl") { _ in
      Issue.record("a bare executable has no Info.plist to read")
      return nil
    }
    #expect(curl == TrafficClientApp(name: "curl", path: "/usr/bin/curl"))
  }

  @Test
  func `a page left open over a cleared capture is still named for its app`() {
    let figma = TrafficClientApp(name: "Figma", bundleIdentifier: "com.figma.Desktop", path: "/Applications/Figma.app")
    var roster = TrafficClientRoster()
    roster.add(.thisMac, host: "api.figma.com", headers: [], app: figma)
    #expect(roster.appName(figma.id, of: .thisMac) == "Figma")

    roster.removeAll()
    #expect(roster.appName(figma.id, of: .thisMac) == "com.figma.Desktop")
    #expect(roster.appName("/Applications/Old Tool.app", of: .thisMac) == "Old Tool")
    #expect(roster.appName("/usr/bin/curl", of: .thisMac) == "curl")
  }

  @Test(arguments: [AF_INET, AF_INET6])
  func `the resolver finds the process that opened a loopback connection`(family: Int32) throws {
    let connection = try LoopbackConnection(family: family)
    defer { connection.close() }

    let resolver = ClientProcessResolver()
    #expect(resolver.pid(clientPort: connection.clientPort, proxyPort: connection.serverPort) == getpid())
    #expect(resolver.pid(clientPort: connection.clientPort, proxyPort: connection.serverPort &+ 1) == nil)

    let app = try #require(resolver.app(clientPort: connection.clientPort, proxyPort: connection.serverPort))
    #expect(!app.name.isEmpty)
    #expect(resolver.app(clientPort: connection.clientPort, proxyPort: connection.serverPort) == app)
  }

  @Test
  func `a client at the address it reached the proxy at is this Mac`() {
    #expect(TrafficClientID.isOnThisMac(client: "192.168.0.214", proxy: "192.168.0.214"))
    #expect(TrafficClientID.isOnThisMac(client: "192.168.0.214", proxy: "::ffff:192.168.0.214"))
    #expect(TrafficClientID.isOnThisMac(client: "127.0.0.1", proxy: "192.168.0.214"))
    #expect(TrafficClientID.isOnThisMac(client: "::1", proxy: nil))
    #expect(!TrafficClientID.isOnThisMac(client: "192.168.0.220", proxy: "192.168.0.214"))
    #expect(!TrafficClientID.isOnThisMac(client: nil, proxy: "192.168.0.214"))
    #expect(!TrafficClientID.isOnThisMac(client: "192.168.0.214", proxy: nil))

    #expect(TrafficClientID.recordedAddress(client: "192.168.0.214", proxy: "192.168.0.214") == "127.0.0.1")
    #expect(TrafficClientID(clientAddress: "127.0.0.1") == .thisMac)
    #expect(TrafficClientID.recordedAddress(client: "::1", proxy: "::1") == "::1")
    #expect(TrafficClientID.recordedAddress(client: "192.168.0.220", proxy: "192.168.0.214") == "192.168.0.220")
    #expect(TrafficClientID.recordedAddress(client: nil, proxy: "192.168.0.214") == nil)
  }

  @Test
  func `a socket's address reads as the proxy's address is spelled`() {
    var ipv4 = [UInt8](repeating: 0, count: 16)
    ipv4.replaceSubrange(12..., with: [192, 168, 0, 214])
    #expect(ClientProcessResolver.addressText(ipv4, isIPv4: true) == "192.168.0.214")

    var mapped = ipv4
    mapped[10] = 0xFF
    mapped[11] = 0xFF
    #expect(ClientProcessResolver.addressText(mapped, isIPv4: false) == "192.168.0.214")
    #expect(ClientProcessResolver.addressText(mapped, isIPv4: false) == TrafficClientID.normalized("::FFFF:192.168.0.214"))

    var ipv6 = [UInt8](repeating: 0, count: 16)
    ipv6.replaceSubrange(0 ..< 4, with: [0x20, 0x01, 0x0D, 0xB8])
    ipv6[15] = 0x1C
    #expect(ClientProcessResolver.addressText(ipv6, isIPv4: false) == TrafficClientID.normalized("2001:DB8::1C"))

    #expect(ClientProcessResolver.addressText([1, 2, 3, 4], isIPv4: true) == nil)
  }

  @Test(.enabled(if: NetworkAddress.ownIPv4 != nil, "needs a network address besides loopback"))
  func `a loopback connection on the same ports doesn't answer for the network address`() throws {
    let address = try #require(NetworkAddress.ownIPv4)
    let connection = try LoopbackConnection(family: AF_INET)
    defer { connection.close() }

    #expect(
      ClientProcessResolver()
        .pid(clientPort: connection.clientPort, proxyPort: connection.serverPort, proxyAddress: address) == nil
    )
    #expect(
      ClientProcessResolver()
        .pid(clientPort: connection.clientPort, proxyPort: connection.serverPort, proxyAddress: "127.0.0.1") == getpid()
    )
  }

  @Test(.enabled(if: NetworkAddress.ownIPv4 != nil, "needs a network address besides loopback"))
  func `the resolver finds a process that connected through the Mac's network address`() throws {
    let address = try #require(NetworkAddress.ownIPv4)
    let connection = try LoopbackConnection(family: AF_INET, address: address)
    defer { connection.close() }

    #expect(ClientProcessResolver().pid(clientPort: connection.clientPort, proxyPort: connection.serverPort) == nil)
    #expect(
      ClientProcessResolver()
        .pid(clientPort: connection.clientPort, proxyPort: connection.serverPort, proxyAddress: "192.0.2.1") == nil
    )
    #expect(
      ClientProcessResolver()
        .pid(clientPort: connection.clientPort, proxyPort: connection.serverPort, proxyAddress: address) == getpid()
    )
  }

  @Test
  func `a look-up put off after a miss is answered when asked again`() async throws {
    let connection = try LoopbackConnection(family: AF_INET)
    defer { connection.close() }

    let resolver = ClientProcessResolver()
    #expect(resolver.lookUp(clientPort: connection.clientPort, proxyPort: connection.serverPort &+ 1) == .notFound)
    #expect(resolver.lookUp(clientPort: connection.clientPort, proxyPort: connection.serverPort) == .deferred)

    try await Task.sleep(for: .milliseconds(80))
    guard case .found = resolver.lookUp(clientPort: connection.clientPort, proxyPort: connection.serverPort) else {
      Issue.record("the look-up should find this process once the wait is over")
      return
    }
  }

  @Test
  func `a roster lists this Mac's apps and the hosts each called`() {
    let figma = TrafficClientApp(name: "Figma", bundleIdentifier: "com.figma.Desktop", path: "/Applications/Figma.app")
    let slack = TrafficClientApp(name: "Slack", bundleIdentifier: "com.tinyspeck.slackmacgap", path: "/Applications/Slack.app")
    var roster = TrafficClientRoster()
    #expect(!roster.hasApps)

    roster.add(.thisMac, host: "api.figma.com", headers: [], app: figma)
    #expect(roster.hasApps)
    #expect(!roster.hasSeveralSenders)

    roster.add(.thisMac, host: "api.figma.com", headers: [], app: figma)
    roster.add(.thisMac, host: "static.figma.com", headers: [], app: figma)
    roster.add(.thisMac, host: "slack.com", headers: [], app: slack)
    #expect(roster.hasSeveralSenders)
    #expect(roster.apps(of: .thisMac).map(\.app.name) == ["Figma", "Slack"])
    #expect(roster.apps(of: .thisMac).map(\.count) == [3, 1])
    #expect(roster.hosts(of: .thisMac, app: figma.id).map(\.host) == ["api.figma.com", "static.figma.com"])
    #expect(roster.hosts(of: .thisMac, app: figma.id).map(\.count) == [2, 1])
    #expect(roster.hosts(of: .thisMac).count == 3)
    #expect(roster.app(slack.id, of: .thisMac) == slack)
    #expect(roster.hasSeveralSenders(of: .thisMac))
    #expect(!roster.hasSeveralSenders(of: .thisMac, host: "api.figma.com"))
    roster.add(.thisMac, host: "api.figma.com", headers: [])
    #expect(roster.hasSeveralSenders(of: .thisMac, host: "api.figma.com"))
    #expect(!roster.hasSeveralSenders(of: .thisMac, host: "slack.com"))

    roster.add(.device("192.168.0.12"), host: "example.com", headers: [], app: slack)
    #expect(roster.apps(of: .device("192.168.0.12")).isEmpty)
  }

  @Test
  func `requests with no app named count as one more sender`() {
    let figma = TrafficClientApp(name: "Figma", path: "/Applications/Figma.app")
    var roster = TrafficClientRoster()
    roster.add(.thisMac, host: "api.figma.com", headers: [], app: figma)
    roster.add(.thisMac, host: "example.com", headers: [])
    #expect(roster.hasSeveralSenders)
  }

  @Test
  @MainActor
  func `a filter keeps one app's requests`() {
    let figma = TrafficClientApp(name: "Figma", bundleIdentifier: "com.figma.Desktop", path: "/Applications/Figma.app")
    let fromFigma = Self.transaction(app: figma)
    let unnamed = Self.transaction(app: nil)

    let filter = TrafficFilter(clientFilter: .thisMac, clientAppFilter: figma.id)
    #expect(filter.matches(fromFigma))
    #expect(!filter.matches(unnamed))
    #expect(TrafficFilter(clientFilter: .thisMac).matches(unnamed))
  }

  @Test
  @MainActor
  func `the app crosses from the core to the app with its row`() throws {
    let figma = TrafficClientApp(name: "Figma", bundleIdentifier: "com.figma.Desktop", path: "/Applications/Figma.app")
    let row = TrafficRow(Self.transaction(app: figma))
    let decoded = try JSONDecoder().decode(TrafficRow.self, from: JSONEncoder().encode(row))
    #expect(decoded.clientApp == figma)
    #expect(HttpTransaction(mirroring: decoded).clientApp == figma)

    let older = TrafficRow(Self.transaction(app: nil))
    #expect(try JSONDecoder().decode(TrafficRow.self, from: JSONEncoder().encode(older)).clientApp == nil)
  }

  @MainActor
  private static func transaction(app: TrafficClientApp?) -> HttpTransaction {
    HttpTransaction(
      sequenceNumber: 0,
      method: "GET",
      url: URL(string: "https://api.figma.com/v1/files")!,
      host: "api.figma.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      clientAddress: "127.0.0.1",
      clientApp: app,
    )
  }
}

private struct LoopbackConnection {
  struct Failure: Error {
    let step: String
    let code: Int32
  }

  private let listener: Int32
  private let client: Int32
  private let accepted: Int32
  let clientPort: Int
  let serverPort: Int

  init(family: Int32, address: String = "127.0.0.1") throws {
    let listener = socket(family, SOCK_STREAM, 0)
    guard listener >= 0 else { throw Failure(step: "socket", code: errno) }
    guard Self.withLoopback(family: family, address: address, port: 0, { bind(listener, $0, $1) }) == 0 else {
      throw Failure(step: "bind", code: errno)
    }
    guard listen(listener, 1) == 0 else { throw Failure(step: "listen", code: errno) }
    let serverPort = try Self.port(of: listener)

    let client = socket(family, SOCK_STREAM, 0)
    guard Self.withLoopback(family: family, address: address, port: serverPort, { connect(client, $0, $1) }) == 0 else {
      throw Failure(step: "connect", code: errno)
    }
    let accepted = accept(listener, nil, nil)
    guard accepted >= 0 else { throw Failure(step: "accept", code: errno) }

    self.listener = listener
    self.client = client
    self.accepted = accepted
    self.serverPort = serverPort
    clientPort = try Self.port(of: client)
  }

  func close() {
    for descriptor in [accepted, client, listener] {
      _ = Darwin.close(descriptor)
    }
  }

  private static func port(of descriptor: Int32) throws -> Int {
    var storage = sockaddr_storage()
    var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
    let result = withUnsafeMutablePointer(to: &storage) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
    }
    guard result == 0 else { throw Failure(step: "getsockname", code: errno) }
    let port = withUnsafePointer(to: &storage) {
      $0.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_port }
    }
    return Int(in_port_t(bigEndian: port))
  }

  private static func withLoopback(
    family: Int32,
    address ipv4: String,
    port: Int,
    _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32,
  ) -> Int32 {
    if family == AF_INET6 {
      var address = sockaddr_in6()
      address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
      address.sin6_family = sa_family_t(AF_INET6)
      address.sin6_addr = in6addr_loopback
      address.sin6_port = in_port_t(port).bigEndian
      return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
      }
    }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr(ipv4)
    address.sin_port = in_port_t(port).bigEndian
    return withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
  }
}

@Suite(.serialized)
@MainActor
struct ClientAppCaptureTests {
  @Test(arguments: [
    ("http", "GET"),
    ("https", "CONNECT"),
  ])
  func `a request through the proxy carries the app that sent it`(scheme: String, method: String) async throws {
    let transaction = try await Self.captureCurl(scheme: scheme, bindAddress: "127.0.0.1", proxyHost: "127.0.0.1")
    #expect(transaction.method == method)
    #expect(transaction.clientID == .thisMac)
    #expect(transaction.clientApp == TrafficClientApp(name: "curl", path: "/usr/bin/curl"))
  }

  @Test(
    .enabled(if: NetworkAddress.ownIPv4 != nil, "needs a network address besides loopback"),
    arguments: ["http", "https"],
  )
  func `a request through the Mac's network address is this Mac's, with its app`(scheme: String) async throws {
    let address = try #require(NetworkAddress.ownIPv4)
    let transaction = try await Self.captureCurl(scheme: scheme, bindAddress: address, proxyHost: address)
    #expect(transaction.clientAddress == "127.0.0.1")
    #expect(transaction.clientID == .thisMac)
    #expect(transaction.clientApp == TrafficClientApp(name: "curl", path: "/usr/bin/curl"))
  }

  private static func captureCurl(scheme: String, bindAddress: String, proxyHost: String) async throws -> HttpTransaction {
    let upstream = try OneShotHTTPServer()
    let store = TrafficStore()
    let server = ProxyServer(
      configuration: ProxyConfiguration(
        port: 0,
        bindAddress: bindAddress,
        mitmEnabled: false,
        inspectedHosts: ["127.0.0.1"],
      ),
      trafficStore: store,
      breakpointEngine: BreakpointEngine(),
      mapLocalEngine: MapLocalEngine(),
      rewriteEngine: RewriteEngine(),
    )
    try await server.start()
    let endpoint = try #require(server.boundEndpoint)

    let curl = Process()
    curl.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    curl.arguments = [
      "-s",
      "-o",
      "/dev/null",
      "-m",
      "5",
      "-x",
      "http://\(proxyHost):\(endpoint.port)",
      "\(scheme)://127.0.0.1:\(upstream.port)/orders",
    ]
    try curl.run()

    for _ in 0 ..< 500 where store.transactions.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    curl.terminate()
    curl.waitUntilExit()
    try await server.stop()

    let transaction = try #require(store.transactions.first)
    #expect(store.clientRoster.apps(of: .thisMac).map(\.app.name) == ["curl"])
    return transaction
  }
}

enum NetworkAddress {
  static let ownIPv4: String? = {
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0 else { return nil }
    defer { freeifaddrs(first) }
    var cursor = first
    while let interface = cursor {
      defer { cursor = interface.pointee.ifa_next }
      let flags = Int32(interface.pointee.ifa_flags)
      guard
        flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
        let address = interface.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET)
      else { continue }
      var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      let written = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
        inet_ntop(AF_INET, &$0.pointee.sin_addr, &text, socklen_t(text.count))
      }
      if written != nil {
        return String(cString: text)
      }
    }
    return nil
  }()
}

private struct OneShotHTTPServer {
  struct Failure: Error {
    let step: String
    let code: Int32
  }

  let port: Int

  init() throws {
    let listener = socket(AF_INET, SOCK_STREAM, 0)
    guard listener >= 0 else { throw Failure(step: "socket", code: errno) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
        bind(listener, pointer, length) == 0 && listen(listener, 1) == 0 && getsockname(listener, pointer, &length) == 0
      }
    }
    guard bound else {
      Darwin.close(listener)
      throw Failure(step: "listen", code: errno)
    }
    port = Int(in_port_t(bigEndian: address.sin_port))

    Thread.detachNewThread {
      defer { Darwin.close(listener) }
      var waiting = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
      guard poll(&waiting, 1, 10000) > 0 else { return }
      let connection = accept(listener, nil, nil)
      guard connection >= 0 else { return }
      defer { Darwin.close(connection) }
      var buffer = [UInt8](repeating: 0, count: 4096)
      _ = read(connection, &buffer, buffer.count)
      let response = Array("HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
      _ = write(connection, response, response.count)
    }
  }
}
