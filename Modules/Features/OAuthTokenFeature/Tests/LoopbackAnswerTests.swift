import Foundation
import LensFoundation
import ProxyEngine
import Testing
@testable import OAuthTokenFeature

@Suite(.serialized)
struct LoopbackAnswerTests {
  private func freePort() throws -> UInt16 {
    let socket = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(socket) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let port = withUnsafeMutablePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address -> UInt16? in
        guard bind(socket, address, length) == 0, getsockname(socket, address, &length) == 0 else { return nil }
        return address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin_port) }
      }
    }
    return try #require(port)
  }

  private static func visit(_ address: String) async throws -> (status: Int, page: String) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    configuration.timeoutIntervalForRequest = 5
    let url = try #require(URL(string: address))
    let (data, response) = try await URLSession(configuration: configuration).data(from: url)
    return try (#require(response as? HTTPURLResponse).statusCode, String(decoding: data, as: UTF8.self))
  }

  @Test
  func `only the visit that is this login's answer ends the wait`() async throws {
    let port = try freePort()
    let redirect = try #require(OAuth2Redirect("http://127.0.0.1:\(port)/callback"))
    let base = "http://127.0.0.1:\(port)"

    let answer = try await LoopbackAnswer.wait(
      on: redirect,
      page: "<p>Back to Lens</p>",
      accepts: { $0.contains("state=mine") },
    ) {
      #expect(try await Self.visit("\(base)/favicon.ico?state=mine").status == 404)
      #expect(try await Self.visit("\(base)/callback?code=x&state=other").status == 404)
      #expect(try await Self.visit("\(base)/callback").status == 404)
      let last = try await Self.visit("\(base)/callback?code=a%2Fb&state=mine")
      #expect(last.status == 200)
      #expect(last.page == "<p>Back to Lens</p>")
    }
    #expect(answer == "code=a%2Fb&state=mine")

    await #expect(throws: (any Error).self) { try await Self.visit("\(base)/callback") }
  }

  @Test
  func `a port in use says so, and the page isn't opened`() async throws {
    let port = try freePort()
    let redirect = try #require(OAuth2Redirect("http://localhost:\(port)/"))
    _ = try await LoopbackAnswer.wait(on: redirect, page: "", accepts: { _ in true }) {
      await #expect(throws: OAuth2TokenError.port(port)) {
        try await LoopbackAnswer.wait(on: redirect, page: "", accepts: { _ in true }) {
          Issue.record("The page was opened")
        }
      }
      _ = try await Self.visit("http://127.0.0.1:\(port)/?code=x")
    }
  }

  @Test
  func `Cancel ends the wait and closes the port`() async throws {
    let port = try freePort()
    let redirect = try #require(OAuth2Redirect("http://127.0.0.1:\(port)/callback"))
    let (opened, continuation) = AsyncStream<Void>.makeStream()
    let wait = Task {
      try await LoopbackAnswer.wait(on: redirect, page: "", accepts: { _ in true }) { continuation.yield() }
    }
    _ = await opened.first { _ in true }
    wait.cancel()
    await #expect(throws: CancellationError.self) { try await wait.value }
    await #expect(throws: (any Error).self) { try await Self.visit("http://127.0.0.1:\(port)/callback") }
  }

  @Test
  func `only a request for the redirect's page has an answer in it`() {
    #expect(LoopbackAnswer.query(of: "GET /callback?a=b HTTP/1.1\r\nHost: x\r\n\r\n", path: "/callback") == "a=b")
    #expect(LoopbackAnswer.query(of: "GET /callback HTTP/1.1\r\n\r\n", path: "/callback") == "")
    #expect(LoopbackAnswer.query(of: "GET / HTTP/1.1\r\n\r\n", path: "/") == "")
    #expect(LoopbackAnswer.query(of: "POST /callback?a=b HTTP/1.1\r\n\r\n", path: "/callback") == nil)
    #expect(LoopbackAnswer.query(of: "GET /other?a=b HTTP/1.1\r\n\r\n", path: "/callback") == nil)
    #expect(LoopbackAnswer.query(of: "", path: "/callback") == nil)
  }
}
