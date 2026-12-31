import CustomDump
import Foundation
import LensFoundation
import Testing
import TransactionDetailUI
@testable import BreakpointInterceptUI
@testable import ProxyEngine

private func makeInterception(
  phase: BreakpointPhase = .request,
  method: String = "GET",
  url: String = "https://example.com/path",
  host: String? = nil,
  headers: [(String, String)] = [],
  body: Data? = nil,
  statusCode: UInt? = nil,
  statusMessage: String? = nil,
) -> BreakpointInterception {
  BreakpointInterception(
    id: UUID(),
    transactionId: UUID(),
    phase: phase,
    matchedRule: BreakpointRule(name: "test"),
    method: method,
    url: url,
    host: host,
    headers: headers,
    body: body,
    statusCode: statusCode,
    statusMessage: statusMessage,
    requestHeaders: nil,
    requestBody: nil,
  )
}

@MainActor
struct BreakpointQueueEditorStoreTests {
  @Test
  func `reconcile removes resolved editor state and preserves active edits`() {
    let resolved = makeInterception(url: "/resolved", host: "api.example.com")
    let active = makeInterception(url: "/active", host: "api.example.com")
    let store = BreakpointQueueEditorStore()
    let resolvedState = store.requestState(for: resolved)
    let activeState = store.requestState(for: active)
    activeState.body.text = "unsaved edit"

    store.reconcile(activeIds: [active.id])

    #expect(store.requestState(for: active) === activeState)
    #expect(store.requestState(for: active).body.text == "unsaved edit")
    #expect(store.requestState(for: resolved) !== resolvedState)
  }

  @Test
  func `origin form interception retains its explicit CONNECT host`() {
    let interception = makeInterception(url: "/v1/items", host: "api.example.com:8443")

    #expect(interception.url == "/v1/items")
    #expect(interception.host == "api.example.com:8443")
  }
}

@MainActor
struct InterceptTabContentTests {
  @Test
  func `a request's tabs follow its edits, and count no row that stays behind`() {
    let state = RequestEditState(
      method: "POST",
      url: "https://api.example.com/search?q=lamp&page=2",
      headers: [("Host", "api.example.com"), ("Accept", "*/*"), ("Authorization", "Bearer token")],
      body: Data("{}".utf8),
    )
    expectNoDifference(
      RequestInterceptTab.allCases.map { state.content(of: $0) },
      [.something, .items(2), .items(2), .something, .something],
    )

    state.body.text = ""
    state.headers[0].isEnabled = false
    state.address.rows[1].enabled = false
    state.auth.type = .none
    let edited: [SectionContent] = [.nothing, .items(1), .items(1), .nothing, .something]
    expectNoDifference(RequestInterceptTab.allCases.map { state.content(of: $0) }, edited)

    state.addHeader()
    state.address.appendRow()
    expectNoDifference(RequestInterceptTab.allCases.map { state.content(of: $0) }, edited)
  }

  @Test
  func `a response's body counts only where its status lets one through`() {
    let state = ResponseEditState(
      headers: [("Content-Type", "application/json"), ("Server", "lens")],
      body: Data("{}".utf8),
      statusCode: 200,
      statusMessage: "OK",
    )
    expectNoDifference(ResponseInterceptTab.allCases.map { state.content(of: $0) }, [.something, .items(2), .something])

    state.statusCode = "204"
    state.headers[0].isEnabled = false
    expectNoDifference(ResponseInterceptTab.allCases.map { state.content(of: $0) }, [.nothing, .items(1), .something])
  }

  @Test
  func `a stream that waits and a body that isn't text aren't empty`() {
    let stream = ResponseEditState(
      headers: [("Content-Type", "text/event-stream")],
      body: nil,
      statusCode: 200,
      statusMessage: "OK",
    )
    expectNoDifference(stream.content(of: .body), .something)
    #expect(!stream.hasBodyToEdit)

    let image = RequestEditState(
      method: "PUT",
      url: "/avatar",
      headers: [("Content-Type", "image/png")],
      body: Data([0x89, 0x50, 0x4E, 0x47, 0, 0xFF]),
    )
    expectNoDifference(image.content(of: .body), .something)
    #expect(!image.hasBodyToEdit)
  }

