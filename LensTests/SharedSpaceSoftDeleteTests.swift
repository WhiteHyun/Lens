import CloudKit
import CustomDump
import Dependencies
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import LensSync
import SpaceAccessClient
import SQLiteData
import StructuredQueries
import Testing
@testable import Lens

@MainActor
struct SharedSpaceSoftDeleteTests {
  @Test
  func `soft-deleted sharing metadata always resolves unavailable`() {
    let projection = SpaceAccessProjection(
      isDefault: false,
      hasLocalProvenance: false,
      hasMetadata: true,
      metadataIsDeleted: true,
      ownerIsCurrentUser: false,
      hasShare: true,
      isPrivateShare: true,
      participantPermission: .readWrite,
      participantCount: 2,
      hasNonOwnerParticipant: true,
    )

    expectNoDifference(SpaceSharingManager.resolve(projection).access, .unavailable)
  }

  @Test
  func `invitation retry requires a live matching root and rejoin requires completed cleanup`() async throws {
    let database = try LensDatabase.makeTemporary()
    let manager = PersonalSyncManager(
      userDefaults: makeSharedSpaceSoftDeleteDefaults(),
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeSharedSpaceSoftDeleteSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    let store = SpaceStore(database: database)
    store.ensureDefaultSpace()
    let space = Space(name: "Remote", sortOrder: 1)
    store.saveSpace(space)
    let rootRecordID = CKRecord.ID(
      recordName: "\(space.id.uuidString.lowercased()):spaceRecords",
      zoneID: CKRecordZone.ID(zoneName: "remote-zone", ownerName: "remote-owner"),
    )

    try await database.write { db in
      try LocalSpaceProvenanceRecord.find(space.id).delete().execute(db)
      try insertMetadata(
        spaceID: space.id,
        zoneName: rootRecordID.zoneID.zoneName,
        ownerName: rootRecordID.zoneID.ownerName,
        isDeleted: false,
        db: db,
      )
    }

    let liveMetadataIsDuplicate = try await PersonalSyncEngine.invitationIsDuplicate(
      spaceID: space.id,
      rootRecordID: rootRecordID,
      database: database,
    )
    expectNoDifference(liveMetadataIsDuplicate, true)

    try await database.write { db in
      try #sql("""
        UPDATE sqlitedata_icloud.sqlitedata_icloud_metadata
        SET "_isDeleted" = 1
        WHERE "recordPrimaryKey" = \(bind: space.id.uuidString.lowercased())
          AND "recordType" = 'spaceRecords'
        """)
      .execute(db)
    }
    do {
      _ = try await PersonalSyncEngine.invitationIsDuplicate(
        spaceID: space.id,
        rootRecordID: rootRecordID,
        database: database,
      )
      Issue.record("A soft-deleted metadata row must not be treated as an accepted-share retry")
    } catch PersonalSyncConfigurationError.sharedSpaceCollision {
    }

    try await database.write { db in
      try SpaceRecord.find(space.id).delete().execute(db)
      try #sql("""
        DELETE FROM sqlitedata_icloud.sqlitedata_icloud_metadata
        WHERE "recordPrimaryKey" = \(bind: space.id.uuidString.lowercased())
          AND "recordType" = 'spaceRecords'
        """)
      .execute(db)
    }

    do {
      _ = try await PersonalSyncEngine.invitationIsDuplicate(
        spaceID: space.id,
        rootRecordID: rootRecordID,
        database: database,
      )
      Issue.record("Rejoin must wait for private cleanup metadata to settle")
    } catch PersonalSyncConfigurationError.privateWorkspaceMigrationIncomplete {
    }

    try await database.write { db in
      let preferenceProbe = SpacePreferenceRecord(spaceId: space.id, sortOrder: 0)
      try SpacePreferenceRecord.find(space.id).delete().execute(db)
      try SyncMetadata.find(preferenceProbe.syncMetadataID).delete().execute(db)
    }

    let cleanedMetadataIsDuplicate = try await PersonalSyncEngine.invitationIsDuplicate(
      spaceID: space.id,
      rootRecordID: rootRecordID,
      database: database,
    )
    expectNoDifference(cleanedMetadataIsDuplicate, false)
  }

  @Test
  func `account reseed never resurrects a root with soft-deleted ownership metadata`() async throws {
    let database = try LensDatabase.makeTemporary()
    let store = SpaceStore(database: database)
    store.ensureDefaultSpace()
    let space = Space(name: "Pending deletion", sortOrder: 1)
    store.saveSpace(space)

    let manager = PersonalSyncManager(
      userDefaults: makeSharedSpaceSoftDeleteDefaults(),
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeSharedSpaceSoftDeleteSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)

    try await database.write { db in
      try LocalSpaceProvenanceRecord.find(space.id).delete().execute(db)
      try #sql("""
        UPDATE sqlitedata_icloud.sqlitedata_icloud_metadata
        SET "_isDeleted" = 1
        WHERE "recordPrimaryKey" = \(bind: space.id.uuidString.lowercased())
          AND "recordType" = 'spaceRecords'
        """)
      .execute(db)
    }

    try await PersonalSyncEngine.resetAccountMetadataAndReseed(
      database: database,
      syncEngine: syncEngine,
    )

    let result = try await database.read { db in
      try (
        SpaceRecord.find(Space.defaultID).fetchOne(db),
        SpaceRecord.find(space.id).fetchOne(db),
      )
    }
    #expect(result.0 != nil)
    #expect(result.1 == nil)
  }

  @Test
  func `shared persistence migration never seeds provenance from a soft-deleted owner row`() async throws {
    var configuration = Configuration()
    configuration.prepareDatabase { db in
      try db.attachMetadatabase(containerIdentifier: PersonalSyncEngine.containerIdentifier)
    }
    let database = try SQLiteData.defaultDatabase(
      path: sharedSpaceSoftDeleteDatabasePath(),
      configuration: configuration,
    )
    let migrator = LensDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false)
    try migrator.migrate(database, upTo: "Add Collections workspace tables")
    let space = Space(name: "Tombstoned owner", sortOrder: 1)

    try await database.write { db in
      try createSharedSpaceSoftDeleteMetadataTable(db: db)
      try SpaceRecord.insert { SpaceRecord(from: space) }.execute(db)
      try insertMetadata(
        spaceID: space.id,
        zoneName: PersonalSyncEngine.defaultZoneName,
        ownerName: CKCurrentUserDefaultName,
        isDeleted: true,
        db: db,
      )
    }

    try migrator.migrate(database)

    let provenance = try await database.read { db in
      try LocalSpaceProvenanceRecord.find(space.id).fetchOne(db)
    }
    #expect(provenance == nil)
  }

  @Test
  func `soft-deleted shared root metadata does not block disabling sync`() async throws {
    let database = try LensDatabase.makeTemporary()
    let store = SpaceStore(database: database)
    store.ensureDefaultSpace()
    let space = Space(id: UUID(-1), name: "Already left", sortOrder: 1)
    store.saveSpace(space)
    let defaults = makeSharedSpaceSoftDeleteDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeSharedSpaceSoftDeleteSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    try await database.write { db in
      try insertMetadata(
        spaceID: space.id,
        zoneName: "deleted-shared-zone",
        ownerName: "foreign-owner",
        isDeleted: true,
        db: db,
      )
    }

    await manager.setEnabled(false)

    #expect(!manager.isEnabled)
    #expect(!defaults.bool(forKey: "personalSpaceSyncEnabled"))
    #expect(manager.lastError == nil)
  }
}

private func createSharedSpaceSoftDeleteMetadataTable(db: Database) throws {
  try #sql("""
    CREATE TABLE sqlitedata_icloud.sqlitedata_icloud_metadata (
      "recordPrimaryKey" TEXT NOT NULL,
      "recordType" TEXT NOT NULL,
      "recordName" TEXT NOT NULL AS ("recordPrimaryKey" || ':' || "recordType"),
      "zoneName" TEXT NOT NULL,
      "ownerName" TEXT NOT NULL,
      "parentRecordPrimaryKey" TEXT,
      "parentRecordType" TEXT,
      "parentRecordName" TEXT AS ("parentRecordPrimaryKey" || ':' || "parentRecordType"),
      "lastKnownServerRecord" BLOB,
      "_lastKnownServerRecordAllFields" BLOB,
      "share" BLOB,
      "hasLastKnownServerRecord" INTEGER NOT NULL AS ("lastKnownServerRecord" IS NOT NULL),
      "isShared" INTEGER NOT NULL AS ("share" IS NOT NULL),
      "userModificationTime" INTEGER NOT NULL DEFAULT 0,
      "_isDeleted" INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY ("recordPrimaryKey", "recordType"),
      UNIQUE ("recordName")
    ) STRICT
    """)
  .execute(db)
}

private func insertMetadata(
  spaceID: UUID,
  zoneName: String,
  ownerName: String,
  isDeleted: Bool,
  db: Database,
) throws {
  try #sql("""
    INSERT OR REPLACE INTO sqlitedata_icloud.sqlitedata_icloud_metadata (
      "recordPrimaryKey", "recordType", "zoneName", "ownerName", "_isDeleted"
    ) VALUES (
      \(bind: spaceID.uuidString.lowercased()), 'spaceRecords',
      \(bind: zoneName), \(bind: ownerName), \(bind: isDeleted)
    )
    """)
  .execute(db)
}

private func sharedSpaceSoftDeleteDatabasePath() -> String {
  FileManager.default.temporaryDirectory
    .appendingPathComponent("Lens-SharedSpaceSoftDelete-\(UUID().uuidString).sqlite")
    .path
}

private func makeSharedSpaceSoftDeleteDefaults() -> UserDefaults {
  let suiteName = "Lens.SharedSpaceSoftDeleteTests.\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: suiteName)!
  defaults.removePersistentDomain(forName: suiteName)
  return defaults
}

@MainActor
private func makeSharedSpaceSoftDeleteSyncEngine(
  database: any DatabaseWriter,
  delegate: any SyncEngineDelegate,
) throws -> SyncEngine {
  try withDependencies {
    $0.context = .test
  } operation: {
    try PersonalSyncEngine.make(database: database, delegate: delegate)
  }
}
