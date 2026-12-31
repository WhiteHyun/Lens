import Darwin
import Testing
@testable import ProxyEngine

@Suite(.serialized)
@MainActor
struct ProxyServerTests {
  @Test
  func `occupied configured port falls back and reports the listener endpoint`() async throws {
    let occupiedSocket = try Self.makeListeningSocket()
    defer { Darwin.close(occupiedSocket.fileDescriptor) }

    let server = Self.makeServer(
      configuration: ProxyConfiguration(
        port: occupiedSocket.port,
        bindAddress: "127.0.0.1",
        mitmEnabled: false,
        maxPortRetries: 10,
      )
    )

    try await server.start()
    let endpoint = try #require(server.boundEndpoint)

    #expect(endpoint.host == "127.0.0.1")
    #expect(endpoint.port != occupiedSocket.port)
    #expect(endpoint.port > occupiedSocket.port)

    try await server.stop()
    #expect(server.boundEndpoint == nil)
  }

  @Test
  func `ephemeral bind reports the port assigned by the channel`() async throws {
    let server = Self.makeServer(
      configuration: ProxyConfiguration(
        port: 0,
        bindAddress: "127.0.0.1",
        mitmEnabled: false,
        maxPortRetries: 1,
      )
    )

    try await server.start()
    let endpoint = try #require(server.boundEndpoint)

    #expect(endpoint == ProxyEndpoint(host: "127.0.0.1", port: endpoint.port))
    #expect(endpoint.port > 0)

    try await server.stop()
  }

  @Test
  func `accepted connection port replaces an ephemeral handler port`() {
    let configuration = ProxyConfiguration(port: 0, bindAddress: "127.0.0.1")

    let resolved = ProxyServer.handlerConfiguration(
      configuration,
      acceptedConnectionPort: 49152,
    )

    #expect(resolved.port == 49152)
    #expect(CertPathMatcher.extractCertPath(
      from: "http://127.0.0.1:49152/cert",
      proxyPort: resolved.port,
    ) == "/cert")
  }

  @Test
  func `endpoint formats IPv6 authorities and escapes scope identifiers for URLs`() {
    let loopback = ProxyEndpoint(host: "::1", port: 9090)
    let scoped = ProxyEndpoint(host: "fe80::1%en0", port: 9091)

    #expect(loopback.displayAddress == "[::1]:9090")
    #expect(loopback.urlAuthority == "[::1]:9090")
    #expect(scoped.displayAddress == "[fe80::1%en0]:9091")
    #expect(scoped.urlAuthority == "[fe80::1%25en0]:9091")
    #expect(ProxyEndpoint(host: "::", port: 9090).isWildcard)
    #expect(ProxyEndpoint(host: "0.0.0.0", port: 9090).isWildcard)
  }

  private static func makeServer(configuration: ProxyConfiguration) -> ProxyServer {
    ProxyServer(
      configuration: configuration,
      trafficStore: TrafficStore(),
      breakpointEngine: BreakpointEngine(),
      mapLocalEngine: MapLocalEngine(),
      rewriteEngine: RewriteEngine(),
    )
  }

  private static let portsBelowEphemeralRange = 20000 ..< 49000

  private static func makeListeningSocket() throws -> (fileDescriptor: Int32, port: Int) {
    var failure = SocketTestError(operation: "bind", code: EADDRINUSE)
    for port in portsBelowEphemeralRange.shuffled().prefix(20) {
      do {
        return try (listen(on: port), port)
      } catch let error as SocketTestError {
        failure = error
      }
    }
    throw failure
  }

  private static func listen(on port: Int) throws -> Int32 {
    let fileDescriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard fileDescriptor >= 0 else {
      throw SocketTestError(operation: "socket", code: errno)
    }

    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = in_port_t(port).bigEndian
    address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

    let bindResult = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
        Darwin.bind(fileDescriptor, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard bindResult == 0 else {
      let code = errno
      Darwin.close(fileDescriptor)
      throw SocketTestError(operation: "bind", code: code)
    }

    guard Darwin.listen(fileDescriptor, 1) == 0 else {
      let code = errno
      Darwin.close(fileDescriptor)
      throw SocketTestError(operation: "listen", code: code)
    }

    return fileDescriptor
  }
}

private struct SocketTestError: Error {
  let operation: String
  let code: Int32
}
