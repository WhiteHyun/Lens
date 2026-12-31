import Foundation
import SQLiteData

public struct CaptureRunSummary: Equatable, Identifiable, Sendable {
  public let id: UUID
  public var spaceId: UUID
  public var name: String
  public var startedAt: Date
  public var completedAt: Date?
  public var isPinned: Bool
  public var transactionCount: Int
  public var webSocketMessageCount: Int
  public var storedPayloadByteCount: Int
  public var tags: [String]
  public var environment: String?
  public var deviceLabel: String?
  public var clientSummary: String?
  public var notes: String?
  public var sessionType: SessionType
  public var archivedAt: Date?
  public var ruleCount: Int

  public init(record: CaptureRunRecord) {
    id = record.id
    spaceId = record.spaceId
    name = record.name
    startedAt = record.startedAt
    completedAt = record.completedAt
    isPinned = record.isPinned
    transactionCount = record.transactionCount
    webSocketMessageCount = record.webSocketMessageCount
    storedPayloadByteCount = record.storedPayloadByteCount
    tags = record.tags
    environment = record.environment
    deviceLabel = record.deviceLabel
    clientSummary = record.clientSummary
    notes = record.notes
    sessionType = record.sessionType
    archivedAt = record.archivedAt
    ruleCount = record.ruleSnapshotCount
  }

  public var savedAt: Date {
    completedAt ?? startedAt
  }
}

public enum CaptureRunStore {
  public static func deleteRun(id: UUID, db: Database) throws {
    try WebSocketPayloadRecord.where { $0.captureRunId.eq(id) }.delete().execute(db)
    try WebSocketMessageRecord.where { $0.captureRunId.eq(id) }.delete().execute(db)
    try HttpBodyRecord.where { $0.captureRunId.eq(id) }.delete().execute(db)
    try HttpTransactionRecord.where { $0.captureRunId.eq(id) }.delete().execute(db)
    try CaptureRunRecord.find(id).delete().execute(db)
  }

  @discardableResult
  public static func setArchived(id: UUID, archivedAt: Date?, db: Database) throws -> Bool {
    guard var run = try CaptureRunRecord.find(id).fetchOne(db) else { return false }
    run.archivedAtTimeInterval = archivedAt?.timeIntervalSinceReferenceDate
    try CaptureRunRecord.upsert { run }.execute(db)
    return true
  }

  public static func setPinned(id: UUID, isPinned: Bool, db: Database) throws {
    guard var run = try CaptureRunRecord.find(id).fetchOne(db) else { return }
    run.isPinned = isPinned
    try CaptureRunRecord.upsert { run }.execute(db)
  }

  public static func rename(id: UUID, name: String, db: Database) throws {
    guard var run = try CaptureRunRecord.find(id).fetchOne(db) else { return }
    run.name = name
    try CaptureRunRecord.upsert { run }.execute(db)
  }
}
