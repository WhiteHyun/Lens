import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import TabStripUI
import Testing
@testable import RequestWindowFeature

struct RequestEditorTabTests {
  @Test
  func `a request opens on Body when it has one, else on Headers`() {
    #expect(state(request()).openingTab == .headers)
    #expect(state(request(headers: [.init(name: "Accept", value: "*/*")])).openingTab == .headers)
    #expect(state(request(body: Data(#"{"id":7}"#.utf8))).openingTab == .body)
    #expect(state(request(body: Data([0xFF, 0xFE]))).openingTab == .body)
  }

  @Test
  func `an empty request's tabs show nothing beside their names`() {
    let state = state(request())
    for tab in RequestEditorTab.allCases {
      #expect(state.badge(of: tab) == nil)
    }
  }

  @Test
  func `Headers and Save from Response show how many, Body a dot`() {
    let state = state(request(
      headers: [.init(name: "Accept", value: "*/*"), .init(name: "X-Trace", value: "1")],
      body: Data("a=1".utf8),
      captures: [VariableCapture(id: UUID(1), variable: "token", expression: "$.token")],
    ))
    #expect(state.badge(of: .headers) == .count(2))
    #expect(state.badge(of: .body) == .dot)
    #expect(state.badge(of: .captures) == .count(1))
    #expect(state.badge(of: .auth) == nil)
  }

  @Test
  func `Headers counts what goes out: an inherited row the request replaces isn't counted`() {
    var state = state(request(headers: [.init(name: "x-tenant", value: "mine")]))
    state.inheritedHeaders = [
      .init(header: InheritedHeader(name: "X-Tenant", value: "acme", collectionID: UUID(700)), collectionName: "Backoffice"),
      .init(header: InheritedHeader(name: "X-Client", value: "lens", collectionID: UUID(700)), collectionName: "Backoffice"),
    ]
    #expect(state.badge(of: .headers) == .count(2))
  }

  @Test
  func `Auth shows a dot when a setting adds something, the request's own or a collection's`() {
    var inherits = state(request())
    inherits.inheritedAuth = .init(
      auth: InheritedAuth(auth: .bearer(token: "{{token}}"), collectionID: UUID(700)),
      collectionName: "Backoffice",
    )
    #expect(inherits.badge(of: .auth) == .dot)
    #expect(inherits.badge(of: .headers) == .count(1))

    var own = state(request())
    own.auth = .basic(username: "{{user}}", password: "{{password}}")
    #expect(own.badge(of: .auth) == .dot)
  }

  @Test
  func `Auth shows nothing for No Auth and for a setting not filled in yet`() {
    var turnedOff = state(request())
    turnedOff.inheritedAuth = .init(
      auth: InheritedAuth(auth: .bearer(token: "{{token}}"), collectionID: UUID(700)),
      collectionName: "Backoffice",
    )
    turnedOff.auth = RequestAuth.none
    #expect(turnedOff.badge(of: .auth) == nil)
    #expect(turnedOff.badge(of: .headers) == nil)

    var halfWritten = state(request())
    halfWritten.authDraft.kind = .bearer
    #expect(halfWritten.badge(of: .auth) == nil)
  }

  @Test
  func `query round trip`() {
    let url = "{{base}}/users?a=x%2fy&flag&a={{v}}&empty=&x=a+b#page"
    var editor = state(request())
    editor.urlString = url
    #expect(editor.openingTab == .params)
    #expect(editor.badge(of: .params) == .count(5))
    editor.query.rows[1].enabled = false
    #expect(editor.request.urlString == "{{base}}/users?a=x%2fy&a={{v}}&empty=&x=a+b#page")
    editor.urlString = editor.urlString.replacingOccurrences(of: "users", with: "other")
    editor.query.rows[1].enabled = true
    editor.query.rows[2].value = "a +&=#"
    #expect(editor.urlString == "{{base}}/other?a=x%2fy&flag&a=a%20%2B%26%3D%23&empty=&x=a+b#page")
    editor.query.append()
    editor.query.rows[5].key = "token"
    editor.query.rows[5].value = "{{token}}"
    #expect(editor.urlString.hasSuffix("&token={{token}}#page"))
  }

  @Test
  func `editing A query preserves spaced variable tokens`() {
    var editor = state(request())
    editor.urlString = "https://qa.lens.test?q=old&flag#page"
    editor.query.rows[0].value = "tag: {{ search }} + 20%"
    #expect(editor.urlString == "https://qa.lens.test?q=tag%3A%20{{ search }}%20%2B%2020%25&flag#page")
    let sent = editor.request.resolvingVariables(["search": "A&B"])
    #expect(sent.urlString == "https://qa.lens.test?q=tag%3A%20A%26B%20%2B%2020%25&flag#page")
  }

  private func state(_ request: RepeatableRequest) -> RequestEditor.State {
    withDependencies {
      $0.uuid = .incrementing
    } operation: {
      RequestEditor.State(request: request)
    }
  }

  private func request(
    headers: [OrderedRequestHeader] = [],
    body: Data? = nil,
    captures: [VariableCapture] = [],
  ) -> RepeatableRequest {
    RepeatableRequest(
      id: UUID(99),
      source: .new,
      name: "",
      method: "POST",
      urlString: "https://example.com/users",
      headers: headers,
      body: body,
      captures: captures,
    )
  }
}
