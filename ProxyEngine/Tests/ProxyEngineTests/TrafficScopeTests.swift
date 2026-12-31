import Foundation
import Testing
@testable import ProxyEngine

struct TrafficScopeTests {
  private func makeTransaction(
    method: String = "GET",
    path: String = "/v1/orders",
    requestHeaders: [(String, String)] = [],
    statusCode: Int? = 200,
    responseType: String? = nil,
    duration: TimeInterval? = 0.2,
  ) -> HttpTransaction {
    let transaction = HttpTransaction(
      sequenceNumber: 1,
      method: method,
      url: URL(string: "https://api.example.com" + path)!,
      host: "api.example.com",
      requestHeaders: requestHeaders,
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.statusCode = statusCode
    if statusCode != nil {
      transaction.responseHeaders = responseType.map { [("Content-Type", $0)] } ?? []
      transaction.connectionState = .completed
    }
    transaction.completionTime = duration.map { transaction.startTime.addingTimeInterval($0) }
    return transaction
  }

  private func makeTunnel() -> HttpTransaction {
    makeTransaction(method: "CONNECT", path: "", statusCode: 200, duration: 30)
  }

  @Test
  func `all keeps every row, a connection Lens did not inspect included`() {
    #expect(TrafficScope.all.matches(makeTransaction()))
    #expect(TrafficScope.all.matches(makeTunnel()))
  }

  @Test(arguments: [
    "application/json",
    "application/json; charset=utf-8",
    "application/problem+json",
    "application/xml",
    "application/soap+xml",
    "application/x-www-form-urlencoded",
    "multipart/form-data; boundary=x",
    "application/grpc+proto",
    "application/x-protobuf",
    "text/event-stream",
  ])
  func `a response that is data is an API call`(responseType: String) {
    #expect(TrafficScope.api.matches(makeTransaction(responseType: responseType)))
  }

  @Test(arguments: [
    "text/html; charset=utf-8",
    "application/xhtml+xml",
    "text/css",
    "application/javascript",
    "image/png",
    "image/svg+xml",
    "font/woff2",
    "video/mp4",
    "application/wasm",
    "application/manifest+json",
    "application/dash+xml",
  ])
  func `a page or a file it loads is not an API call`(responseType: String) {
    #expect(!TrafficScope.api.matches(makeTransaction(responseType: responseType)))
  }

  @Test
  func `what the browser was fetching for settles a response that could be either`() {
    let fetched = makeTransaction(requestHeaders: [("Sec-Fetch-Dest", "empty")], responseType: "text/html")
    #expect(TrafficScope.api.matches(fetched))

    let script = makeTransaction(requestHeaders: [("sec-fetch-dest", "script")], responseType: "text/plain")
    #expect(!TrafficScope.api.matches(script))

    let opened = makeTransaction(requestHeaders: [("Sec-Fetch-Dest", "document")], responseType: "application/json")
    #expect(TrafficScope.api.matches(opened))
  }

  @Test
  func `a call with no answer yet counts unless its path is a file`() {
    #expect(TrafficScope.api.matches(makeTransaction(statusCode: nil, duration: nil)))
    #expect(TrafficScope.api.matches(makeTransaction(statusCode: 204)))
    #expect(!TrafficScope.api.matches(makeTransaction(path: "/assets/banner@2x.PNG", statusCode: nil, duration: nil)))
    #expect(!TrafficScope.api.matches(makeTransaction(path: "/app.js", responseType: "text/plain")))
  }

  @Test
  func `an app's call answered with an error page or a redirect stays an API call`() {
    #expect(TrafficScope.api.matches(makeTransaction(statusCode: 502, responseType: "text/html")))
    #expect(TrafficScope.api.matches(makeTransaction(statusCode: 302, responseType: "text/html; charset=utf-8")))

    let page = makeTransaction(requestHeaders: [("Sec-Fetch-Dest", "document")], statusCode: 404, responseType: "text/html")
    #expect(!TrafficScope.api.matches(page))
    #expect(!TrafficScope.api.matches(makeTransaction(path: "/banner.png", statusCode: 404, responseType: "text/html")))
  }

  @Test
  func `a source map is a file, though it is served as JSON`() {
    #expect(!TrafficScope.api.matches(makeTransaction(path: "/static/app.js.map", responseType: "application/json")))
  }

  @Test
  func `a WebSocket handshake that was refused is an API call`() {
    let refused = makeTransaction(requestHeaders: [("Sec-Fetch-Dest", "websocket")], statusCode: 403, responseType: "text/html")
    #expect(TrafficScope.api.matches(refused))
  }

  @Test
  func `a WebSocket is an API call`() {
    let socket = makeTransaction(statusCode: 101)
    socket.isWebSocket = true
    #expect(TrafficScope.api.matches(socket))
  }

  @Test(arguments: [(200, false), (304, false), (399, false), (400, true), (404, true), (500, true), (599, true)])
  func `errors keeps 4xx and 5xx`(statusCode: Int, isError: Bool) {
    #expect(TrafficScope.errors.matches(makeTransaction(statusCode: statusCode)) == isError)
  }

  @Test
  func `errors keeps a request that failed without a status`() {
    let failed = makeTransaction(statusCode: nil)
    failed.connectionState = .failed
    #expect(TrafficScope.errors.matches(failed))

    #expect(!TrafficScope.errors.matches(makeTransaction(statusCode: nil, duration: nil)))
  }

  @Test(arguments: [(0.2, false), (0.999, false), (1.0, true), (12.5, true)])
  func `slow keeps a finished request of a second or longer`(duration: TimeInterval, isSlow: Bool) {
    #expect(TrafficScope.slow.matches(makeTransaction(duration: duration)) == isSlow)
  }

  @Test
  func `slow leaves out what is still running or stays open by design`() {
    #expect(!TrafficScope.slow.matches(makeTransaction(statusCode: nil, duration: nil)))

    let socket = makeTransaction(statusCode: 101, duration: 60)
    socket.isWebSocket = true
    #expect(!TrafficScope.slow.matches(socket))

    #expect(!TrafficScope.slow.matches(makeTransaction(responseType: "text/event-stream", duration: 60)))
  }

  @Test(arguments: [TrafficScope.api, .errors, .slow])
  func `only all keeps a connection Lens did not inspect`(scope: TrafficScope) {
    let tunnel = makeTunnel()
    tunnel.connectionState = .failed
    #expect(!scope.matches(tunnel))
  }

  @Test
  func `a filter applies its scope with its other conditions`() {
    let slowError = makeTransaction(path: "/v1/orders", statusCode: 500, duration: 2)
    let fastError = makeTransaction(path: "/v1/menus", statusCode: 404)

    #expect(TrafficFilter().matches(fastError))
    #expect(TrafficFilter(scope: .errors).matches(fastError))
    #expect(!TrafficFilter(scope: .slow).matches(fastError))
    #expect(TrafficFilter(searchText: "orders", scope: .slow).matches(slowError))
    #expect(!TrafficFilter(searchText: "menus", scope: .slow).matches(slowError))
  }
}
