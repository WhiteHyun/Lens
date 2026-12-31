import Foundation
import LensMCPServer
import ProxyEngine
import Testing

struct LiveSnapshotTests {
  @Test
  @MainActor
  func `snapshot copies every field the tools read`() throws {
    let id = UUID()
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let transaction = try HttpTransaction(
      id: id,
      sequenceNumber: 42,
      startTime: start,
      method: "PATCH",
      url: #require(URL(string: "https://api.example.com/v1/items/9")),
      host: "api.example.com",
      requestHeaders: [("Content-Type", "application/json")],
      requestBody: Data("{}".utf8),
      requestSize: 120,
      isHTTPS: true,
      connectionState: .completed,
      clientAddress: "192.168.0.7:51000",
    )
    transaction.statusCode = 409
    transaction.statusMessage = "Conflict"
    transaction.responseHeaders = [("Content-Type", "text/plain")]
    transaction.responseBody = Data("taken".utf8)
    transaction.responseSize = 200
    transaction.requestSentTime = start.addingTimeInterval(0.01)
    transaction.firstByteTime = start.addingTimeInterval(0.2)
    transaction.completionTime = start.addingTimeInterval(0.25)
    transaction.contentType = .plainText
    transaction.isWebSocket = true
    transaction.webSocketMessages = [WebSocketMessage(direction: .sent, opcode: .text, payload: Data("hi".utf8))]
    transaction.appliedRules = [AppliedRule(ruleID: UUID(), ruleName: "Rewrite", kind: .rewrite, phase: .request)]
    transaction.modifiedResponse = ModifiedResponse(statusCode: 200, statusMessage: "OK", headers: [], body: Data("ok".utf8))

    let snapshot = TransactionSnapshot(copying: transaction)

    #expect(snapshot.id == id)
    #expect(snapshot.sequenceNumber == 42)
    #expect(snapshot.startTime == start)
    #expect(snapshot.method == "PATCH")
    #expect(snapshot.url.absoluteString == "https://api.example.com/v1/items/9")
    #expect(snapshot.host == "api.example.com")
    #expect(snapshot.requestHeaders.map(\.0) == ["Content-Type"])
    #expect(snapshot.requestBody == Data("{}".utf8))
    #expect(snapshot.requestSize == 120)
    #expect(snapshot.statusCode == 409)
    #expect(snapshot.statusMessage == "Conflict")
    #expect(snapshot.responseHeaders?.map(\.1) == ["text/plain"])
    #expect(snapshot.responseBody == Data("taken".utf8))
    #expect(snapshot.responseSize == 200)
    #expect(snapshot.requestSentTime == start.addingTimeInterval(0.01))
    #expect(snapshot.firstByteTime == start.addingTimeInterval(0.2))
    #expect(snapshot.completionTime == start.addingTimeInterval(0.25))
    #expect(snapshot.isHTTPS)
    #expect(snapshot.connectionState == .completed)
    #expect(snapshot.contentType == .plainText)
    #expect(snapshot.clientAddress == "192.168.0.7:51000")
    #expect(snapshot.isWebSocket)
    #expect(snapshot.webSocketMessages.map(\.payload) == [Data("hi".utf8)])
    #expect(snapshot.appliedRules.map(\.ruleName) == ["Rewrite"])
    #expect(snapshot.modifiedResponse?.body == Data("ok".utf8))
  }
}
