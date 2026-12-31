import CustomDump
import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import ProxyEngine
@testable import TransactionDetailUI

struct DetailSectionsTests {
  private let first: UUID = .init(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
  private let second: UUID = .init(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2))

  @Test(arguments: [RequestSegment.body, .query, .headers])
  func `until one is chosen, a request opens where it has something`(opening: RequestSegment) {
    let sections = DetailSections()
    expectNoDifference(sections[requestOpeningOn: opening], opening)
    expectNoDifference(sections[responseOf: first], .body)
  }

  @Test(arguments: RequestSegment.allCases)
  func `a chosen request section stays, whatever the next request opens on`(segment: RequestSegment) {
    var sections = DetailSections()
    sections[requestOpeningOn: .body] = segment
    expectNoDifference(sections[requestOpeningOn: .body], segment)
    sections.update(for: second)
    expectNoDifference(sections[requestOpeningOn: .query], segment)
    expectNoDifference(sections[requestOpeningOn: .headers], segment)
  }

  @Test
  func `Raw is back on Body with another row, and stays there`() {
    var sections = DetailSections()
    sections[responseOf: first] = .raw
    sections.update(for: first)
    expectNoDifference(sections[responseOf: first], .raw)
    expectNoDifference(sections[responseOf: second], .body)
    sections.update(for: second)
    expectNoDifference(sections[responseOf: first], .body)
  }

  @Test
  func `another row changes nothing in a choice that isn't Raw`() {
    var sections = DetailSections()
    sections[responseOf: first] = .headers
    let chosen = sections
    sections.update(for: second)
    expectNoDifference(sections, chosen)
  }

  @Test
  func `a changed response is shown as the client got it until the original is chosen, which stays`() {
    var sections = DetailSections()
    expectNoDifference(sections.version, .modified)
    sections[responseOf: first] = .raw
    sections.version = .original
    expectNoDifference(sections[responseOf: first], .raw)
    sections.update(for: second)
    expectNoDifference(sections.version, .original)
  }
}

struct ResponseVersionTests {
  @Test
  func `the line says which version the sections show`() {
    let changed = ModifiedResponse(statusCode: 200, statusMessage: "OK", headers: [], body: nil)
    expectNoDifference(
      ResponseVersion.caption(showing: changed, originalStatus: 200).key,
      "Modified · Sent to client",
    )
    expectNoDifference(
      ResponseVersion.caption(showing: nil, originalStatus: 200).key,
      "Original · Before rule edits",
    )
  }

  @Test(arguments: [200, nil])
  func `the line has the client's status where it isn't the server's`(originalStatus: Int?) {
    let changed = ModifiedResponse(statusCode: 500, statusMessage: nil, headers: [], body: nil)
    let caption = ResponseVersion.caption(showing: changed, originalStatus: originalStatus)
    expectNoDifference(caption.key, "Modified · Sent to client · %@")
    expectNoDifference(
      ResponseVersion.caption(showing: nil, originalStatus: originalStatus).key,
      "Original · Before rule edits",
    )
  }
}

@MainActor
struct SectionContentTests {
  @Test
  func `a request's sections are counted from its head`() {
    let request = row(
      url: "https://api.example.test/users?page=2&sort=name&page=3",
      requestHeaders: (1 ... 13).map { ("X-Header-\($0)", "\($0)") } + [("Cookie", "session=1; theme=dark")],
      requestBody: Data("{}".utf8),
    )
    expectNoDifference(contents(of: request), [
      .body: .something,
      .headers: .items(14),
      .query: .items(3),
      .cookies: .items(2),
      .general: .something,
    ])
  }

  @Test
  func `what a request doesn't have is known to be empty`() {
    expectNoDifference(contents(of: row(url: "https://api.example.test/users")), [
      .body: .nothing,
      .headers: .items(0),
      .query: .items(0),
      .cookies: .items(0),
      .general: .something,
    ])
  }

  @Test
  func `a request opens on its body, else on its parameters, else on its headers`() {
    let query = "https://api.example.test/users?page=2"
    let plain = "https://api.example.test/users"
    let body = Data("{}".utf8)
    expectNoDifference(RequestContents(row(url: query, requestBody: body)).opening, .body)
    expectNoDifference(RequestContents(row(url: plain, requestBody: body)).opening, .body)
    expectNoDifference(RequestContents(row(url: query)).opening, .query)
    expectNoDifference(RequestContents(row(url: plain)).opening, .headers)
  }

  @Test
  func `a request opens on a body that wasn't fetched yet`() {
    let request = row(url: "https://api.example.test/users?page=2")
    request.hasRequestBody = true
    request.bodiesLoaded = false
    expectNoDifference(RequestContents(request).opening, .body)
  }

  @Test
  func `General has the parts of the address and who sent it, each once`() {
    let request = row(url: "https://api.example.test/users?page=2")
    request.clientAddress = "192.168.0.12"
    let rows = RequestPane.generalRows(of: request)
    expectNoDifference(rows.map(\.key), ["Method", "URL", "Scheme", "Host", "Path", "Client"])
    expectNoDifference(rows.first { $0.key == "Scheme" }?.value, "https")
    expectNoDifference(rows.first { $0.key == "Client" }?.value, "192.168.0.12")
  }

  @Test
  func `a response's sections are counted from its head`() {
    let exchange = row(state: .completed)
    exchange.statusCode = 200
    exchange.responseHeaders = [("Content-Type", "application/json"), ("Set-Cookie", "a=1"), ("set-cookie", "b=2")]
    exchange.hasResponseBody = true
    expectNoDifference(contents(ofResponseTo: exchange), [
      .body: .something,
      .headers: .items(3),
      .cookies: .items(2),
      .raw: .something,
    ])
    expectNoDifference(ResponseContents(exchange).hint("No cookies").key, "No cookies")
  }

