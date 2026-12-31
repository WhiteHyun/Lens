import CustomDump
import Foundation
import ProxyEngine
import SQLiteData
import Testing
@testable import LensDatabase

@MainActor
struct CaptureRunDigestTests {
  private let shop: TrafficClientApp = .init(
    name: "Shop",
    bundleIdentifier: "com.example.shop",
    path: "/Applications/Shop.app",
  )

  @Test
  func `hosts come busiest first, and only failed requests and errors count as failed`() throws {
    let digest = try digest(of: [
      transaction(host: "cdn.example", status: 304, address: "127.0.0.1", app: shop),
      transaction(host: "api.example", status: 200, address: "127.0.0.1", app: shop),
      transaction(host: "api.example", status: 404, address: "127.0.0.1", app: shop),
      transaction(host: "api.example", state: .failed, address: "127.0.0.1", app: shop),
      transaction(host: "auth.example", status: 500, address: "127.0.0.1", app: shop),
      transaction(host: "tracker.example", method: "CONNECT", state: .failed, address: "127.0.0.1", app: shop),
    ])
    expectNoDifference(digest, CaptureRunDigest(
      hosts: ["api.example", "auth.example", "cdn.example"],
      requestCount: 5,
      connectionCount: 1,
      failedCount: 3,
      sender: .app(shop),
    ))
  }

  @Test
  func `another session's requests aren't counted`() throws {
    let database = try LensDatabase.makeTemporary()
    let run = CaptureRunRecord(name: "Mine", startedAt: Date())
    let other = CaptureRunRecord(name: "Other", startedAt: Date())
    let request = HttpTransactionRecord(from: transaction(host: "other.example"), captureRunId: other.id)
    try database.write { db in
      try CaptureRunRecord.insert { [run, other] }.execute(db)
      try HttpTransactionRecord.insert { request }.execute(db)
    }
    try expectNoDifference(database.read { try CaptureRunDigest(runID: run.id, db: $0) }, CaptureRunDigest())
  }

  @Test
  func `a session of connections alone says where they went`() throws {
    let digest = try digest(of: [
      transaction(host: "a.example", method: "CONNECT", address: "127.0.0.1"),
      transaction(host: "b.example", method: "CONNECT", address: "127.0.0.1"),
      transaction(host: "b.example", method: "CONNECT", address: "127.0.0.1"),
    ])
    expectNoDifference(digest, CaptureRunDigest(
      hosts: ["b.example", "a.example"],
      connectionCount: 3,
      sender: .client(TrafficClient(id: .thisMac, requestCount: 3)),
    ))
  }

  @Test
  func `the one that sent the most stands for the session, and a device says what it is`() throws {
    let iPhone = [("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X)")]
    let digest = try digest(of: [
      transaction(host: "a.example", address: "127.0.0.1", app: shop),
      transaction(host: "a.example", address: "192.168.0.12"),
      transaction(host: "b.example", address: "192.168.0.12", headers: iPhone),
    ])
    expectNoDifference(
      digest.sender,
      .client(TrafficClient(id: .device("192.168.0.12"), platform: .iPhone, requestCount: 2)),
    )
  }

  @Test
  func `a device is what its requests say, not the many connections before them`() throws {
    let connection = [("User-Agent", "MobileSafari/8622 CFNetwork/3860 Darwin/25.1.0")]
    let iPhone = [("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X)")]
    let connections = (0 ..< 60).map { _ in
      transaction(host: "gateway.example", method: "CONNECT", address: "192.168.0.12", headers: connection)
    }
    let request = transaction(host: "a.example", address: "192.168.0.12", headers: iPhone)
    try expectNoDifference(
      digest(of: connections + [request]).sender,
      .client(TrafficClient(id: .device("192.168.0.12"), platform: .iPhone, requestCount: 1)),
    )
    try expectNoDifference(
      digest(of: connections).sender,
      .client(TrafficClient(id: .device("192.168.0.12"), platform: .apple, requestCount: 60)),
    )
  }

  @Test
  func `an imported HAR says nothing of who sent it`() throws {
    let digest = try digest(of: [transaction(host: "a.example")])
    expectNoDifference(digest.sender, .client(TrafficClient(id: .unknown, requestCount: 1)))
  }

  @Test
  func `connections from before Lens kept an address aren't an imported HAR`() throws {
    let digest = try digest(of: [transaction(host: "a.example", method: "CONNECT")])
    expectNoDifference(digest, CaptureRunDigest(hosts: ["a.example"], connectionCount: 1))
  }

  private func digest(of transactions: [HttpTransaction]) throws -> CaptureRunDigest {
    let database = try LensDatabase.makeTemporary()
    let run = CaptureRunRecord(name: "Session", startedAt: Date())
    let requests = transactions.map { HttpTransactionRecord(from: $0, captureRunId: run.id) }
    try database.write { db in
      try CaptureRunRecord.insert { run }.execute(db)
      try HttpTransactionRecord.insert { requests }.execute(db)
    }
    return try database.read { try CaptureRunDigest(runID: run.id, db: $0) }
  }

  private func transaction(
    host: String,
    method: String = "GET",
    status: Int? = nil,
    state: ConnectionState = .completed,
    address: String? = nil,
    app: TrafficClientApp? = nil,
    headers: [(String, String)] = [],
  ) -> HttpTransaction {
    let transaction = HttpTransaction(
      sequenceNumber: 1,
      method: method,
      url: URL(string: "https://\(host)/") ?? URL(filePath: "/"),
      host: host,
      requestHeaders: headers,
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: state,
      clientAddress: address,
      clientApp: app,
    )
    transaction.statusCode = status
    return transaction
  }
}
