import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import SQLiteData
import StructuredQueries
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct RuleFolderMigrationTests {
  private let spaceID: UUID = Space.defaultID

  private nonisolated func id(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
  }

  private func legacyDatabase(
    mapLocal: [(UUID, Int)],
    rewrite: [(UUID, Int)],
    breakpoints: [(UUID, Int)],
  ) async throws -> any DatabaseWriter {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("Lens-RuleFolders-\(UUID().uuidString).sqlite").path
    let database = try SQLiteData.defaultDatabase(path: path)
    let migrator = LensDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false)
    try migrator.migrate(database, upTo: "Track legacy Muted Host cleanup")
    try await database.write { db in
      for (id, order) in mapLocal {
        try #sql(
          """
          INSERT INTO "mapLocalRuleRecords" (
            "id", "spaceId", "isEnabled", "name", "matchModeRawValue", "responseSourceRawValue",
            "statusCode", "responseHeadersData", "sortOrder"
          )
          VALUES (\(id), \(spaceID), 1, 'ml', 'glob', 'localFile', 200, X'5B5D', \(order))
          """
        )
        .execute(db)
      }
      for (id, order) in rewrite {
        try #sql(
          """
          INSERT INTO "rewriteRuleRecords" (
            "id", "spaceId", "isEnabled", "name", "matchModeRawValue", "actionsData", "sortOrder"
          )
          VALUES (\(id), \(spaceID), 1, 'rw', 'glob', X'5B5D', \(order))
          """
        )
        .execute(db)
      }
      for (id, order) in breakpoints {
        try #sql(
          """
          INSERT INTO "breakpointRuleRecords" (
            "id", "spaceId", "isEnabled", "name", "matchModeRawValue",
            "interceptRequest", "interceptResponse", "sortOrder"
          )
          VALUES (\(id), \(spaceID), 1, 'bp', 'glob', 1, 0, \(order))
          """
        )
        .execute(db)
      }
    }
    return database
  }

  private func rootOrder(_ database: any DatabaseWriter) async throws -> [UUID] {
    try await database.read { db in
      try #sql(
        """
        SELECT "id", "sortOrder" FROM "mapLocalRuleRecords" WHERE "folderId" IS NULL
        UNION ALL SELECT "id", "sortOrder" FROM "rewriteRuleRecords" WHERE "folderId" IS NULL
        UNION ALL SELECT "id", "sortOrder" FROM "breakpointRuleRecords" WHERE "folderId" IS NULL
        ORDER BY 2
        """,
        as: (UUID, Int).self,
      )
      .fetchAll(db)
      .map(\.0)
    }
  }

  @Test
  func `existing rules move to the root in one order, by kind and then their old order`() async throws {
    let database = try await legacyDatabase(
      mapLocal: [(id(2), 1), (id(1), 0)],
      rewrite: [(id(3), 0)],
      breakpoints: [(id(5), 1), (id(4), 0)],
    )

    try LensDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false).migrate(database)
    PersistenceManager(database: database).prepareRuleOrder()

    #expect(try await rootOrder(database) == [id(1), id(2), id(3), id(4), id(5)])
    let sortOrders = try await database.read { db in
      try #sql(#"SELECT "sortOrder" FROM "breakpointRuleRecords" ORDER BY 1"#, as: Int.self).fetchAll(db)
    }
    #expect(sortOrders == [3, 4])
    let folders = try await database.read { db in
      try #sql(#"SELECT count(*) FROM "ruleFolderRecords""#, as: Int.self).fetchOne(db)
    }
    #expect(folders == 0)
  }

  @Test
  func `rules another Mac already put in one order keep it`() async throws {
    let database = try await legacyDatabase(
      mapLocal: [(id(1), 0), (id(2), 1)],
      rewrite: [(id(3), 2)],
      breakpoints: [(id(4), 3)],
    )

    try LensDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false).migrate(database)
    PersistenceManager(database: database).prepareRuleOrder()

    #expect(try await rootOrder(database) == [id(1), id(2), id(3), id(4)])
    let sortOrders = try await database.read { db in
      try #sql(#"SELECT "sortOrder" FROM "rewriteRuleRecords""#, as: Int.self).fetchAll(db)
    }
    #expect(sortOrders == [2])
  }

  @Test
  func `a rule or folder can arrive before the folder it points at`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let ruleID = id(7)
    let missingFolder = id(900)
    let childFolder = id(901)

    try await database.write { db in
      try MapLocalRuleRecord.insert {
        MapLocalRuleRecord(from: MapLocalRule(id: ruleID, name: "early"), sortOrder: 0, spaceId: Space.defaultID)
      }
      .execute(db)
      try #sql(
        """
        UPDATE "mapLocalRuleRecords" SET "folderId" = \(missingFolder) WHERE "id" = \(ruleID)
        """
      )
      .execute(db)
      try #sql(
        """
        INSERT INTO "ruleFolderRecords"
          ("id", "spaceId", "parentFolderId", "name", "isEnabled", "sortOrder", "createdAtTimeInterval")
        VALUES (\(childFolder), \(Space.defaultID), \(missingFolder), 'Child', 1, 1, 0)
        """
      )
      .execute(db)
    }

    #expect(persistence.loadMapLocalRules(forSpace: Space.defaultID).map(\.id) == [ruleID])
  }

  @Test
  func `normalizing after a sync keeps one order across kinds`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let space = Space.defaultID
    try await database.write { db in
      try RewriteRuleRecord.insert {
        RewriteRuleRecord(from: RewriteRule(id: id(1), name: "rw"), sortOrder: 0, spaceId: space)
      }
      .execute(db)
      try MapLocalRuleRecord.insert {
        MapLocalRuleRecord(from: MapLocalRule(id: id(2), name: "ml"), sortOrder: 2, spaceId: space)
      }
      .execute(db)
      try BreakpointRuleRecord.insert {
        BreakpointRuleRecord(from: BreakpointRule(id: id(3), name: "bp"), sortOrder: 5, spaceId: space)
      }
      .execute(db)
    }

    persistence.normalizeWorkspaceSortOrders()

    let orders = try await database.read { db in
      try #sql(
        """
        SELECT "id", "sortOrder" FROM "mapLocalRuleRecords"
        UNION ALL SELECT "id", "sortOrder" FROM "rewriteRuleRecords"
        UNION ALL SELECT "id", "sortOrder" FROM "breakpointRuleRecords"
        ORDER BY 2
        """,
        as: (UUID, Int).self,
      )
      .fetchAll(db)
    }
    #expect(orders.map(\.0) == [id(1), id(2), id(3)])
    #expect(orders.map(\.1) == [0, 1, 2])
  }
}
