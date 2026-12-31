import Foundation
import LensFoundation
import ProxyEngine
import Testing
@testable import BreakpointInterceptUI

@MainActor
struct HeldRequestEditTests {
  private let request: BreakpointInterception = .held(
    method: "POST",
    url: "/search?q=1%2B1&flag",
    headers: [
      ("Host", "api.example.com"),
      ("authorization", "Basic /w=="),
      ("X-Trace", "a"),
      ("x-trace", "b"),
      ("Content-Length", "3"),
    ],
    body: Data([0x61, 0x0D, 0x0A]),
  )

  @Test
  func `a request nobody edited goes on as it was held`() {
    let state = RequestEditState(request)

    #expect(!state.isEdited)
    expectSame(state.buildModifiedInterception(from: request), request)
  }

  @Test
  func `edits taken back are no edits`() {
    let state = RequestEditState(request)

    state.method = "PUT"
    #expect(state.isEdited)
    state.method = "POST"

    state.headers[1].isEnabled = false
    #expect(state.isEdited)
    state.headers[1].isEnabled = true

    state.auth.otherValue = "Digest"
    #expect(state.isEdited)
    state.auth.otherValue = "Basic /w=="

    state.body.text += "b"
    #expect(state.isEdited)
    state.body.text.removeLast()

    state.addHeader()

    #expect(!state.isEdited)
    expectSame(state.buildModifiedInterception(from: request), request)
  }

  @Test
  func `a header is edited without moving or rewriting the others`() {
    let state = RequestEditState(request)
    state.headers[2].value = "c"

    let sent = state.buildModifiedInterception(from: request)

    var expected = request
    expected.headers[3].1 = "c"
    expectSame(sent, expected)
  }

  @Test
  func `a body that isn't text goes on until something is typed over it`() {
    let binary = BreakpointInterception.held(url: "/", body: Data([0xFF, 0xD8, 0x00]))
    let state = RequestEditState(binary)
    #expect(state.body.text.isEmpty)
    #expect(!state.isEdited)

    state.body.text = "text"
    #expect(state.buildModifiedInterception(from: binary).body == Data("text".utf8))

    state.body.text = ""
    #expect(!state.isEdited)
    #expect(state.buildModifiedInterception(from: binary).body == binary.body)
  }

  @Test
  func `a cleared body goes on as none, a cleared method as the held one`() {
    let state = RequestEditState(request)
    state.body.text = ""
    state.method = " "

    let sent = state.buildModifiedInterception(from: request)

    #expect(sent.body == nil)
    #expect(sent.method == "POST")
  }

  @Test(arguments: [
    "Basic dXNlcjpwYXNz",
    "Basic dXNlcjpwYTpzcw==",
    "Basic dXNlcg==",
    "Basic /w==",
    "Basic",
    "Basic not base64",
    "basic dXNlcjpwYXNz",
    "Basic  dXNlcjpwYXNz",
    "Bearer token",
    "Bearer  token ",
    "Bearer ",
    "Bearer",
    "bearer token",
    "Digest realm=\"a\"",
    "",
  ])
  func `an Authorization value nobody edited goes out untouched`(_ value: String) {
    let held = BreakpointInterception.held(
      url: "/",
      headers: [("Host", "a"), ("AUTHORIZATION", value), ("Accept", "*/*")],
    )
    let state = RequestEditState(held)

    #expect(!state.isEdited)
    expectSame(state.buildModifiedInterception(from: held), held)

    state.headers[1].value = "text/html"
    #expect(state.buildModifiedInterception(from: held).headers[1] == ("AUTHORIZATION", value))
  }

  @Test
  func `a value that doesn't decode is shown as it is`() {
    let state = RequestEditState(request)
    #expect(state.auth.type == .other)
    #expect(state.auth.otherValue == "Basic /w==")
  }

  @Test
  func `an edited credential keeps the header's place and the spelling of its name`() {
    let held = BreakpointInterception.held(
      url: "/",
      headers: [("Host", "a"), ("authorization", "Basic dXNlcjpwYTpzcw=="), ("Accept", "*/*")],
    )
    let state = RequestEditState(held)
    #expect(state.auth.basicUsername == "user")
    #expect(state.auth.basicPassword == "pa:ss")

    state.auth.basicPassword = "new"

    var expected = held
    expected.headers[1].1 = "Basic \(Data("user:new".utf8).base64EncodedString())"
    expectSame(state.buildModifiedInterception(from: held), expected)

    state.auth.type = .none
    expected.headers.remove(at: 1)
    expectSame(state.buildModifiedInterception(from: held), expected)
  }