  @Test(arguments: [ConnectionState.connecting, .requestSent, .breakpointed])
  func `a response on its way isn't an empty one`(state: ConnectionState) {
    let exchange = row(state: state)
    expectNoDifference(contents(ofResponseTo: exchange), [
      .body: .something,
      .headers: .something,
      .cookies: .something,
      .raw: .something,
    ])
    expectNoDifference(ResponseContents(exchange).hint("No headers").key, "Waiting for the response…")
  }

  @Test
  func `once its head is here, only the body can still come`() {
    let exchange = row(state: .responseHeaderReceived)
    exchange.statusCode = 200
    exchange.responseHeaders = [("Content-Type", "application/json")]
    expectNoDifference(contents(ofResponseTo: exchange), [
      .body: .something,
      .headers: .items(1),
      .cookies: .items(0),
      .raw: .something,
    ])
    expectNoDifference(ResponseContents(exchange).hint("No cookies").key, "No cookies")
  }

  @Test
  func `the parts of a response that is still arriving don't have the tabs counted again`() {
    let exchange = row(state: .responseHeaderReceived)
    exchange.statusCode = 200
    exchange.responseHeaders = [("Content-Type", "application/json")]
    let countsAgain = Mutex(false)
    withObservationTracking {
      _ = contents(ofResponseTo: exchange)
    } onChange: {
      countsAgain.withLock { $0 = true }
    }

    exchange.responseSize = 1024
    let afterPart = countsAgain.withLock { $0 }
    #expect(!afterPart)

    exchange.responseHeaders = [("Content-Type", "application/json"), ("Set-Cookie", "a=1")]
    let afterHeaders = countsAgain.withLock { $0 }
    #expect(afterHeaders)
  }

  @Test
  func `a request that failed before its answer had no response, which isn't one without headers`() {
    let exchange = row(state: .failed)
    expectNoDifference(contents(ofResponseTo: exchange), [
      .body: .nothing,
      .headers: .items(0),
      .cookies: .items(0),
      .raw: .nothing,
    ])
    expectNoDifference(ResponseContents(exchange).hint("No headers").key, "No response")
  }

  @Test
  func `a WebSocket has a head and no body`() {
    let socket = row(state: .webSocket)
    socket.isWebSocket = true
    socket.statusCode = 101
    socket.responseHeaders = [("Upgrade", "websocket")]
    expectNoDifference(contents(ofResponseTo: socket), [
      .body: .nothing,
      .headers: .items(1),
      .cookies: .items(0),
      .raw: .something,
    ])
  }

  @Test
  func `the sections of a changed response are those of the version on show`() {
    let exchange = row(state: .completed)
    exchange.statusCode = 200
    exchange.responseHeaders = [("Content-Type", "application/json"), ("Set-Cookie", "a=1"), ("Set-Cookie", "b=2")]
    exchange.hasResponseBody = true
    let changed = ModifiedResponse(statusCode: 500, statusMessage: nil, headers: [("Set-Cookie", "a=9")], body: Data())
    exchange.modifiedResponse = changed
    expectNoDifference(contents(ofResponseTo: exchange, modified: changed), [
      .body: .nothing,
      .headers: .items(1),
      .cookies: .items(1),
      .raw: .something,
    ])
    expectNoDifference(contents(ofResponseTo: exchange), [
      .body: .something,
      .headers: .items(3),
      .cookies: .items(2),
      .raw: .something,
    ])
  }

  @Test
  func `an event stream whose head was edited has the server's body`() {
    let exchange = row(state: .responseHeaderReceived)
    exchange.statusCode = 200
    exchange.responseHeaders = [("Content-Type", "text/event-stream; charset=utf-8")]
    exchange.appliedRules = [AppliedRule(ruleID: UUID(), ruleName: "Pause", kind: .breakpoint, phase: .response)]
    func body(under statusCode: Int) -> SectionContent? {
      let changed = ModifiedResponse(statusCode: statusCode, statusMessage: nil, headers: [("X-A", "1")], body: nil)
      exchange.modifiedResponse = changed
      return contents(ofResponseTo: exchange, modified: changed)[.body]
    }
    expectNoDifference(body(under: 201), .something)
    exchange.bodiesLoaded = true
    expectNoDifference(body(under: 204), .nothing)
    expectNoDifference(body(under: 304), .nothing)

    exchange.responseHeaders = [("Content-Type", "application/json")]
    expectNoDifference(body(under: 201), .nothing)
  }

  private func contents(of transaction: HttpTransaction) -> [RequestSegment: SectionContent] {
    let contents = RequestContents(transaction)
    return Dictionary(uniqueKeysWithValues: RequestSegment.allCases.map { ($0, contents[$0]) })
  }

  private func contents(
    ofResponseTo transaction: HttpTransaction,
    modified: ModifiedResponse? = nil,
  ) -> [ResponseSegment: SectionContent] {
    let contents = ResponseContents(transaction, modified: modified)
    return Dictionary(uniqueKeysWithValues: ResponseSegment.allCases.map { ($0, contents[$0]) })
  }

  private func row(
    url: String = "https://api.example.test/users",
    requestHeaders: [(String, String)] = [],
    requestBody: Data? = nil,
    state: ConnectionState = .completed,
  ) -> HttpTransaction {
    HttpTransaction(
      sequenceNumber: 1,
      method: requestBody == nil ? "GET" : "POST",
      url: URL(string: url)!,
      host: "api.example.test",
      requestHeaders: requestHeaders,
      requestBody: requestBody,
      requestSize: 0,
      isHTTPS: true,
      connectionState: state,
    )
  }
}
