import CustomDump
import Foundation
import LensFoundation
import ProxyEngine
import SQLiteData
import Testing
@testable import LensDatabase

@MainActor
struct DeletedCaptureRunsTests {
  private let checkout: Contents = .init(name: "Checkout", number: 1)
  private let login: Contents = .init(name: "Login", number: 2)

  @Test
  func `a deleted session leaves every table, and Undo puts back each row as it was`() throws {
    let database = try LensDatabase.makeTemporary()
    try insert([checkout, login], into: database)
    let before = try rows(database)
    try #require(before.payloads.count == 2)

    let wasRemoved = try database.write { try DeletedCaptureRuns.remove(checkout.run.id, db: $0) }
    #expect(wasRemoved)
    try expectNoDifference(rows(database), Rows(login))
    try expectNoDifference(database.read { try DeletedCaptureRuns.ids($0) }, [checkout.run.id])

    let wasRestored = try database.write { try DeletedCaptureRuns.restore(checkout.run.id, db: $0) }
    #expect(wasRestored)
    try expectNoDifference(rows(database), before)
    try expectNoDifference(database.read { try DeletedCaptureRuns.ids($0) }, [])
    try expectNoDifference(keptRowCount(database), 0)
  }

  @Test
  func `a session that isn't there is neither deleted nor put back`() throws {
    let database = try LensDatabase.makeTemporary()
    try insert([login], into: database)

    let wasRemoved = try database.write { try DeletedCaptureRuns.remove(checkout.run.id, db: $0) }
    let wasRestored = try database.write { try DeletedCaptureRuns.restore(checkout.run.id, db: $0) }
    let wasDoubled = try database.write { try DeletedCaptureRuns.restore(login.run.id, db: $0) }
    #expect(!wasRemoved)
    #expect(!wasRestored)
    #expect(!wasDoubled)
    try expectNoDifference(rows(database), Rows(login))
  }

  @Test
  func `a session whose Space is gone comes back in Default`() throws {
    let database = try LensDatabase.makeTemporary()
    let staging = Space(id: UUID(), name: "Staging", sortOrder: 1)
    var session = checkout
    session.run.spaceId = staging.id
    try database.write { db in try SpaceRecord.insert { SpaceRecord(from: staging) }.execute(db) }
    try insert([session], into: database)

    try database.write { db in
      _ = try DeletedCaptureRuns.remove(session.run.id, db: db)
      try SpaceRecord.find(staging.id).delete().execute(db)
    }
    let wasRestored = try database.write { try DeletedCaptureRuns.restore(session.run.id, db: $0) }
    #expect(wasRestored)
    session.run.spaceId = Space.defaultID
    try expectNoDifference(rows(database), Rows(session))
  }