  @Test
  func `emptied, a body is still the one to edit`() {
    let state = RequestEditState(method: "POST", url: "/orders", headers: [], body: Data("{}".utf8))
    state.body.text = ""
    #expect(state.hasBodyToEdit)
  }
}

@MainActor
struct RequestEditStateTests {
  @Test
  func `init parses method and URL`() {
    let state = RequestEditState(
      method: "POST",
      url: "https://api.example.com/users",
      headers: [],
      body: nil,
    )

    #expect(state.method == "POST")
    #expect(state.address.text == "https://api.example.com/users")
  }

  @Test
  func `the address field and the query table show the same query`() {
    let state = RequestEditState(
      method: "GET",
      url: "https://api.example.com/search?q=hello&page=2",
      headers: [],
      body: nil,
    )

    #expect(state.address.text == "https://api.example.com/search?q=hello&page=2")
    #expect(state.address.rows.map(\.key) == ["q", "page"])
    #expect(state.address.rows.map(\.value) == ["hello", "2"])
    #expect(state.address.rows.map(\.enabled) == [true, true])

    state.address.text = "https://api.example.com/search?page=3"
    #expect(state.address.rows.map(\.key) == ["page"])
    #expect(state.address.rows.map(\.value) == ["3"])
  }

  @Test
  func `init parses bearer auth`() {
    let state = RequestEditState(
      method: "GET",
      url: "https://api.example.com",
      headers: [("Authorization", "Bearer abc123token")],
      body: nil,
    )

    #expect(state.auth.type == .bearer)
    #expect(state.auth.bearerToken == "abc123token")
  }

  @Test
  func `init parses basic auth`() {
    let credentials = "user:pass123"
    let encoded = Data(credentials.utf8).base64EncodedString()
    let state = RequestEditState(
      method: "GET",
      url: "https://api.example.com",
      headers: [("Authorization", "Basic \(encoded)")],
      body: nil,
    )

    #expect(state.auth.type == .basic)
    #expect(state.auth.basicUsername == "user")
    #expect(state.auth.basicPassword == "pass123")
  }

  @Test
  func `init parses other auth`() {
    let state = RequestEditState(
      method: "GET",
      url: "https://api.example.com",
      headers: [("Authorization", "Digest realm=\"test\"")],
      body: nil,
    )

    #expect(state.auth.type == .other)
    #expect(state.auth.otherValue == "Digest realm=\"test\"")
  }

  @Test
  func `init no auth`() {
    let state = RequestEditState(
      method: "GET",
      url: "https://api.example.com",
      headers: [("Content-Type", "application/json")],
      body: nil,
    )

    #expect(state.auth.type == .none)
    #expect(state.auth.bearerToken.isEmpty)
    #expect(state.auth.basicUsername.isEmpty)
    #expect(state.auth.basicPassword.isEmpty)
    #expect(state.auth.otherValue.isEmpty)
  }

  @Test
  func `init auth header removed from headers`() {
    let state = RequestEditState(
      method: "GET",
      url: "https://api.example.com",
      headers: [
        ("Content-Type", "application/json"),
        ("Authorization", "Bearer token123"),
        ("Accept", "text/html"),
      ],
      body: nil,
    )

    #expect(state.headers.count == 2)
    #expect(state.headers[0].name == "Content-Type")
    #expect(state.headers[1].name == "Accept")
    #expect(state.auth.type == .bearer)
  }

  @Test
  func `init parses body`() {
    let bodyData = Data("Hello, World!".utf8)
    let state = RequestEditState(
      method: "POST",
      url: "https://api.example.com",
      headers: [],
      body: bodyData,
    )

    #expect(state.body.text == "Hello, World!")
  }

