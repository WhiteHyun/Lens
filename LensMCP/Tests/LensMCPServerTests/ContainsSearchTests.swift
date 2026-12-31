import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct ContainsSearchTests {
  @Test(arguments: ["호떡", #"\ud638\ub5a1"#, "🥞", "호빵", "tail-marker"])
  func `contains and filter find the same bodies`(_ text: String) async throws {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [
      .fixture(seq: 1, responseBody: Data(#"{"name":"\ud638\ub5a1"}"#.utf8)),
      .fixture(seq: 2, responseBody: Data(#"{"name":"호떡 \ud83e\udd5e"}"#.utf8)),
      .fixture(seq: 3, requestBody: Data(#"[{"name":"\ud638\ub5a1"},{"broken":"\ud6"}]"#.utf8)),
      .fixture(seq: 4, responseBody: Data(#"{"name":"\ud638\ube75"}"#.utf8)),
      .fixture(seq: 5, responseBody: Data((#"{"pad":""# + String(repeating: "a", count: 1_200_000) + #"tail-marker"}"#).utf8)),
    ]))
    let quoted = text.replacing("\\", with: "\\\\")

    let contains = try await toolbox.call("list_transactions", arguments: ["contains": .string(text)]).json()
    let filter = try await toolbox.call("list_transactions", arguments: ["filter": .string("body~\"\(quoted)\"")]).json()
    let sequences = contains["transactions"]?.arrayValue?.map { $0["seq"] }

    #expect(sequences?.isEmpty == false)
    #expect(sequences == filter["transactions"]?.arrayValue?.map { $0["seq"] })
    if text == "호떡" {
      #expect(sequences == [3, 2, 1])
      #expect(contains["transactions"]?.arrayValue?.map { $0["match_reasons"] } == [
        ["request_body"],
        ["response_body"],
        ["response_body"],
      ])
    }
  }

  @Test
  func `an escaped body does not open a way to hidden values`() async throws {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [
      .fixture(
        seq: 1,
        url: "https://api.example.com/items?token=%ED%98%B8%EB%96%A1",
        requestHeaders: [("Authorization", #"Bearer \ud638\ub5a1"#)],
        responseBody: Data(#"{"ok":true}"#.utf8),
      )
    ]))

    for text in ["호떡", #"\ud638"#, "%ED%98%B8"] {
      let result = await toolbox.call("list_transactions", arguments: ["contains": .string(text)])
      #expect(try result.json()["transactions"]?.arrayValue?.isEmpty == true, "\(text)")
    }
  }

  @Test
  func `contains searches decoded response bodies`() async throws {
    let toolbox = try MCPToolbox(snapshots: FixedSnapshots(transactions: [
      .fixture(
        seq: 1,
        responseHeaders: [("Content-Type", "application/json"), ("Content-Encoding", "gzip")],
        responseBody: gzip(#"{"error":"ERR_4031"}"#),
      ),
      .fixture(seq: 2, responseBody: Data(#"{"ok":true}"#.utf8)),
    ]))

    let result = await toolbox.call("list_transactions", arguments: ["contains": "err_4031"])

    #expect(try result.json()["transactions"]?.arrayValue?.map { $0["seq"] } == [1])
  }

  @Test
  func `contains searches request headers and url`() async throws {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [
      .fixture(seq: 1, requestHeaders: [("X-Trace-Id", "trace-77")]),
      .fixture(seq: 2, url: "https://api.example.com/orders/trace-77"),
      .fixture(seq: 3),
    ]))

    let result = await toolbox.call("list_transactions", arguments: ["contains": "trace-77"])

    #expect(try result.json()["transactions"]?.arrayValue?.map { $0["seq"] } == [2, 1])
  }

  @Test
  func `results say which fields matched`() async throws {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [
      .fixture(
        seq: 1,
        url: "https://api.example.com/orders/trace-77",
        requestHeaders: [("X-Trace-Id", "trace-77")],
        responseBody: Data(#"{"trace":"trace-77"}"#.utf8),
      ),
      .fixture(seq: 2),
    ]))

    let searched = try await toolbox.call("list_transactions", arguments: ["contains": "TRACE-77"]).json()
    let plain = try await toolbox.call("list_transactions", arguments: [:]).json()

    #expect(searched["transactions"]?.arrayValue?.first?["match_reasons"] == [
      "url",
      "request_header:X-Trace-Id",
      "response_body",
    ])
    #expect(plain["transactions"]?.arrayValue?.first?["match_reasons"] == nil)
  }

  @Test
  func `redacted values cannot be found by search`() async throws {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [
      .fixture(
        seq: 1,
        url: "https://api.example.com/cb?code=letmein",
        requestHeaders: [("Authorization", "Bearer s3cr3t-value")],
      )
    ]))

    let headerHit = await toolbox.call("list_transactions", arguments: ["contains": "s3cr3t"])
    let queryHit = await toolbox.call("list_transactions", arguments: ["contains": "letmein"])

    #expect(try headerHit.json()["transactions"]?.arrayValue?.isEmpty == true)
    #expect(try queryHit.json()["transactions"]?.arrayValue?.isEmpty == true)
  }
}
