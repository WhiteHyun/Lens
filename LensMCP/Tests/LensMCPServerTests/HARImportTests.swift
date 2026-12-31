import Foundation
import LensMCPServer
import ProxyEngine
import Testing

struct HARImportTests {
  private let start: Date = .init(timeIntervalSince1970: 1_800_000_000)

  @Test
  func `a file Lens exported reads back`() throws {
    let exported = try TransactionSnapshot(
      id: UUID(),
      sequenceNumber: 1,
      startTime: start,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/items?page=2")),
      host: "api.example.com",
      requestHeaders: [("Content-Type", "application/json")],
      requestBody: Data(#"{"name":"a"}"#.utf8),
      requestSize: 12,
      statusCode: 201,
      statusMessage: "Created",
      responseHeaders: [("Content-Type", "application/json")],
      responseBody: Data(#"{"id":7}"#.utf8),
      responseSize: 8,
      requestSentTime: start.addingTimeInterval(0.010),
      firstByteTime: start.addingTimeInterval(0.110),
      completionTime: start.addingTimeInterval(0.150),
      isHTTPS: true,
      connectionState: .completed,
    )
    let data = HARExport.encoded([exported], creatorVersion: "9.9 (1)")

    let result = try HARImport.decode(data)

    #expect(result.creator == "Lens 9.9 (1)")
    #expect(result.skippedCount == 0)
    let transaction = try #require(result.transactions.first)
    #expect(transaction.method == "POST")
    #expect(transaction.url.absoluteString == "https://api.example.com/items?page=2")
    #expect(transaction.host == "api.example.com")
    #expect(transaction.isHTTPS)
    #expect(transaction.startTime == start)
    #expect(transaction.requestBody == Data(#"{"name":"a"}"#.utf8))
    #expect(transaction.statusCode == 201)
    #expect(transaction.statusMessage == "Created")
    #expect(transaction.responseBody == Data(#"{"id":7}"#.utf8))
    #expect(transaction.contentType == .json)
    #expect(transaction.connectionState == .completed)
    #expect(try abs(#require(transaction.requestSentTime).timeIntervalSince(start) - 0.010) < 0.000_01)
    #expect(try abs(#require(transaction.firstByteTime).timeIntervalSince(start) - 0.110) < 0.000_01)
    #expect(try abs(#require(transaction.completionTime).timeIntervalSince(start) - 0.150) < 0.000_01)
  }

  @Test
  func `a Chrome file with base64 bodies, offsets and HTTP/2 pseudo headers reads`() throws {
    let har = """
      {"log": {"version": "1.2", "creator": {"name": "WebInspector", "version": "537.36"}, "entries": [
        {"startedDateTime": "2027-01-15T17:00:00.250+09:00", "time": 80,
         "request": {"method": "GET", "url": "https://cdn.example.com/logo.png",
                     "headers": [{"name": ":authority", "value": "cdn.example.com"}, {"name": "Accept", "value": "image/*"}]},
         "response": {"status": 200, "statusText": "",
                      "headers": [{"name": "content-type", "value": "image/png"}, {"name": "content-encoding", "value": "br"}],
                      "content": {"size": 4, "mimeType": "image/png", "text": "iVBORw==", "encoding": "base64"}},
         "timings": {"blocked": 2, "dns": -1, "connect": -1, "send": 0.5, "wait": 60, "receive": -1}}
      ]}}
      """

    let result = try HARImport.decode(Data(har.utf8))

    #expect(result.creator == "WebInspector 537.36")
    let transaction = try #require(result.transactions.first)
    #expect(transaction.startTime == Date(timeIntervalSince1970: 1_800_000_000.25))
    #expect(transaction.requestHeaders.map(\.0) == ["Accept"])
    #expect(transaction.responseHeaders?.map(\.0) == ["content-type"])
    #expect(transaction.responseBody == Data([0x89, 0x50, 0x4E, 0x47]))
    #expect(transaction.statusMessage == nil)
    #expect(transaction.completionTime == transaction.startTime.addingTimeInterval(0.080))
  }

  @Test
  func `a request with no response stays without one`() throws {
    let har = """
      {"log": {"entries": [
        {"startedDateTime": "2027-01-15T08:00:00Z", "time": 0,
         "request": {"method": "GET", "url": "http://example.com/"},
         "response": {"status": 0, "content": {"size": 0}}}
      ]}}
      """

    let transaction = try #require(try HARImport.decode(Data(har.utf8)).transactions.first)

    #expect(transaction.statusCode == nil)
    #expect(transaction.connectionState == .failed)
    #expect(!transaction.isHTTPS)
  }

  @Test
  func `entries Lens can't read are counted and the rest kept`() throws {
    let har = """
      {"log": {"entries": [
        {"startedDateTime": "yesterday", "request": {"method": "GET", "url": "https://a.example.com/"}},
      {"startedDateTime": "2027-01-15T08:00:00Z", "request": {"method": "GET", "url": "https://c.example.com/",
       "headers": [{"name": "Accept", "value": null}]}},
        {"startedDateTime": "2027-01-15T08:00:00Z", "request": {"method": "GET", "url": "not a url"}},
        {"startedDateTime": "2027-01-15T08:00:01Z", "request": {"method": "GET", "url": "https://b.example.com/"}}
      ]}}
      """

    let result = try HARImport.decode(Data(har.utf8))

    #expect(result.skippedCount == 3)
    #expect(result.transactions.map(\.host) == ["b.example.com"])
    #expect(result.transactions.first?.sequenceNumber == 1)
  }

  @Test
  func `entries come back in time order, with base64 request bodies and unknown sizes`() throws {
    let har = """
      {"log": {"creator": {}, "entries": [
        {"startedDateTime": "2027-01-15T08:00:02Z", "request": {"method": "GET", "url": "https://late.example.com/"},
         "response": {"status": 204, "content": {"size": -1}}},
        {"startedDateTime": "2027-01-15T08:00:01Z",
         "request": {"method": "POST", "url": "https://early.example.com/upload",
                     "postData": {"mimeType": "application/x-protobuf", "text": "CAE=", "encoding": "base64"}}}
      ]}}
      """

    let result = try HARImport.decode(Data(har.utf8))

    #expect(result.creator == nil)
    #expect(result.transactions.map(\.host) == ["early.example.com", "late.example.com"])
    #expect(result.transactions.map(\.sequenceNumber) == [1, 2])
    #expect(result.transactions[0].requestBody == Data([0x08, 0x01]))
    #expect(result.transactions[1].responseSize == 0)
  }

  @Test
  func `a file that isn't HAR or has nothing to read fails`() {
    #expect(throws: HARImport.Failure.notHAR) { try HARImport.decode(Data("<html></html>".utf8)) }
    #expect(throws: HARImport.Failure.noEntries) { try HARImport.decode(Data(#"{"log": {"entries": []}}"#.utf8)) }
  }
}
