import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import zlib

struct FixedSnapshots: TrafficSnapshotProvider {
  var status: LensStatus = .fixture
  var redaction: RedactionPolicy = .init(isEnabled: true, extraHeaderNames: [])
  var transactions: [TransactionSnapshot]

  func snapshot() async -> TrafficSnapshot {
    TrafficSnapshot(status: status, redaction: redaction, transactions: transactions)
  }

  func version() async -> Int {
    0
  }
}

actor ChangingSnapshots: TrafficSnapshotProvider {
  private var transactions: [TransactionSnapshot]
  private var currentVersion = 0
  private(set) var snapshotCalls = 0

  init(_ transactions: [TransactionSnapshot] = []) {
    self.transactions = transactions
  }

  func snapshot() async -> TrafficSnapshot {
    snapshotCalls += 1
    return TrafficSnapshot(
      status: .fixture,
      redaction: .init(isEnabled: true, extraHeaderNames: []),
      transactions: transactions,
    )
  }

  func version() async -> Int {
    currentVersion
  }

  func append(_ transaction: TransactionSnapshot) {
    transactions.append(transaction)
    currentVersion += 1
  }

  func replace(_ transaction: TransactionSnapshot) {
    guard let index = transactions.firstIndex(where: { $0.id == transaction.id }) else { return }
    transactions[index] = transaction
    currentVersion += 1
  }

  nonisolated func later(_ delay: Duration, _ change: @escaping @Sendable (isolated ChangingSnapshots) -> Void) {
    Task {
      try? await Task.sleep(for: delay)
      await self.apply(change)
    }
  }

  private func apply(_ change: @Sendable (isolated ChangingSnapshots) -> Void) {
    change(self)
  }
}

extension LensStatus {
  static let fixture: LensStatus = .init(
    appVersion: "1.0 (100)",
    isProxyRunning: true,
    proxyEndpoint: "127.0.0.1:9090",
    isCapturePaused: false,
    isRecording: false,
    captureLimitBytes: 10_485_760,
  )
}

extension TransactionSnapshot {
  static func fixture(
    id: UUID = UUID(),
    seq: Int,
    method: String = "GET",
    url: String = "https://api.example.com/items",
    status: Int? = 200,
    requestHeaders: [(String, String)] = [],
    requestBody: Data? = nil,
    responseHeaders: [(String, String)]? = [("Content-Type", "application/json")],
    responseBody: Data? = nil,
    start: TimeInterval = 0,
    durationMs: Double? = 120,
    state: ConnectionState? = nil,
  ) -> TransactionSnapshot {
    let url = URL(string: url)!
    let startTime = Date(timeIntervalSince1970: 1_800_000_000 + start)
    return TransactionSnapshot(
      id: id,
      sequenceNumber: seq,
      startTime: startTime,
      method: method,
      url: url,
      host: url.host() ?? "",
      requestHeaders: requestHeaders,
      requestBody: requestBody,
      requestSize: requestBody?.count ?? 0,
      statusCode: status,
      statusMessage: status == nil ? nil : "OK",
      responseHeaders: status == nil ? nil : responseHeaders,
      responseBody: responseBody,
      responseSize: responseBody?.count ?? (status == nil ? nil : 0),
      completionTime: durationMs.map { startTime.addingTimeInterval($0 / 1000) },
      isHTTPS: url.scheme == "https",
      connectionState: state ?? (status == nil ? .requestSent : .completed),
      clientAddress: "127.0.0.1:50000",
    )
  }
}

extension ToolResult {
  func json() throws -> JSONValue {
    try JSONValue.decode(texts[0])
  }
}

func gzip(_ text: String) throws -> Data {
  let data = Data(text.utf8)
  let deflated = try (data as NSData).compressed(using: .zlib) as Data
  var output = Data([0x1F, 0x8B, 0x08, 0, 0, 0, 0, 0, 0, 0x03])
  output.append(deflated)
  let checksum = data.withUnsafeBytes { buffer in
    UInt32(crc32(0, buffer.bindMemory(to: Bytef.self).baseAddress, uInt(buffer.count)))
  }
  withUnsafeBytes(of: checksum.littleEndian) { output.append(contentsOf: $0) }
  withUnsafeBytes(of: UInt32(data.count).littleEndian) { output.append(contentsOf: $0) }
  return output
}