  @Test
  func `init nil body`() {
    let state = RequestEditState(
      method: "GET",
      url: "https://api.example.com",
      headers: [],
      body: nil,
    )

    #expect(state.body.text.isEmpty)
  }

  @Test
  func `reconstruct URL with query params`() {
    let state = RequestEditState(
      method: "GET",
      url: "https://api.example.com/search?q=hello&page=2",
      headers: [],
      body: nil,
    )

    let url = state.reconstructURL()
    #expect(url.contains("q=hello"))
    #expect(url.contains("page=2"))
    #expect(url.hasPrefix("https://api.example.com/search"))
  }

  @Test
  func `reconstruct URL disabled params excluded`() {
    let state = RequestEditState(
      method: "GET",
      url: "https://api.example.com/search?q=hello&page=2",
      headers: [],
      body: nil,
    )

    state.address.rows[1].enabled = false

    let url = state.reconstructURL()
    #expect(url.contains("q=hello"))
    #expect(!url.contains("page=2"))
  }

  @Test
  func `reconstruct headers with bearer auth`() {
    let state = RequestEditState(
      method: "GET",
      url: "https://api.example.com",
      headers: [("Accept", "application/json")],
      body: nil,
    )
    state.auth.type = .bearer
    state.auth.bearerToken = "mytoken"

    let headers = state.reconstructHeaders()
    #expect(headers.count == 2)
    #expect(headers[0] == ("Accept", "application/json"))
    #expect(headers[1] == ("Authorization", "Bearer mytoken"))
  }

  @Test
  func `reconstruct headers with basic auth`() {
    let state = RequestEditState(
      method: "GET",
      url: "https://api.example.com",
      headers: [],
      body: nil,
    )
    state.auth.type = .basic
    state.auth.basicUsername = "admin"
    state.auth.basicPassword = "secret"

    let headers = state.reconstructHeaders()
    #expect(headers.count == 1)

    let expectedEncoded = Data("admin:secret".utf8).base64EncodedString()
    #expect(headers[0] == ("Authorization", "Basic \(expectedEncoded)"))
  }

  @Test
  func `reconstruct headers disabled excluded`() {
    let state = RequestEditState(
      method: "GET",
      url: "https://api.example.com",
      headers: [
        ("Content-Type", "application/json"),
        ("Accept", "text/html"),
      ],
      body: nil,
    )

    state.headers[0].isEnabled = false

    let headers = state.reconstructHeaders()
    #expect(headers.count == 1)
    #expect(headers[0] == ("Accept", "text/html"))
  }

  @Test
  func `build modified interception request`() {
    let original = makeInterception(
      phase: .request,
      method: "GET",
      url: "https://api.example.com/data?key=value",
      headers: [("Accept", "text/html")],
      body: nil,
    )

    let state = RequestEditState(
      method: original.method,
      url: original.url,
      headers: original.headers,
      body: original.body,
    )

    state.method = "POST"
    state.body.text = "{\"name\":\"test\"}"

    let modified = state.buildModifiedInterception(from: original)

    #expect(modified.method == "POST")
    #expect(modified.url.contains("key=value"))
    #expect(modified.headers.contains { $0.0 == "Accept" && $0.1 == "text/html" })
    #expect(modified.body == Data("{\"name\":\"test\"}".utf8))
    #expect(modified.id == original.id)
    #expect(modified.transactionId == original.transactionId)
    #expect(modified.phase == .request)
  }

  @Test
  func `build modified interception preserves unedited binary request body`() {
    let binaryBody = Data([0xFF, 0xD8, 0xFF, 0x00])
    let original = makeInterception(phase: .request, body: binaryBody)
    let state = RequestEditState(
      method: original.method,
      url: original.url,
      headers: original.headers,
      body: original.body,
    )

    let modified = state.buildModifiedInterception(from: original)

    #expect(state.body.text.isEmpty)
    #expect(modified.body == binaryBody)
  }
}

