import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct HARExportTests {
  private let start: Date = .init(timeIntervalSince1970: 1_800_000_000)

  private func transaction(
    method: String = "GET",
    url: String = "https://api.example.com/items?page=2&token=abc",
    requestHeaders: [(String, String)] = [("Accept", "application/json"), ("Authorization", "Bearer secret")],
    requestBody: Data? = nil,
    status: Int? = 200,
    responseHeaders: [(String, String)]? = [("Content-Type", "application/json")],
    responseBody: Data? = Data(#"{"ok":true}"#.utf8),
    modified: ModifiedResponse? = nil,
  ) -> TransactionSnapshot {
    TransactionSnapshot(
      id: UUID(),
      sequenceNumber: 1,
      startTime: start,
      method: method,
      url: URL(string: url)!,
      host: "api.example.com",
      requestHeaders: requestHeaders,
      requestBody: requestBody,
      requestSize: requestBody?.count ?? 0,
      statusCode: status,
      statusMessage: status == nil ? nil : "OK",
      responseHeaders: status == nil ? nil : responseHeaders,
      responseBody: status == nil ? nil : responseBody,
      responseSize: responseBody?.count,
      requestSentTime: start.addingTimeInterval(0.010),
      firstByteTime: status == nil ? nil : start.addingTimeInterval(0.110),
      completionTime: status == nil ? nil : start.addingTimeInterval(0.150),
      isHTTPS: true,
      connectionState: status == nil ? .requestSent : .completed,
      modifiedResponse: modified,
    )
  }

  private func entries(
    _ transactions: [TransactionSnapshot],
    bodyLimit: Int? = nil,
    redaction: RedactionPolicy = .init(isEnabled: false, extraHeaderNames: []),
  ) throws -> [JSONValue] {
    let data = HARExport.encoded(transactions, creatorVersion: "9.9 (1)", bodyLimit: bodyLimit, redaction: redaction)
    let har = try JSONValue.decode(data)
    #expect(har["log"]?["version"] == "1.2")
    #expect(har["log"]?["creator"]?["name"] == "Lens")
    return try #require(har["log"]?["entries"]?.arrayValue)
  }

  @Test
  func `a request and its response become one entry`() throws {
    let entry = try #require(try entries([transaction()]).first)

    #expect(entry["startedDateTime"] == "2027-01-15T08:00:00.000Z")
    #expect(entry["time"]?.intValue == 150)
    #expect(entry["timings"]?["wait"]?.intValue == 100)
    #expect(entry["timings"]?["receive"]?.intValue == 40)
    let request = try #require(entry["request"])
    #expect(request["method"] == "GET")
    #expect(request["url"] == "https://api.example.com/items?page=2&token=abc")
    #expect(request["queryString"] == [["name": "page", "value": "2"], ["name": "token", "value": "abc"]])
    #expect(request["headers"]?[0] == ["name": "Accept", "value": "application/json"])
    let response = try #require(entry["response"])
    #expect(response["status"] == 200)
    #expect(response["content"]?["mimeType"] == "application/json")
    #expect(response["content"]?["text"] == #"{"ok":true}"#)
    #expect(response["content"]?["size"] == 11)
  }

  @Test
  func `a request body becomes postData`() throws {
    let entry = try #require(try entries([transaction(
      method: "POST",
      requestHeaders: [("Content-Type", "application/json")],
      requestBody: Data(#"{"q":1}"#.utf8),
    )]).first)

    #expect(entry["request"]?["postData"] == ["mimeType": "application/json", "text": #"{"q":1}"#])
    #expect(entry["request"]?["bodySize"] == 7)
  }

  @Test
  func `a binary response is base64 encoded`() throws {
    let png = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0xFF])
    let entry = try #require(try entries([transaction(
      responseHeaders: [("Content-Type", "image/png")],
      responseBody: png,
    )]).first)

    #expect(entry["response"]?["content"]?["encoding"] == "base64")
    #expect(entry["response"]?["content"]?["text"] == .string(png.base64EncodedString()))
  }

  @Test
  func `a body limit cuts text and says so, and leaves out larger binary bodies`() throws {
    let text = try #require(try entries(
      [transaction(responseBody: Data(String(repeating: "a", count: 100).utf8))],
      bodyLimit: 10,
    ).first)
    let binary = try #require(try entries([transaction(
      responseHeaders: [("Content-Type", "image/png")],
      responseBody: Data(repeating: 0xFF, count: 100),
    )], bodyLimit: 10).first)

    #expect(text["response"]?["content"]?["text"] == "aaaaaaaaaa")
    #expect(text["response"]?["content"]?["size"] == 100)
    #expect(text["response"]?["content"]?["comment"]?.stringValue?.contains("10 of 100 bytes") == true)
    #expect(binary["response"]?["content"]?["text"] == nil)
    #expect(binary["response"]?["content"]?["comment"] != nil)
  }

  @Test
  func `a rule's response is what the client received`() throws {
    let modified = ModifiedResponse(
      statusCode: 500,
      statusMessage: "Mocked",
      headers: [("Content-Type", "text/plain")],
      body: Data("boom".utf8),
    )
    let entry = try #require(try entries([transaction(modified: modified)]).first)

    #expect(entry["response"]?["status"] == 500)
    #expect(entry["response"]?["content"]?["text"] == "boom")
    #expect(entry["response"]?["comment"]?.stringValue?.contains("Lens rule") == true)
  }

  @Test
  func `redaction masks secrets in the URL and headers`() throws {
    let entry = try #require(try entries([transaction()], redaction: .init(isEnabled: true, extraHeaderNames: [])).first)

    #expect(entry["request"]?["url"]?.stringValue?.contains("abc") == false)
    #expect(entry["request"]?["queryString"]?[1]?["value"] != "abc")
    #expect(entry["request"]?["headers"]?[1]?["value"]?.stringValue?.contains("secret") == false)
  }

  @Test
  func `a request without a response still exports`() throws {
    let entry = try #require(try entries([transaction(status: nil)]).first)

    #expect(entry["response"]?["status"] == 0)
    #expect(entry["response"]?["content"]?["size"] == 0)
    #expect(entry["time"]?.intValue == 0)
  }
}
