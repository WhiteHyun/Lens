import CustomDump
import Dependencies
import Foundation
import LensCoreKit
import LensFoundation
import ProxyEngine
import Testing
@testable import Lens

@MainActor
struct CurlImportTests {
  private let chromeCommand = """
    curl 'https://api.example.com/v1/items?page=2' \\
      -H 'accept: application/json' \\
      -b 'sid=1' \\
      --data-raw '{"name":"Lens"}' \\
      -L --compressed
    """

  @Test
  func `parsed curl becomes a new request named after method and path`() throws {
    let parsed = try CurlCommandParser.parse(chromeCommand)
    let request = RepeatableRequest(curl: parsed, id: UUID(0))

    #expect(request.source == .new)
    #expect(request.name == "POST /v1/items")
    #expect(request.method == "POST")
    #expect(request.urlString == "https://api.example.com/v1/items?page=2")
    expectNoDifference(request.headers, [
      OrderedRequestHeader(name: "accept", value: "application/json"),
      OrderedRequestHeader(name: "Accept-Encoding", value: "gzip, deflate, br"),
      OrderedRequestHeader(name: "Cookie", value: "sid=1"),
      OrderedRequestHeader(name: "Content-Type", value: "application/x-www-form-urlencoded"),
    ])
    #expect(request.body == Data(#"{"name":"Lens"}"#.utf8))
  }

  @Test
  func `one click senders keep applying rules`() async {
    let sender = CurlRequestSenderSpy()
    let request = RepeatableRequest(id: UUID(), source: .new, name: "", method: "GET", urlString: "https://e.com")

    _ = await (sender as any RequestSending).sendRequest(request)

    #expect(sender.appliesRules == [true])
  }
}

@MainActor
private final class CurlRequestSenderSpy: RequestSending {
  var appliesRules: [Bool] = []

  func sendRequest(_: RepeatableRequest, appliesRules: Bool, transactionID _: UUID) async -> String? {
    self.appliesRules.append(appliesRules)
    return nil
  }
}

extension UUID {
  fileprivate init(_ value: UInt8) {
    self.init(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, value))
  }
}