  @Test
  func `a session that can't come back whole stays kept`() throws {
    let database = try LensDatabase.makeTemporary()
    try insert([checkout], into: database)
    _ = try database.write { try DeletedCaptureRuns.remove(checkout.run.id, db: $0) }
    var newer = login
    newer.message = WebSocketMessageRecord(
      id: checkout.message.id,
      captureRunId: newer.run.id,
      transactionId: newer.transaction.id,
      sortOrder: 0,
      timestamp: Date(timeIntervalSinceReferenceDate: 0),
      directionRawValue: "outgoing",
      opcodeRawValue: "text",
      originalByteCount: 0,
      storedByteCount: 0,
      isTruncated: false,
    )
    newer.payload.messageId = newer.message.id
    try insert([newer], into: database)

    #expect(throws: DatabaseError.self) {
      try database.write { try DeletedCaptureRuns.restore(checkout.run.id, db: $0) }
    }
    try expectNoDifference(rows(database), Rows(newer))
    try expectNoDifference(database.read { try DeletedCaptureRuns.ids($0) }, [checkout.run.id])
    try expectNoDifference(keptRowCount(database), 5)
  }

  @Test
  func `dropping a deleted session leaves the others that are kept`() throws {
    let database = try LensDatabase.makeTemporary()
    try insert([checkout, login], into: database)
    try database.write { db in
      _ = try DeletedCaptureRuns.remove(checkout.run.id, db: db)
      _ = try DeletedCaptureRuns.remove(login.run.id, db: db)
      try DeletedCaptureRuns.purge([checkout.run.id], db: db)
    }

    try expectNoDifference(keptRowCount(database), 5)
    let isBack = try database.write { try DeletedCaptureRuns.restore(login.run.id, db: $0) }
    #expect(isBack)
    try expectNoDifference(rows(database), Rows(login))
  }

  @Test(arguments: [
    "captureRunRecords",
    "httpTransactionRecords",
    "httpBodyRecords",
    "webSocketMessageRecords",
    "webSocketPayloadRecords",
  ])
  func `the copy of a table has all of its columns`(table: String) throws {
    let database = try LensDatabase.makeTemporary()
    let (columns, kept) = try database.read { db in
      try (db.columns(in: table).map(\.name).sorted(), db.columns(in: "deleted_\(table)").map(\.name).sorted())
    }
    expectNoDifference(kept, columns)
  }

  fileprivate struct Contents {
    var run: CaptureRunRecord
    var transaction: HttpTransactionRecord
    var body: HttpBodyRecord
    var message: WebSocketMessageRecord
    var payload: WebSocketPayloadRecord
  }

  fileprivate struct Rows: Equatable {
    var runs: [CaptureRunRecord]
    var transactions: [HttpTransactionRecord]
    var bodies: [HttpBodyRecord]
    var messages: [WebSocketMessageRecord]
    var payloads: [WebSocketPayloadRecord]
  }

  private func insert(_ sessions: [Contents], into database: any DatabaseWriter) throws {
    try database.write { db in
      for session in sessions {
        try CaptureRunRecord.insert { session.run }.execute(db)
        try HttpTransactionRecord.insert { session.transaction }.execute(db)
        try HttpBodyRecord.insert { session.body }.execute(db)
        try WebSocketMessageRecord.insert { session.message }.execute(db)
        try WebSocketPayloadRecord.insert { session.payload }.execute(db)
      }
    }
  }

  private func rows(_ database: any DatabaseWriter) throws -> Rows {
    try database.read { db in
      try Rows(
        runs: CaptureRunRecord.order { $0.name }.fetchAll(db),
        transactions: HttpTransactionRecord.order { $0.sequenceNumber }.fetchAll(db),
        bodies: HttpBodyRecord.order { $0.storedByteCount }.fetchAll(db),
        messages: WebSocketMessageRecord.order { $0.sortOrder }.fetchAll(db),
        payloads: WebSocketPayloadRecord.order { $0.sha256Hex }.fetchAll(db),
      )
    }
  }

  private func keptRowCount(_ database: any DatabaseWriter) throws -> Int {
    try database.read { db in
      let tables = [
        "captureRunRecords",
        "httpTransactionRecords",
        "httpBodyRecords",
        "webSocketMessageRecords",
        "webSocketPayloadRecords",
      ]
      return try tables.reduce(0) { count, table in
        try count + (Int.fetchOne(db, sql: #"SELECT count(*) FROM "deleted_\#(table)""#) ?? 0)
      }
    }
  }
}

extension DeletedCaptureRunsTests.Contents {
  @MainActor
  fileprivate init(name: String, number: Int) {
    let saved = Date(timeIntervalSinceReferenceDate: 800_000_000.25)
    let bytes = Data([0x00, 0xFF, 0x7B, UInt8(number)])
    let run = CaptureRunRecord(
      id: UUID(),
      name: name,
      startedAt: saved.addingTimeInterval(-60),
      completedAt: saved,
      isPinned: true,
      transactionCount: 1,
      webSocketMessageCount: 1,
      storedPayloadByteCount: 8,
      tags: ["shop"],
      environment: "Staging",
      notes: "Fails on the second try",
      archivedAt: saved,
    )
    let request = HttpTransaction(
      sequenceNumber: number,
      method: "GET",
      url: URL(string: "https://api.example/socket") ?? URL(filePath: "/"),
      host: "api.example",
      requestHeaders: [("Accept", "application/json")],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
      clientAddress: "127.0.0.1",
    )
    request.statusCode = 101
    let transaction = HttpTransactionRecord(from: request, captureRunId: run.id)
    let message = WebSocketMessageRecord(
      id: UUID(),
      captureRunId: run.id,
      transactionId: transaction.id,
      sortOrder: number,
      timestamp: saved,
      directionRawValue: "outgoing",
      opcodeRawValue: "binary",
      originalByteCount: bytes.count,
      storedByteCount: bytes.count,
      isTruncated: false,
    )
    self.run = run
    self.transaction = transaction
    body = HttpBodyRecord(
      id: UUID(),
      captureRunId: run.id,
      transactionId: transaction.id,
      phaseRawValue: "response",
      originalByteCount: number,
      storedByteCount: number,
      isTruncated: true,
      payloadData: bytes,
    )
    self.message = message
    payload = WebSocketPayloadRecord(
      id: message.id,
      captureRunId: run.id,
      messageId: message.id,
      sha256Hex: String(number),
      payloadData: bytes,
    )
  }
}

extension DeletedCaptureRunsTests.Rows {
  fileprivate init(_ session: DeletedCaptureRunsTests.Contents) {
    self.init(
      runs: [session.run],
      transactions: [session.transaction],
      bodies: [session.body],
      messages: [session.message],
      payloads: [session.payload],
    )
  }
}
