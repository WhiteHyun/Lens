import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct FilterSearchTests {
  private func sequences(
    _ filter: String,
    in transactions: [TransactionSnapshot],
    redaction: Bool = true,
  ) async throws -> [JSONValue?] {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(
      redaction: .init(isEnabled: redaction, extraHeaderNames: []),
      transactions: transactions,
    ))
    let result = await toolbox.call("list_transactions", arguments: ["filter": .string(filter)])
    return try result.json()["transactions"]?.arrayValue?.map { $0["seq"] } ?? []
  }

  @Test
  func `filter reads decoded bodies`() async throws {
    let transactions: [TransactionSnapshot] = try [
      .fixture(
        seq: 1,
        responseHeaders: [("Content-Type", "application/json"), ("Content-Encoding", "gzip")],
        responseBody: gzip(#"{"error_code":"E42"}"#),
      ),
      .fixture(seq: 2, requestBody: Data("amount=0&currency=KRW".utf8), responseBody: Data(#"{"ok":true}"#.utf8)),
      .fixture(seq: 3, responseHeaders: [("Content-Type", "image/png")], responseBody: Data("error_code".utf8)),
      .fixture(seq: 4, status: nil),
    ]

    #expect(try await sequences("resp-body~ERROR_CODE", in: transactions) == [1])
    #expect(try await sequences("req-body~amount=0", in: transactions) == [2])
    #expect(try await sequences("body~ok OR body~e42", in: transactions) == [2, 1])
    #expect(try await sequences("resp-body!~error_code", in: transactions) == [4, 3, 2])
    #expect(try await sequences(#"resp-body=~"\"error_code\":\\s*\"e\\d+\"""#, in: transactions) == [1])
  }

  @Test
  func `filter reads header lines`() async throws {
    let transactions: [TransactionSnapshot] = [
      .fixture(seq: 1, requestHeaders: [("X-Trace-Id", "trace-77")]),
      .fixture(seq: 2, responseHeaders: [("Content-Type", "text/html"), ("Set-Cookie", "sid=1; Path=/")]),
      .fixture(seq: 3, status: nil),
    ]

    #expect(try await sequences("req-header~trace-77", in: transactions) == [1])
    #expect(try await sequences("resp-header:set-cookie", in: transactions) == [2])
    #expect(try await sequences("header^x-trace", in: transactions) == [1])
    #expect(try await sequences("resp-header!:set-cookie", in: transactions) == [3, 1])
    #expect(try await sequences(#"url=~"/ITEMS$" resp-header=~"^content-type:\\s*text/""#, in: transactions) == [2])
  }

  @Test
  func `a hidden value cannot be found by narrowing a condition`() async throws {
    let transactions: [TransactionSnapshot] = [
      .fixture(
        seq: 1,
        url: "https://api.example.com/cb?code=letmein&page=2",
        requestHeaders: [("Authorization", "Bearer s3cr3t-value"), ("Cookie", "sid=abc123")],
        responseHeaders: [("Content-Type", "application/json"), ("Set-Cookie", "token=zzz999; Path=/")],
      )
    ]
    let guesses = [
      "url~code=l",
      "url~letmein",
      #"url=~"code=l.*""#,
      "req-header~s3cr3t",
      #"req-header=~"bearer s""#,
      "header~abc123",
      "resp-header~zzz999",
    ]
    for guess in guesses {
      #expect(try await sequences(guess, in: transactions).isEmpty, "\(guess)")
      #expect(try await sequences(guess, in: transactions, redaction: false) == [1], "\(guess)")
    }

    #expect(try await sequences("url~page=2", in: transactions) == [1])
    #expect(try await sequences(#"req-header~"authorization: bearer""#, in: transactions) == [1])
    #expect(try await sequences("req-header:cookie", in: transactions) == [1])
    #expect(try await sequences("resp-header~path=/", in: transactions) == [1])
    #expect(try await sequences("host:api.example.com path:/cb", in: transactions) == [1])
  }

  @Test
  func `a pattern that does not compile is an error`() async {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [.fixture(seq: 1)]))

    for filter in ["resp-body=~(", "url!=~[a-"] {
      let result = await toolbox.call("list_transactions", arguments: ["filter": .string(filter)])

      #expect(result.isError, "\(filter)")
      #expect(result.texts.first?.contains("regular expression") == true, "\(filter)")
    }
  }

  @Test
  func `a number comparison on a header or a body is an error`() async {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [.fixture(seq: 1)]))

    for filter in ["resp-body>5", "req-header<=3", "body=200"] {
      let result = await toolbox.call("list_transactions", arguments: ["filter": .string(filter)])

      #expect(result.isError, "\(filter)")
      #expect(result.texts.first?.contains("compared as text") == true, "\(filter)")
    }
  }

  @Test
  func `the other listing tools read the same conditions`() async throws {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [
      .fixture(seq: 1, responseBody: Data(#"{"error_code":"E42"}"#.utf8)),
      .fixture(seq: 2, responseBody: Data(#"{"ok":true}"#.utf8)),
    ]))

    let summary = try await toolbox.call("summarize_traffic", arguments: ["filter": "resp-body~error_code"]).json()

    #expect(summary["totals"]?["count"] == 1)
  }
}
