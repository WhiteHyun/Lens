import CloudKit
import CustomDump
import Dependencies
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import LensSync
import SpaceAccessClient
import SQLiteData
import StructuredQueries
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct SharedSpacePersistenceTests {
  @Test
  func `legacy muted host lookup uses the zone owner's database`() {
    let recordName = "legacy-muted-host"
    let ownerRecordID = CKRecord.ID(
      recordName: recordName,
      zoneID: CKRecordZone.ID(
        zoneName: "owner-zone",
        ownerName: CKCurrentUserDefaultName,
      ),
    )
    let participantRecordID = CKRecord.ID(
      recordName: recordName,
      zoneID: CKRecordZone.ID(
        zoneName: "participant-zone",
        ownerName: "foreign-owner",
      ),
    )

    #expect(PersonalSyncEngine.legacyMutedHostDatabaseScope(for: ownerRecordID) == .private)
    #expect(PersonalSyncEngine.legacyMutedHostDatabaseScope(for: participantRecordID) == .shared)
  }

  @Test
  func `migration treats an attached metadatabase without sync metadata as local`() async throws {
    var configuration = Configuration()
    configuration.prepareDatabase { db in
      try db.attachMetadatabase(containerIdentifier: PersonalSyncEngine.containerIdentifier)
    }
    let database = try SQLiteData.defaultDatabase(
      path: sharedSpaceMigrationDatabasePath(),
      configuration: configuration,
    )
    let migrator = LensDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false)
    try migrator.migrate(database, upTo: "Add Collections workspace tables")
    let space = Space(name: "Unsigned local", sortOrder: 1)
    try await database.write { db in
      try SpaceRecord.insert { SpaceRecord(from: space) }.execute(db)
    }

    try migrator.migrate(database)

    let provenance = try await database.read { db in
      try LocalSpaceProvenanceRecord.find(space.id).fetchOne(db)
    }
    #expect(provenance?.id == space.id)
  }

  @Test
  func `migration preserves the legacy table and copies owned muted hosts privately`() async throws {
    var configuration = Configuration()
    configuration.prepareDatabase { db in
      try db.attachMetadatabase(containerIdentifier: PersonalSyncEngine.containerIdentifier)
    }
    let database = try SQLiteData.defaultDatabase(
      path: sharedSpaceMigrationDatabasePath(),
      configuration: configuration,
    )
    let migrator = LensDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false)
    try migrator.migrate(database, upTo: "Add Collections workspace tables")
    let space = Space(name: "Migrated", sortOrder: 1)
    let legacyRecord = LegacyMutedHostRecord(
      id: UUID(),
      spaceId: space.id,
      host: "API.Example.com.",
    )
    try await database.write { db in
      try SpaceRecord.insert { SpaceRecord(from: space) }.execute(db)
      try LegacyMutedHostRecord.insert { legacyRecord }.execute(db)
    }
    let legacySchema = try await database.read { db in
      try #sql(
        "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'mutedHostRecords'",
        as: String.self,
      )
      .fetchOne(db)
    }

    try migrator.migrate(database)

    let privateRecord = MutedHostRecord(host: legacyRecord.host, spaceId: space.id)
    let migratedState = try await database.read { db in
      try (
        LegacyMutedHostRecord.find(legacyRecord.id).fetchOne(db),
        MutedHostRecord.find(privateRecord.id).fetchOne(db),
        #sql(
          "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'mutedHostRecords'",
          as: String.self,
        ).fetchOne(db),
        #sql(
          "SELECT COUNT(*) FROM pragma_foreign_key_list('mutedHostRecords')",
          as: Int.self,
        ).fetchOne(db),
        #sql(
          "SELECT COUNT(*) FROM pragma_foreign_key_list('privateMutedHostRecords')",
          as: Int.self,
        ).fetchOne(db),
        #sql("SELECT COUNT(*) FROM pragma_foreign_key_check", as: Int.self).fetchOne(db),
      )
    }
    #expect(migratedState.0 == legacyRecord)
    #expect(migratedState.1 == privateRecord)
    #expect(migratedState.2 == legacySchema)
    #expect(migratedState.3 == 1)
    #expect(migratedState.4 == 0)
    #expect(migratedState.5 == 0)

    try await database.write { db in
      try SpaceRecord.find(space.id).delete().execute(db)
    }
    let postDeleteState = try await database.read { db in
      try (
        LegacyMutedHostRecord.find(legacyRecord.id).fetchOne(db),
        MutedHostRecord.find(privateRecord.id).fetchOne(db),
      )
    }
    #expect(postDeleteState.0 == nil)
    #expect(postDeleteState.1?.spaceId == space.id)

    #expect(try await PersonalSyncEngine.reconcilePrivateWorkspaceState(database: database))
    #expect(try await database.read { db in
      try MutedHostRecord.find(privateRecord.id).fetchOne(db)
    } == nil)
  }

  @Test
  func `space order and local provenance stay outside shared roots`() async throws {
    let database = try LensDatabase.makeTemporary()
    let store = SpaceStore(database: database)
    store.ensureDefaultSpace()
    var first = Space(name: "First", sortOrder: 1)
    var second = Space(name: "Second", sortOrder: 2)
    store.saveSpace(first)
    store.saveSpace(second)

    first.sortOrder = 2
    second.sortOrder = 1
    store.saveSpace(first)
    store.saveSpace(second)
    let firstID = first.id
    let secondID = second.id

    let state = try await database.read { db in
      try (
        SpaceRecord.find(firstID).select(\.sortOrder).fetchOne(db),
        SpaceRecord.find(secondID).select(\.sortOrder).fetchOne(db),
        SpacePreferenceRecord.order { ($0.sortOrder, $0.id) }.fetchAll(db),
        LocalSpaceProvenanceRecord.order(by: \.id).fetchAll(db),
      )
    }

    #expect(state.0 == 1)
    #expect(state.1 == 2)
    expectNoDifference(state.2.map(\.spaceId), [Space.defaultID, second.id, first.id])
    expectNoDifference(state.3.map(\.id), [first.id, second.id].sorted { $0.uuidString < $1.uuidString })
    expectNoDifference(store.loadSpaces().map(\.id), [Space.defaultID, second.id, first.id])
  }

  @Test
  func `invitation waits for stale private placement cleanup`() async throws {
    let database = try LensDatabase.makeTemporary()
    let manager = PersonalSyncManager(
      userDefaults: sharedSpaceUserDefaults(),
      accountStatusProvider: { .available },
    )
    let syncEngine = try sharedSpaceTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    await manager.setEnabled(true)
    let incomingSpaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000229"))
    let rootRecordID = CKRecord.ID(
      recordName: "\(incomingSpaceID.uuidString.lowercased()):spaceRecords",
      zoneID: CKRecordZone.ID(zoneName: "shared-zone", ownerName: "foreign-owner"),
    )
    try await database.write { db in
      try SpacePreferenceRecord.insert {
        SpacePreferenceRecord(spaceId: incomingSpaceID, sortOrder: 1)
      }
      .execute(db)
    }

    do {
      _ = try await PersonalSyncEngine.invitationIsDuplicate(
        spaceID: incomingSpaceID,
        rootRecordID: rootRecordID,
        database: database,
      )
      Issue.record("Invitation should wait for private placement cleanup")
    } catch PersonalSyncConfigurationError.privateWorkspaceMigrationIncomplete {
    }

    #expect(try await PersonalSyncEngine.reconcilePrivateWorkspaceState(database: database))
    try await syncEngine.sendChanges()
    try await syncEngine.fetchChanges()

    #expect(try await !PersonalSyncEngine.invitationIsDuplicate(
      spaceID: incomingSpaceID,
      rootRecordID: rootRecordID,
      database: database,
    ))
  }

  @Test
  func `remote participant root removal drops shared payloads, preserves sessions, and defers private cleanup`() async throws {
    let database = try LensDatabase.makeTemporary()
    let store = SpaceStore(database: database)
    store.ensureDefaultSpace()
    let space = Space(name: "Remote", sortOrder: 1)
    store.saveSpace(space)
    let persistence = PersistenceManager(database: database)
    persistence.saveBreakpointRules([BreakpointRule(name: "Shared payload")], forSpace: space.id)
    let capture = CaptureRunRecord(spaceId: space.id, name: "Local session")
    try persistence.captureStore.saveRun(capture)
    let mutedHost = MutedHostRecord(host: "API.Example.com", spaceId: space.id)
    try await database.write { db in
      try LocalSpaceProvenanceRecord.find(space.id).delete().execute(db)
      try MutedHostRecord.insert { mutedHost }.execute(db)
      try SpaceRecord.find(space.id).delete().execute(db)
    }

    let beforeReconciliation = try await database.read { db in
      try (
        BreakpointRuleRecord.where { $0.spaceId.eq(space.id) }.fetchAll(db),
        CaptureRunRecord.find(capture.id).fetchOne(db),
        MutedHostRecord.find(mutedHost.id).fetchOne(db),
        SpacePreferenceRecord.find(space.id).fetchOne(db),
        LocalSpaceProvenanceRecord.find(space.id).fetchOne(db),
      )
    }
    #expect(beforeReconciliation.0.isEmpty)
    #expect(beforeReconciliation.1?.spaceId == Space.defaultID)
    #expect(beforeReconciliation.2?.spaceId == space.id)
    #expect(beforeReconciliation.3 != nil)
    #expect(beforeReconciliation.4 == nil)

    #expect(try await PersonalSyncEngine.reconcilePrivateWorkspaceState(database: database))
    let afterReconciliation = try await database.read { db in
      try (
        MutedHostRecord.find(mutedHost.id).fetchOne(db),
        SpacePreferenceRecord.find(space.id).fetchOne(db),
        CaptureRunRecord.find(capture.id).fetchOne(db),
      )
    }
    #expect(afterReconciliation.0 == nil)
    #expect(afterReconciliation.1 == nil)
    #expect(afterReconciliation.2?.spaceId == Space.defaultID)
  }

  @Test
  func `viewer can persist private muted hosts`() async throws {
    let database = try LensDatabase.makeTemporary()
    let manager = PersonalSyncManager(
      userDefaults: sharedSpaceUserDefaults(),
      accountStatusProvider: { .available },
    )
    let syncEngine = try sharedSpaceTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    let store = SpaceStore(database: database)
    store.ensureDefaultSpace()
    let space = Space(name: "Viewer", sortOrder: 1)
    store.saveSpace(space)
    let zoneID = CKRecordZone.ID(zoneName: "viewer-zone", ownerName: "foreign-owner")
    let rootRecord = CKRecord(
      recordType: SpaceRecord.tableName,
      recordID: CKRecord.ID(
        recordName: "\(space.id.uuidString.lowercased()):\(SpaceRecord.tableName)",
        zoneID: zoneID,
      ),
    )
    let share = CKShare(rootRecord: rootRecord)
    share.publicPermission = .none
    share.currentUserParticipant?.permission = .readOnly
    try await database.write { db in
      try SyncMetadata.find(SpaceRecord(from: space).syncMetadataID)
        .update {
          $0.zoneName = zoneID.zoneName
          $0.ownerName = zoneID.ownerName
          $0.share = #bind(share)
        }
        .execute(db)
    }

    let ruleStore = RuleStore(database: database)
    ruleStore.saveMutedHosts(["API.Example.com"], forSpace: space.id)

    #expect(ruleStore.loadMutedHosts(forSpace: space.id) == ["api.example.com"])
    let mutedHostMetadata = try await database.read { db in
      let record = try #require(
        try MutedHostRecord.where { $0.spaceId.eq(space.id) }.fetchOne(db)
      )
      return try SyncMetadata.find(record.syncMetadataID).fetchOne(db)
    }
    #expect(mutedHostMetadata?.zoneName == PersonalSyncEngine.defaultZoneName)
    #expect(mutedHostMetadata?.ownerName == CKCurrentUserDefaultName)
    #expect(mutedHostMetadata?.parentRecordID == nil)
  }

  @Test
  func `viewer metadata mutation is rejected inside the write transaction`() async throws {
    let database = try LensDatabase.makeTemporary()
    let manager = PersonalSyncManager(
      userDefaults: sharedSpaceUserDefaults(),
      accountStatusProvider: { .available },
    )
    let syncEngine = try sharedSpaceTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    let store = SpaceStore(database: database)
    store.ensureDefaultSpace()
    let space = Space(name: "Server", sortOrder: 1)
    store.saveSpace(space)
    let zoneID = CKRecordZone.ID(zoneName: "viewer-zone", ownerName: "foreign-owner")
    let rootRecord = CKRecord(
      recordType: SpaceRecord.tableName,
      recordID: CKRecord.ID(
        recordName: "\(space.id.uuidString.lowercased()):\(SpaceRecord.tableName)",
        zoneID: zoneID,
      ),
    )
    let share = CKShare(rootRecord: rootRecord)
    share.publicPermission = .none
    share.currentUserParticipant?.permission = .readOnly
    try await database.write { db in
      try SyncMetadata.find(SpaceRecord(from: space).syncMetadataID)
        .update {
          $0.zoneName = zoneID.zoneName
          $0.ownerName = zoneID.ownerName
          $0.share = #bind(share)
        }
        .execute(db)
    }
    var proposed = space
    proposed.name = "Stale local edit"

    let error = #expect(throws: SpacePersistenceError.self) {
      try store.saveSpaceMetadata(proposed)
    }

    #expect(error == .workspaceReadOnly)
    #expect(store.loadSpaces().first { $0.id == space.id }?.name == "Server")
  }

  @Test
  func `a write iCloud refused is still known as read-only after the core sent it`() throws {
    let refusal = DatabaseError(resultCode: .SQLITE_CONSTRAINT_TRIGGER, message: SyncEngine.writePermissionError)
    let sent = try JSONEncoder().encode(StoreFailure(refusal))
    let received = try JSONDecoder().decode(StoreFailure.self, from: sent).error

    #expect(received as? SpacePersistenceError == .workspaceReadOnly)
    #expect(SpacePersistenceError.isReadOnlyRefusal(refusal))
    #expect(CollectionWrites.failure(received) == CollectionWrites.failure(refusal))
    #expect(!SpacePersistenceError.isReadOnlyRefusal(DatabaseError(message: "disk full")))
  }

  @Test
  func `account reseed excludes participant hierarchy and only restores capture binding`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let owned = Space(name: "Owned", sortOrder: 1)
    let participant = Space(name: "Participant", sortOrder: 2, isShared: false)
    persistence.saveSpace(owned)
    persistence.saveSpace(participant)
    persistence.saveBreakpointRules([BreakpointRule(name: "Foreign rule")], forSpace: participant.id)
    persistence.saveMutedHosts(["private.example.com"], forSpace: participant.id)
    let collection = SavedRequestCollection(
      id: UUID(),
      spaceId: participant.id,
      name: "Credentials",
      sortOrder: 0,
      createdAtTimeInterval: 129,
    )
    let request = SavedRequest(
      id: UUID(),
      collectionId: collection.id,
      name: "Credentialed request",
      method: "GET",
      urlString: "https://private.example.com",
      headersData: Data("Authorization: secret".utf8),
      bodyData: nil,
      sortOrder: 0,
      createdAtTimeInterval: 129,
    )
    let ownedCapture = CaptureRunRecord(spaceId: owned.id, name: "Owned capture")
    let participantCapture = CaptureRunRecord(spaceId: participant.id, name: "Participant capture")
    try await database.write { db in
      try SavedRequestCollection.insert { collection }.execute(db)
      try SavedRequest.insert { request }.execute(db)
      try CaptureRunRecord.insert { [ownedCapture, participantCapture] }.execute(db)
    }

    let manager = PersonalSyncManager(
      userDefaults: sharedSpaceUserDefaults(),
      accountStatusProvider: { .available },
    )
    let syncEngine = try sharedSpaceTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    await manager.setEnabled(true)
    try await database.write { db in
      try LocalSpaceProvenanceRecord.find(participant.id).delete().execute(db)
      try #sql("""
        UPDATE sqlitedata_icloud.sqlitedata_icloud_metadata
        SET "ownerName" = 'foreign-owner', "zoneName" = 'foreign-zone'
        WHERE "recordPrimaryKey" = \(bind: participant.id.uuidString.lowercased())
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
        SpaceRecord.find(owned.id).fetchOne(db),
        SpaceRecord.find(participant.id).fetchOne(db),
        SavedRequest.find(request.id).fetchOne(db),
        BreakpointRuleRecord.where { $0.spaceId.eq(participant.id) }.fetchCount(db),
        MutedHostRecord.where { $0.spaceId.eq(participant.id) }.fetchCount(db),
        CaptureRunRecord.find(ownedCapture.id).select(\.spaceId).fetchOne(db),
        CaptureRunRecord.find(participantCapture.id).select(\.spaceId).fetchOne(db),
      )
    }
    #expect(result.0 != nil)
    #expect(result.1 == nil)
    #expect(result.2 == nil)
    #expect(result.3 == 0)
    #expect(result.4 == 0)
    #expect(result.5 == owned.id)
    #expect(result.6 == Space.defaultID)
  }

  @Test
  func `sharing readiness completes only after private muted host upload`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let space = Space(name: "Share", sortOrder: 1)
    persistence.saveSpace(space)
    persistence.saveMutedHosts(["API.Example.com"], forSpace: space.id)

    let manager = PersonalSyncManager(
      userDefaults: sharedSpaceUserDefaults(),
      accountStatusProvider: { .available },
    )
    let syncEngine = try sharedSpaceTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)

    try await manager.prepareForSharing()

    let state = try await database.read { db in
      try (
        WorkspaceSharingMigrationRecord.find(WorkspaceSharingMigrationRecord.singletonID).fetchOne(db),
        MutedHostRecord.fetchAll(db),
        SyncMetadata.where { $0.recordType.eq("workspaceSharingMigrationRecords") }.fetchCount(db),
      )
    }
    #expect(state.0?.version == WorkspaceSharingMigrationRecord.currentVersion)
    #expect(state.0?.stateRawValue == "complete")
    #expect(state.2 == 0)
    #expect(try await PersonalSyncEngine.privateMutedHostsAreReady(database: database))
    #expect(state.1.allSatisfy { $0.spaceId == space.id })
  }
}

private func sharedSpaceUserDefaults() -> UserDefaults {
  let suiteName = "Lens.SharedSpacePersistenceTests.\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: suiteName)!
  defaults.removePersistentDomain(forName: suiteName)
  return defaults
}

private func sharedSpaceMigrationDatabasePath() -> String {
  FileManager.default.temporaryDirectory
    .appendingPathComponent("Lens-SharedSpaceMigration-\(UUID().uuidString).sqlite")
    .path
}

@MainActor
private func sharedSpaceTestSyncEngine(
  database: any DatabaseWriter,
  delegate: any SyncEngineDelegate,
) throws -> SyncEngine {
  try withDependencies {
    $0.context = .test
  } operation: {
    try PersonalSyncEngine.make(database: database, delegate: delegate)
  }
}
