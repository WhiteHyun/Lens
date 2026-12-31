#if DEBUG
import Foundation
import ProxyEngine

extension HttpTransaction {
  public static var previewSample: HttpTransaction {
    let url = URL(string: "https://api.lens.dev/api/projects?team=core&include=archived")!
    let start = Date(timeIntervalSince1970: 1_718_790_629.521)
    let transaction = HttpTransaction(
      id: UUID(),
      sequenceNumber: 42,
      startTime: start,
      method: "GET",
      url: url,
      host: "api.lens.dev",
      requestHeaders: [
        (":method", "GET"),
        (":authority", "api.lens.dev"),
        (":path", "/api/projects"),
        (":scheme", "https"),
        ("accept", "application/json"),
        ("authorization", "Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.payload.signature"),
        ("user-agent", "Lens/0.9.0 (macOS 26.0)"),
        ("accept-encoding", "gzip, deflate, br"),
        ("cookie", "session=abc123; theme=dark"),
        ("x-request-id", "req_8f3e1b8cf2fdc4f60"),
      ],
      requestBody: nil,
      requestSize: 512,
      isHTTPS: true,
      connectionState: .completed,
      clientAddress: "127.0.0.1:52344",
    )
    transaction.statusCode = 500
    transaction.statusMessage = "Internal Server Error"
    transaction.responseHeaders = [
      ("content-type", "application/json"),
      ("content-length", "213"),
      ("server", "lens-edge/1.4"),
      ("cache-control", "no-store"),
      ("set-cookie", "session=abc123; Path=/; HttpOnly; Secure"),
      ("set-cookie", "flash=plan_limit; Path=/; Max-Age=60"),
    ]
    let body = """
      {
        "error": {
          "code": "PROJECT_LIMIT",
          "message": "Plan limit reached",
          "detail": { "limit": 3, "current": 1, "upgrade_url": "https://lens.dev/billing/upgrade" }
        },
        "request_id": "req_8f3e1b8cf2fdc4f60",
        "timestamp": "2024-06-19T09:50:29.123Z"
      }
      """
    transaction.responseBody = Data(body.utf8)
    transaction.responseSize = 213
    transaction.hasResponseBody = true
    transaction.contentType = .json
    transaction.requestSentTime = start.addingTimeInterval(0.058)
    transaction.firstByteTime = start.addingTimeInterval(0.058 + 4.63)
    transaction.completionTime = start.addingTimeInterval(0.058 + 4.63 + 0.045)
    return transaction
  }

  public static var previewWebSocket: HttpTransaction {
    let url = URL(string: "wss://ws.lens.dev/socket")!
    let transaction = HttpTransaction(
      sequenceNumber: 7,
      method: "GET",
      url: url,
      host: "ws.lens.dev",
      requestHeaders: [
        ("upgrade", "websocket"),
        ("connection", "Upgrade"),
        ("sec-websocket-version", "13"),
      ],
      requestBody: nil,
      requestSize: 256,
      isHTTPS: true,
      connectionState: .webSocket,
    )
    transaction.statusCode = 101
    transaction.statusMessage = "Switching Protocols"
    transaction.responseHeaders = [("upgrade", "websocket"), ("connection", "Upgrade")]
    transaction.isWebSocket = true
    transaction.webSocketMessages = [
      WebSocketMessage(direction: .sent, opcode: .text, payload: Data(#"{"type":"subscribe","channel":"jobs"}"#.utf8)),
      WebSocketMessage(direction: .received, opcode: .text, payload: Data(#"{"type":"ack","channel":"jobs"}"#.utf8)),
    ]
    transaction.webSocketMessageCount = transaction.webSocketMessages.count
    return transaction
  }
}
#endif
