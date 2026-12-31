import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct ListTransactionsTests {
  @Test
  func `lists summaries newest first`() async throws {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [
      .fixture(seq: 1, method: "GET", url: "https://api.example.com/a", status: 200),
      .fixture(seq: 2, method: "POST", url: "https://api.example.com/b", status: 500, start: 1),
    ]))

    let result = await toolbox.call("list_transactions", arguments: [:])

    #expect(!result.isError)
    let rows = try #require(result.json()["transactions"]?.arrayValue)
    #expect(rows.map { $0["seq"] } == [2, 1])
    #expect(rows[0]["method"] == "POST")
    #expect(rows[0]["url"] == "https://api.example.com/b")
    #expect(rows[0]["status"] == 500)
    #expect(rows[0]["duration_ms"] == 120)
  }

  @Test
  func `filter uses the command bar query language`() async throws {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [
      .fixture(seq: 1, method: "GET", status: 200),
      .fixture(seq: 2, method: "POST", status: 503),
      .fixture(seq: 3, method: "GET", status: 404),
    ]))

    let result = await toolbox.call("list_transactions", arguments: ["filter": "status>=400 method:GET"])

    let rows = try #require(result.json()["transactions"]?.arrayValue)
    #expect(rows.map { $0["seq"] } == [3])
  }

  @Test
  func `unreadable filter is an error naming the tokens`() async {
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [.fixture(seq: 1)]))

    let result = await toolbox.call("list_transactions", arguments: ["filter": "stauts>=400 method:GET"])

    #expect(result.isError)
    #expect(result.texts[0].contains("stauts>=400"))
    #expect(!result.texts[0].contains("method:GET"))
  }

  @Test
  func `each row names the device that sent it`() async throws {
    var phone = TransactionSnapshot.fixture(seq: 1)
    phone.clientAddress = "192.168.0.12"
    var mac = TransactionSnapshot.fixture(seq: 2)
    mac.clientAddress = "127.0.0.1"
    var lens = TransactionSnapshot.fixture(seq: 3)
    lens.clientAddress = "127.0.0.1"
    lens.isSentByLens = true
    var tunnel = TransactionSnapshot.fixture(seq: 4)
    tunnel.clientAddress = nil
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [phone, mac, lens, tunnel]))

    let rows = try #require(await toolbox.call("list_transactions", arguments: [:]).json()["transactions"]?.arrayValue)

    #expect(rows.map { $0["device"] } == ["unknown", "lens", "this-mac", "192.168.0.12"])
  }

  @Test
  func `a row from this Mac names the app that sent it`() async throws {
    var unnamed = TransactionSnapshot.fixture(seq: 1)
    unnamed.clientAddress = "127.0.0.1"
    var figma = TransactionSnapshot.fixture(seq: 2)
    figma.clientAddress = "127.0.0.1"
    figma.clientApp = TrafficClientApp(name: "Figma", bundleIdentifier: "com.figma.Desktop", path: "/Applications/Figma.app")
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [unnamed, figma]))

    let rows = try #require(await toolbox.call("list_transactions", arguments: [:]).json()["transactions"]?.arrayValue)
    #expect(rows.map { $0["app"] } == ["Figma", .null])

    let detail = try await toolbox.call("get_transaction", arguments: ["id": .string(figma.id.uuidString)]).json()
    #expect(detail["device"] == "this-mac")
    #expect(detail["app"] == "Figma")
  }

  @Test
  func `summary row describes size, state, rules and modification`() async throws {
    var transaction = TransactionSnapshot.fixture(
      seq: 7,
      requestBody: Data("hello".utf8),
      responseHeaders: [("Content-Type", "application/json; charset=utf-8")],
      responseBody: Data(#"{"a":1}"#.utf8),
    )
    transaction.contentType = .json
    transaction.appliedRules = [
      AppliedRule(ruleID: UUID(), ruleName: "Mock items", kind: .mapLocal, phase: .response)
    ]
    transaction.modifiedResponse = ModifiedResponse(statusCode: 200, statusMessage: "OK", headers: [], body: nil)
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(transactions: [transaction]))

    let row = try #require(await toolbox.call("list_transactions", arguments: [:]).json()["transactions"]?[0])

    #expect(row["time"] == "2027-01-15T08:00:00.000Z")
    #expect(row["request_bytes"] == 5)
    #expect(row["response_bytes"] == 7)
    #expect(row["content_type"] == "application/json")
    #expect(row["state"] == "completed")
    #expect(row["websocket"] == false)
    #expect(row["applied_rules"] == ["map_local: Mock items"])
    #expect(row["response_modified"] == true)
  }
}