@MainActor
struct ResponseEditStateTests {
  @Test
  func `init parses status and headers`() {
    let state = ResponseEditState(
      headers: [("Content-Type", "application/json"), ("X-Custom", "value")],
      body: nil,
      statusCode: 200,
      statusMessage: "OK",
    )

    #expect(state.statusCode == "200")
    #expect(state.statusMessage == "OK")
    #expect(state.headers.count == 2)
    #expect(state.headers[0].name == "Content-Type")
    #expect(state.headers[0].value == "application/json")
    #expect(state.headers[1].name == "X-Custom")
  }

  @Test
  func initParsesBody() {
    let bodyData = Data("{\"key\":\"value\"}".utf8)
    let state = ResponseEditState(
      headers: [],
      body: bodyData,
      statusCode: 200,
      statusMessage: "OK",
    )

    #expect(state.body.text == "{\"key\":\"value\"}")
  }

  @Test
  func `init nil status code`() {
    let state = ResponseEditState(
      headers: [],
      body: nil,
      statusCode: nil,
      statusMessage: nil,
    )

    #expect(state.statusCode.isEmpty)
    #expect(state.statusMessage.isEmpty)
  }

  @Test
  func `build modified interception response`() {
    let original = makeInterception(
      phase: .response,
      method: "GET",
      url: "https://api.example.com/data",
      headers: [("Content-Type", "text/plain")],
      body: Data("original".utf8),
      statusCode: 200,
      statusMessage: "OK",
    )

    let state = ResponseEditState(
      headers: original.headers,
      body: original.body,
      statusCode: original.statusCode,
      statusMessage: original.statusMessage,
    )

    state.body.text = "modified body"

    let modified = state.buildModifiedInterception(from: original)

    #expect(modified.body == Data("modified body".utf8))
    #expect(modified.statusCode == 200)
    #expect(modified.id == original.id)
    #expect(modified.phase == .response)
  }

  @Test
  func `build modified interception preserves unedited binary response body`() {
    let binaryBody = Data([0x1F, 0x8B, 0x08, 0x00])
    let original = makeInterception(
      phase: .response,
      body: binaryBody,
      statusCode: 200,
      statusMessage: "OK",
    )
    let state = ResponseEditState(
      headers: original.headers,
      body: original.body,
      statusCode: original.statusCode,
      statusMessage: original.statusMessage,
    )

    let modified = state.buildModifiedInterception(from: original)

    #expect(state.body.text.isEmpty)
    #expect(modified.body == binaryBody)
  }

  @Test
  func `build modified interception changed status code`() {
    let original = makeInterception(
      phase: .response,
      statusCode: 200,
      statusMessage: "OK",
    )

    let state = ResponseEditState(
      headers: original.headers,
      body: original.body,
      statusCode: original.statusCode,
      statusMessage: original.statusMessage,
    )

    state.statusCode = "404"
    state.statusMessage = "Not Found"

    let modified = state.buildModifiedInterception(from: original)

    #expect(modified.statusCode == 404)
    #expect(modified.statusMessage == "Not Found")
  }

  @Test
  func `build modified interception message only change`() {
    let original = makeInterception(
      phase: .response,
      statusCode: 200,
      statusMessage: "OK",
    )

    let state = ResponseEditState(
      headers: original.headers,
      body: original.body,
      statusCode: original.statusCode,
      statusMessage: original.statusMessage,
    )

    state.statusMessage = "Custom OK"

    let modified = state.buildModifiedInterception(from: original)

    #expect(modified.statusCode == 200)
    #expect(modified.statusMessage == "Custom OK")
  }

  @Test
  func `build raw text format`() {
    let state = ResponseEditState(
      headers: [("Content-Type", "text/html")],
      body: Data("<h1>Hello</h1>".utf8),
      statusCode: 200,
      statusMessage: "OK",
    )

    let raw = state.buildRawText()

    #expect(raw.hasPrefix("HTTP/1.1 200 OK\r\n"))
    #expect(raw.contains("Content-Type: text/html\r\n"))
    #expect(raw.contains("\r\n\r\n"))
    #expect(raw.hasSuffix("<h1>Hello</h1>"))
  }
}
