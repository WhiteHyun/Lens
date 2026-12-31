import Foundation
import LensFoundation
import SQLiteData

public nonisolated enum RequestUncheckedStore {
  public static func rows(forRequest requestId: UUID, db: Database) throws -> UncheckedRows {
    try SavedRequestUncheckedRecord.find(requestId).fetchOne(db).flatMap { decoded($0.rowsData) } ?? UncheckedRows()
  }

  public static func rows(inSpace spaceId: UUID, db: Database) throws -> [UUID: UncheckedRows] {
    let records = try SavedRequestUncheckedRecord
      .join(SavedRequest.all) { $0.id.eq($1.id) }
      .join(SavedRequestCollection.all) { _, requests, collections in requests.collectionId.eq(collections.id) }
      .where { _, _, collections in collections.spaceId.eq(spaceId) }
      .select { unchecked, _, _ in unchecked }
      .fetchAll(db)
    var rows = [UUID: UncheckedRows]()
    for record in records {
      rows[record.id] = decoded(record.rowsData)
    }
    return rows
  }

  public static func setRows(_ rows: UncheckedRows, forRequest requestId: UUID, db: Database) throws {
    guard try rows != Self.rows(forRequest: requestId, db: db) else { return }
    if rows.isEmpty {
      try SavedRequestUncheckedRecord.find(requestId).delete().execute(db)
    } else {
      let record = try SavedRequestUncheckedRecord(id: requestId, rowsData: JSONEncoder.sorted.encode(rows))
      try SavedRequestUncheckedRecord.upsert { record }.execute(db)
    }
  }

  private static func decoded(_ data: Data) -> UncheckedRows? {
    try? JSONDecoder().decode(UncheckedRows.self, from: data)
  }
}
