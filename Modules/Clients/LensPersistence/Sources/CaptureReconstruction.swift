import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine

extension CaptureStore {
  public func rebuiltTransactions(runId: UUID) throws -> [HttpTransaction] {
    let transactions = try loadTransactionRecords(runId: runId).compactMap(Self.makeTransaction(from:))
    for transaction in transactions {
      try fillPayloads(of: transaction)
    }
    return transactions
  }

  public func fillPayloads(of transaction: HttpTransaction) throws {
    let transactionId = transaction.id
    transaction.requestBody = try loadBody(transactionId: transactionId, phase: .request)?.payloadData
    if let response = try loadBody(transactionId: transactionId, phase: .response) {
      transaction.responseBody = response.payloadData
      transaction.hasResponseBody = true
    }
    if transaction.isWebSocket {
      transaction.webSocketMessages = try loadMessages(
        transactionId: transactionId,
        messageCount: transaction.webSocketMessageCount,
      )
    }
    if transaction.modifiedResponse != nil {
      transaction.modifiedResponse?.body =
        try loadBody(transactionId: transactionId, phase: .modifiedResponse)?.payloadData
    }
  }

  public static func makeTransaction(from record: HttpTransactionRecord) -> HttpTransaction? {
    guard let url = URL(string: record.urlString) else { return nil }
    let transaction = HttpTransaction(
      id: record.id,
      sequenceNumber: record.sequenceNumber,
      startTime: Date(timeIntervalSinceReferenceDate: record.startTimeInterval),
      method: record.method,
      url: url,
      host: record.host,
      requestHeaders: record.decodedRequestHeaders(),
      requestBody: nil,
      requestSize: record.requestSize,
      isHTTPS: record.isHTTPS,
      connectionState: ConnectionState(rawValue: record.connectionStateRawValue) ?? .completed,
      clientAddress: record.clientAddress,
      clientApp: record.clientApp,
    )
    let responseHeaders = record.decodedResponseHeaders()
    transaction.statusCode = record.statusCode
    transaction.statusMessage = record.statusMessage
    transaction.responseHeaders = responseHeaders
    transaction.responseSize = record.responseSize
    transaction.requestSentTime = record.requestSentTimeInterval.map(Date.init(timeIntervalSinceReferenceDate:))
    transaction.firstByteTime = record.firstByteTimeInterval.map(Date.init(timeIntervalSinceReferenceDate:))
    transaction.completionTime = record.completionTimeInterval.map(Date.init(timeIntervalSinceReferenceDate:))
    transaction.isWebSocket = record.isWebSocket
    transaction.webSocketMessageCount = record.webSocketMessageCount
    transaction.highlightColor = record.highlightColorRawValue.flatMap(HighlightColor.init(rawValue:))
    transaction.isSentByLens = record.isSentByLens
    transaction.duplicateOf = record.duplicateOf
    transaction.nPlusOneGroup = record.nPlusOneGroup
    transaction.appliedRules = record.appliedRules
    if let modifiedHeaders = record.decodedModifiedResponseHeaders() {
      transaction.modifiedResponse = ModifiedResponse(
        statusCode: record.modifiedStatusCode ?? record.statusCode ?? 0,
        statusMessage: record.modifiedStatusMessage,
        headers: modifiedHeaders,
        body: nil,
      )
    }
    transaction.contentType = ContentType(
      from: responseHeaders?.first { name, _ in name.lowercased() == "content-type" }?.1
    )
    return transaction
  }

  private func loadMessages(transactionId: UUID, messageCount: Int) throws -> [WebSocketMessage] {
    let rows = try loadWebSocketMessages(
      transactionId: transactionId,
      limit: max(messageCount, 200),
    )
    return try rows.map { row in
      let payload = try loadWebSocketPayload(messageId: row.id)?.payloadData ?? Data()
      return WebSocketMessage(
        id: row.id,
        timestamp: row.timestamp,
        direction: WebSocketMessage.Direction(rawValue: row.directionRawValue) ?? .received,
        opcode: WebSocketMessage.Opcode(rawValue: row.opcodeRawValue) ?? .text,
        payload: payload,
      )
    }
  }
}