  @Test
  func `a scheme picked but not filled in sends no header`() {
    let held = BreakpointInterception.held(url: "/", headers: [("Host", "a")])
    let state = RequestEditState(held)

    for type in AuthType.allCases {
      state.auth.type = type
      #expect(!state.isEdited)
    }
  }

  @Test(arguments: [nil, "", "OK", "Fine"])
  func `a response nobody edited goes on as it was held`(_ message: String?) {
    let held = BreakpointInterception.held(
      phase: .response,
      url: "/",
      headers: [("content-type", "text/plain"), ("Set-Cookie", "a=1"), ("Set-Cookie", "b=2")],
      body: Data([0x1F, 0x8B]),
      statusCode: 299,
      statusMessage: message,
    )
    let state = ResponseEditState(held)

    #expect(!state.isEdited)
    expectSame(state.buildModifiedInterception(from: held), held)
  }

  @Test(arguments: ["", "2", "20O", "99999999999999999999999"])
  func `a status code that isn't one leaves the held one`(_ typed: String) {
    let held = BreakpointInterception.held(phase: .response, url: "/", statusCode: 200, statusMessage: "OK")
    let state = ResponseEditState(held)
    state.statusCode = typed

    #expect(!state.isEdited)
    #expect(state.buildModifiedInterception(from: held).statusCode == 200)
  }
}

@MainActor
struct BreakpointQueueEditorStoreEditTests {
  @Test
  func `only an edited request has values of its own to send`() {
    let untouched = BreakpointInterception.held(url: "/untouched?q=1%2B1")
    let opened = BreakpointInterception.held(url: "/opened?q=1%2B1")
    let edited = BreakpointInterception.held(url: "/edited?q=1%2B1")
    let store = BreakpointQueueEditorStore()

    _ = store.requestState(for: opened)
    store.requestState(for: edited).address.rows[0].value = "2"

    #expect(store.edited(untouched) == nil)
    #expect(store.edited(opened) == nil)
    #expect(store.edited(edited)?.url == "/edited?q=2")
    #expect(!store.isEdited(opened))
    #expect(store.isEdited(edited))
  }

  @Test
  func `a held response is edited apart from the request it answers`() {
    let held = BreakpointInterception.held(phase: .response, url: "/", statusCode: 200, statusMessage: "OK")
    let store = BreakpointQueueEditorStore()

    _ = store.requestState(for: held)
    #expect(store.edited(held) == nil)

    store.responseState(for: held).statusCode = "503"
    #expect(store.edited(held)?.statusCode == 503)
  }
}

extension BreakpointInterception {
  static func held(
    phase: BreakpointPhase = .request,
    method: String = "GET",
    url: String,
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
      headers: headers,
      body: body,
      statusCode: statusCode,
      statusMessage: statusMessage,
      requestHeaders: nil,
      requestBody: nil,
    )
  }
}

extension RequestEditState {
  convenience init(_ held: BreakpointInterception) {
    self.init(method: held.method, url: held.url, headers: held.headers, body: held.body)
  }
}

extension ResponseEditState {
  convenience init(_ held: BreakpointInterception) {
    self.init(
      requestMethod: held.method,
      headers: held.headers,
      body: held.body,
      statusCode: held.statusCode,
      statusMessage: held.statusMessage,
    )
  }
}

private func expectSame(
  _ sent: BreakpointInterception,
  _ expected: BreakpointInterception,
  sourceLocation: SourceLocation = #_sourceLocation,
) {
  #expect(sent.method == expected.method, sourceLocation: sourceLocation)
  #expect(Array(sent.url.utf8) == Array(expected.url.utf8), sourceLocation: sourceLocation)
  #expect(
    sent.headers.map { "\($0.0): \($0.1)" } == expected.headers.map { "\($0.0): \($0.1)" },
    sourceLocation: sourceLocation,
  )
  #expect(sent.body == expected.body, sourceLocation: sourceLocation)
  #expect(sent.statusCode == expected.statusCode, sourceLocation: sourceLocation)
  #expect(sent.statusMessage == expected.statusMessage, sourceLocation: sourceLocation)
}
