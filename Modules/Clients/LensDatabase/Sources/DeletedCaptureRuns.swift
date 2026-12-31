import Foundation
import LensFoundation
import SQLiteData

public enum DeletedCaptureRuns {
  private static let tables = [
    "captureRunRecords",
    "httpTransactionRecords",
    "httpBodyRecords",
    "webSocketMessageRecords",
    "webSocketPayloadRecords",
  ]

  public static func remove(_ id: UUID, db: Database) throws -> Bool {
    guard try CaptureRunRecord.find(id).fetchOne(db) != nil else { return false }
    for table in tables {
      try copy(id, from: table, to: kept(table), key: key(of: table), db: db)
    }
    try CaptureRunStore.deleteRun(id: id, db: db)
    return true
  }

  public static func restore(_ id: UUID, db: Database) throws -> Bool {
    guard try ids(db).contains(id) else { return false }
    try db.execute(
      sql: """
        UPDATE "deleted_captureRunRecords" SET "spaceId" = ?
        WHERE "id" = ? AND "spaceId" NOT IN (SELECT "id" FROM "spaceRecords")
        """,
      arguments: [stored(Space.defaultID), stored(id)],
    )
    for table in tables {
      try copy(id, from: kept(table), to: table, key: key(of: table), db: db)
    }
    try purge([id], db: db)
    return true
  }

  public static func ids(_ db: Database) throws -> [UUID] {
    try String.fetchAll(db, sql: #"SELECT "id" FROM "deleted_captureRunRecords""#).compactMap(UUID.init(uuidString:))
  }

  public static func purge(_ ids: [UUID], db: Database) throws {
    for id in ids {
      for table in tables {
        try db.execute(
          sql: #"DELETE FROM "\#(kept(table))" WHERE "\#(key(of: table))" = ?"#,
          arguments: [stored(id)],
        )
      }
    }
  }

  private static func copy(_ id: UUID, from source: String, to target: String, key: String, db: Database) throws {
    let columns = try db.columns(in: source).map { #""\#($0.name)""# }.joined(separator: ", ")
    try db.execute(
      sql: #"INSERT INTO "\#(target)" (\#(columns)) SELECT \#(columns) FROM "\#(source)" WHERE "\#(key)" = ?"#,
      arguments: [stored(id)],
    )
  }

  private static func kept(_ table: String) -> String {
    "deleted_\(table)"
  }

  private static func key(of table: String) -> String {
    table == "captureRunRecords" ? "id" : "captureRunId"
  }

  private static func stored(_ id: UUID) -> String {
    id.uuidString.lowercased()
  }
}
