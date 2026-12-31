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
import Synchronization
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct MutedHostPostSyncScrubTests {
  @Test
  func `sharing preparation failure reloads rows applied by the initial fetch`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let removedSpace = Space(name: "Revoked while preparing", sortOrder: 1)
    let defaultRules = [RewriteRule(name: "Default")]
    let removedRules = [RewriteRule(name: "Revoked shared secret")]
    persistence.saveSpace(removedSpace)
    try persistence.replaceRewriteRules(defaultRules, forSpace: Space.defaultID)
    try persistence.replaceRewriteRules(removedRules, forSpace: removedSpace.id)
    var removedSpaceAccess = SpaceAccess.editor
    let appState = try AppState(
      rewriteRules: removedRules,
      spaces: persistence.reloadSpaces(),
      activeSpaceId: removedSpace.id,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { $0 == removedSpace.id ? removedSpaceAccess : .personal },
        requestRefresh: { _ in },
      ),
    )
    let manager = PersonalSyncManager(
      userDefaults: mutedHostScrubUserDefaults(),
      accountStatusProvider: { .available },
      fetchChanges: { _ in
        try await database.write { db in
          try SpaceRecord.find(removedSpace.id).delete().execute(db)
        }
      },
      sendChanges: { _ in
        throw MutedHostPostSyncScrubTestError.cleanupFailure
      },
    )
    let syncEngine = try mutedHostScrubSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    var willSynchronizeCount = 0
    var didSynchronizeCount = 0
    manager.configureCallbacks(
      onWillSynchronize: { willSynchronizeCount += 1 },
      onDidSynchronize: {
        didSynchronizeCount += 1
        removedSpaceAccess = .unavailable
        appState.reloadWorkspaceAfterSync()
        appState.fallBackFromUnavailableActiveSpace()
      },
    )

    await #expect(throws: MutedHostPostSyncScrubTestError.self) {
      try await manager.prepareForSharing()
    }

    #expect(willSynchronizeCount == 1)
    #expect(didSynchronizeCount == 1)
    #expect(appState.activeSpaceId == Space.defaultID)
    expectNoDifference(appState.coordinator.rewriteEngine.rules, defaultRules)
    #expect(try await database.read { db in try SpaceRecord.find(removedSpace.id).fetchOne(db) } == nil)
  }

  @Test
  func `owned legacy muted host is deleted only after its private replacement is ready`() async throws {
    let database = try LensDatabase.makeTemporary()
    let manager = PersonalSyncManager(
      userDefaults: mutedHostScrubUserDefaults(),
      accountStatusProvider: { .available },
    )
    let syncEngine = try mutedHostScrubSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    let store = SpaceStore(database: database)
    store.ensureDefaultSpace()
    let space = Space(name: "Shared on an old Mac", sortOrder: 1)
    store.saveSpace(space)
    let privateRecord = MutedHostRecord(host: "API.Example.com", spaceId: space.id)
    let legacyRecord = LegacyMutedHostRecord(
      id: privateRecord.id,
      spaceId: space.id,
      host: "API.Example.com",
    )
    try await database.write { db in
      try LegacyMutedHostRecord.insert { legacyRecord }.execute(db)
    }

    let initialLegacyMetadata = try await database.read { db in
      try #require(try SyncMetadata.find(legacyRecord.syncMetadataID).fetchOne(db))
    }
    let legacyZoneID = CKRecordZone.ID(
      zoneName: "owned-shared-zone",
      ownerName: CKCurrentUserDefaultName,
    )
    let deleteRecorder = MutedHostServerDeleteRecorder()
    try await database.write { db in
      try #sql("""
        UPDATE sqlitedata_icloud.sqlitedata_icloud_metadata
        SET "zoneName" = \(bind: legacyZoneID.zoneName),
            "ownerName" = \(bind: legacyZoneID.ownerName)
        WHERE "recordPrimaryKey" = \(bind: legacyRecord.syncMetadataID.recordPrimaryKey)
          AND "recordType" = \(bind: legacyRecord.syncMetadataID.recordType)
        """)
      .execute(db)
      db.add(function: deleteRecorder.$didDelete)
    }

    #expect(try await PersonalSyncEngine.reconcilePrivateWorkspaceState(database: database))

    let pendingReplacement = try await database.read { db in
      try (
        LegacyMutedHostRecord.find(legacyRecord.id).fetchOne(db),
        MutedHostRecord.find(privateRecord.id).fetchOne(db),
        SyncMetadata.find(privateRecord.syncMetadataID).fetchOne(db),
        LegacyMutedHostCleanupRecord.fetchCount(db),
      )
    }
    #expect(pendingReplacement.0 == legacyRecord)
    #expect(pendingReplacement.1 == privateRecord)
    #expect(pendingReplacement.2?.ownerName == CKCurrentUserDefaultName)
    #expect(pendingReplacement.2?.zoneName == PersonalSyncEngine.defaultZoneName)
    #expect(pendingReplacement.2?.hasLastKnownServerRecord == false)
    #expect(pendingReplacement.3 == 0)
    #expect(deleteRecorder.snapshot().isEmpty)
    #expect(try await !PersonalSyncEngine.privateMutedHostsAreReady(database: database))

    let privateMetadata = try #require(pendingReplacement.2)
    let privateZoneID = CKRecordZone.ID(
      zoneName: PersonalSyncEngine.defaultZoneName,
      ownerName: CKCurrentUserDefaultName,
    )
    let privateServerRecord = CKRecord(
      recordType: MutedHostRecord.tableName,
      recordID: CKRecord.ID(
        recordName: privateMetadata.recordName,
        zoneID: privateZoneID,
      ),
    )
    let privateSystemFields = mutedHostSystemFields(for: privateServerRecord)

    try await database.write { db in
      try #sql("""
        UPDATE sqlitedata_icloud.sqlitedata_icloud_metadata
        SET "lastKnownServerRecord" = \(bind: privateSystemFields),
            "_lastKnownServerRecordAllFields" = \(bind: privateSystemFields)
        WHERE "recordPrimaryKey" = \(bind: privateRecord.syncMetadataID.recordPrimaryKey)
          AND "recordType" = \(bind: privateRecord.syncMetadataID.recordType)
        """)
      .execute(db)
    }

    #expect(try await PersonalSyncEngine.reconcilePrivateWorkspaceState(database: database))

    let migratedState = try await database.read { db in
      try (
        LegacyMutedHostRecord.find(legacyRecord.id).fetchOne(db),
        MutedHostRecord.find(privateRecord.id).fetchOne(db),
        LegacyMutedHostCleanupRecord.fetchAll(db),
      )
    }
    #expect(migratedState.0 == nil)
    #expect(migratedState.1 == privateRecord)
    expectNoDifference(
      migratedState.2,
      [
        LegacyMutedHostCleanupRecord(
          recordName: initialLegacyMetadata.recordName,
          zoneName: legacyZoneID.zoneName,
          ownerName: legacyZoneID.ownerName,
        )
      ],
    )
    expectNoDifference(deleteRecorder.snapshot(), [initialLegacyMetadata.recordName])
    #expect(try await !PersonalSyncEngine.privateMutedHostsAreReady(database: database))

    let probes = Mutex<[CKRecord.ID]>([])
    #expect(
      try await PersonalSyncEngine.reconcileLegacyMutedHostCleanup(
        database: database,
        recordExists: { recordID in
          probes.withLock { $0.append(recordID) }
          return true
        },
      )
    )
    expectNoDifference(
      probes.withLock { $0 },
      [CKRecord.ID(recordName: initialLegacyMetadata.recordName, zoneID: legacyZoneID)],
    )
    expectNoDifference(
      deleteRecorder.snapshot(),
      [initialLegacyMetadata.recordName, initialLegacyMetadata.recordName],
    )
    #expect(try await !PersonalSyncEngine.privateMutedHostsAreReady(database: database))

    #expect(
      try await !PersonalSyncEngine.reconcileLegacyMutedHostCleanup(
        database: database,
        recordExists: { _ in false },
      )
    )
    #expect(
      try await database.read { db in try LegacyMutedHostCleanupRecord.fetchCount(db) } == 0
    )
    #expect(try await PersonalSyncEngine.privateMutedHostsAreReady(database: database))
  }

  @Test
  func `foreign participant legacy muted host is ignored`() async throws {
    let database = try LensDatabase.makeTemporary()
    let manager = PersonalSyncManager(
      userDefaults: mutedHostScrubUserDefaults(),
      accountStatusProvider: { .available },
    )
    let syncEngine = try mutedHostScrubSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    let store = SpaceStore(database: database)
    store.ensureDefaultSpace()
    let space = Space(name: "Foreign legacy Space", sortOrder: 1)
    store.saveSpace(space)
    let privateRecord = MutedHostRecord(host: "private.example.com", spaceId: space.id)
    let legacyRecord = LegacyMutedHostRecord(
      id: privateRecord.id,
      spaceId: space.id,
      host: privateRecord.host,
    )
    try await database.write { db in
      try LegacyMutedHostRecord.insert { legacyRecord }.execute(db)
      try SyncMetadata.find(legacyRecord.syncMetadataID)
        .update {
          $0.zoneName = "participant-zone"
          $0.ownerName = "foreign-owner"
        }
        .execute(db)
    }

    _ = try await PersonalSyncEngine.reconcilePrivateWorkspaceState(database: database)

    let state = try await database.read { db in
      try (
        LegacyMutedHostRecord.find(legacyRecord.id).fetchOne(db),
        MutedHostRecord.find(privateRecord.id).fetchOne(db),
        LegacyMutedHostCleanupRecord.fetchCount(db),
      )
    }
    #expect(state.0 == legacyRecord)
    #expect(state.1 == nil)
    #expect(state.2 == 0)
    #expect(try await PersonalSyncEngine.privateMutedHostsAreReady(database: database))
  }

  @Test
  func `background reconciliation retains orphaned private rows until an explicit reconciliation`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let staleSpaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000290"))
    let stalePreference = SpacePreferenceRecord(spaceId: staleSpaceID, sortOrder: 1)
    let staleMutedHost = MutedHostRecord(host: "orphan.example.com", spaceId: staleSpaceID)
    try await database.write { db in
      try SpacePreferenceRecord.insert { stalePreference }.execute(db)
      try MutedHostRecord.insert { staleMutedHost }.execute(db)
    }

    #expect(
      try await !PersonalSyncEngine.reconcilePrivateWorkspaceState(
        database: database,
        removeOrphanedPrivateRows: false,
      )
    )
    let retainedRows = try await database.read { db in
      try (
        SpacePreferenceRecord.find(stalePreference.id).fetchOne(db),
        MutedHostRecord.find(staleMutedHost.id).fetchOne(db),
      )
    }
    #expect(retainedRows.0 == stalePreference)
    #expect(retainedRows.1 == staleMutedHost)
    #expect(
      try await PersonalSyncEngine.privateMutedHostsAreReady(
        database: database,
        allowOrphanedPrivateRows: true,
      )
    )

    #expect(try await PersonalSyncEngine.reconcilePrivateWorkspaceState(database: database))
    let removedRows = try await database.read { db in
      try (
        SpacePreferenceRecord.find(stalePreference.id).fetchOne(db),
        MutedHostRecord.find(staleMutedHost.id).fetchOne(db),
      )
    }
    #expect(removedRows.0 == nil)
    #expect(removedRows.1 == nil)
    #expect(try await PersonalSyncEngine.privateMutedHostsAreReady(database: database))
  }

  @Test
  func `background reconciliation preserves an orphaned Space preference slot`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let visibleSpaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000200"))
    let orphanedSpaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000300"))
    let visibleSpace = Space(id: visibleSpaceID, name: "Visible Personal", sortOrder: 2)
    let orphanedSpace = Space(id: orphanedSpaceID, name: "Temporarily Missing Shared", sortOrder: 1)
    try await database.write { db in
      try SpaceRecord.insert { SpaceRecord(from: visibleSpace) }.execute(db)
      try SpacePreferenceRecord.insert {
        SpacePreferenceRecord(spaceId: orphanedSpaceID, sortOrder: 1)
      }
      .execute(db)
      try SpacePreferenceRecord.insert {
        SpacePreferenceRecord(spaceId: visibleSpaceID, sortOrder: 2)
      }
      .execute(db)
    }

    #expect(
      try await !PersonalSyncEngine.reconcilePrivateWorkspaceState(
        database: database,
        removeOrphanedPrivateRows: false,
      )
    )
    appState.reloadWorkspaceAfterSync()
    let retainedPreferences = try await database.read { db in
      try SpacePreferenceRecord.order { ($0.sortOrder, $0.id) }.fetchAll(db)
    }
    expectNoDifference(
      retainedPreferences,
      [
        SpacePreferenceRecord(spaceId: Space.defaultID, sortOrder: 0),
        SpacePreferenceRecord(spaceId: orphanedSpaceID, sortOrder: 1),
        SpacePreferenceRecord(spaceId: visibleSpaceID, sortOrder: 2),
      ],
    )
    expectNoDifference(appState.spaces.map(\.id), [Space.defaultID, visibleSpaceID])

    try await database.write { db in
      try SpaceRecord.insert { SpaceRecord(from: orphanedSpace) }.execute(db)
    }
    appState.reloadWorkspaceAfterSync()
    expectNoDifference(
      appState.spaces.map(\.id),
      [Space.defaultID, orphanedSpaceID, visibleSpaceID],
    )
  }

  @Test
  func `automatic sync completion reconciles private workspace once without recursion`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let staleSpaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000291"))
    let defaults = mutedHostScrubUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    let syncDate = Date(timeIntervalSinceReferenceDate: 291)
    let managerBox = PersonalSyncManagerWeakBox()
    var sendChangesCount = 0
    var fetchChangesCount = 0
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      now: { syncDate },
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in },
      fetchChanges: { _ in
        fetchChangesCount += 1
      },
      sendChanges: { _ in
        sendChangesCount += 1
        managerBox.value?.handleSyncActivityTransition(to: true)
        managerBox.value?.handleSyncActivityTransition(to: false)
      },
    )
    managerBox.value = manager
    let syncEngine = try mutedHostScrubSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    let refreshedAccountStatus = await manager.refreshAccountStatus()
    #expect(refreshedAccountStatus)

    try await database.write { db in
      try SpacePreferenceRecord.insert {
        SpacePreferenceRecord(spaceId: staleSpaceID, sortOrder: 1)
      }
      .execute(db)
    }
    var willSynchronizeCount = 0
    var didSynchronizeCount = 0
    manager.configureCallbacks(
      onWillSynchronize: { willSynchronizeCount += 1 },
      onDidSynchronize: { didSynchronizeCount += 1 },
    )

    manager.handleSyncActivityTransition(to: true)
    manager.handleSyncActivityTransition(to: false)
    await manager.waitForBackgroundReconciliation()

    let reconciledPreferences = try await database.read { db in
      try (
        SpacePreferenceRecord.find(staleSpaceID).fetchOne(db),
        SpacePreferenceRecord.find(Space.defaultID).fetchOne(db),
      )
    }
    #expect(reconciledPreferences.0 != nil)
    #expect(reconciledPreferences.1 != nil)
    #expect(sendChangesCount == 0)
    #expect(fetchChangesCount == 0)
    #expect(willSynchronizeCount == 1)
    #expect(didSynchronizeCount == 1)
    #expect(manager.lastSyncActivityDate == syncDate)
    #expect(manager.lastError == nil)
  }

  @Test
  func `automatic sync cleanup failure still reloads applied rows`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let staleSpaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000292"))
    let defaults = mutedHostScrubUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    var sendChangesCount = 0
    var fetchChangesCount = 0
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      now: { Date(timeIntervalSinceReferenceDate: 292) },
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in },
      fetchChanges: { _ in
        fetchChangesCount += 1
      },
      sendChanges: { _ in
        sendChangesCount += 1
        throw MutedHostPostSyncScrubTestError.cleanupFailure
      },
    )
    let syncEngine = try mutedHostScrubSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    let refreshedAccountStatus = await manager.refreshAccountStatus()
    #expect(refreshedAccountStatus)

    try await database.write { db in
      try SpacePreferenceRecord.find(Space.defaultID).delete().execute(db)
      try SpacePreferenceRecord.insert {
        SpacePreferenceRecord(spaceId: staleSpaceID, sortOrder: 1)
      }
      .execute(db)
    }
    var willSynchronizeCount = 0
    var didSynchronizeCount = 0
    manager.configureCallbacks(
      onWillSynchronize: { willSynchronizeCount += 1 },
      onDidSynchronize: { didSynchronizeCount += 1 },
    )

    manager.handleSyncActivityTransition(to: true)
    manager.handleSyncActivityTransition(to: false)
    await manager.waitForBackgroundReconciliation()

    let reconciledPreferences = try await database.read { db in
      try (
        SpacePreferenceRecord.find(staleSpaceID).fetchOne(db),
        SpacePreferenceRecord.find(Space.defaultID).fetchOne(db),
      )
    }
    #expect(reconciledPreferences.0 != nil)
    #expect(reconciledPreferences.1 != nil)
    #expect(sendChangesCount == 1)
    #expect(fetchChangesCount == 0)
    #expect(willSynchronizeCount == 1)
    #expect(didSynchronizeCount == 1)
    #expect(manager.lastSyncActivityDate == nil)
    expectNoDifference(
      manager.lastError,
      MutedHostPostSyncScrubTestError.cleanupFailure.localizedDescription,
    )
  }

  @Test
  func `cleanup failure still reloads changes applied by the initial sync`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let removedSpace = Space(name: "Revoked while syncing", sortOrder: 1)
    let mutedHost = MutedHostRecord(host: "api.example.com", spaceId: removedSpace.id)
    persistence.saveSpace(removedSpace)
    persistence.saveMutedHosts([mutedHost.host], forSpace: removedSpace.id)

    let manager = PersonalSyncManager(
      userDefaults: mutedHostScrubUserDefaults(),
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in
        try await database.write { db in
          try SpaceRecord.find(removedSpace.id).delete().execute(db)
        }
      },
      sendChanges: { _ in
        throw MutedHostPostSyncScrubTestError.cleanupFailure
      },
    )
    let syncEngine = try mutedHostScrubSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    var didSynchronizeCount = 0
    manager.configureCallbacks(
      onWillSynchronize: {
      },
      onDidSynchronize: { didSynchronizeCount += 1 },
    )

    await manager.setEnabled(true)

    let removedRows = try await database.read { db in
      try (
        SpaceRecord.find(removedSpace.id).fetchOne(db),
        SpacePreferenceRecord.find(removedSpace.id).fetchOne(db),
        MutedHostRecord.find(mutedHost.id).fetchOne(db),
      )
    }
    #expect(removedRows.0 == nil)
    #expect(removedRows.1 == nil)
    #expect(removedRows.2 == nil)
    #expect(didSynchronizeCount == 1)
    expectNoDifference(
      manager.lastError,
      MutedHostPostSyncScrubTestError.cleanupFailure.localizedDescription,
    )
  }
}

private enum MutedHostPostSyncScrubTestError: Error {
  case cleanupFailure
}

@MainActor
private final class PersonalSyncManagerWeakBox {
  weak var value: PersonalSyncManager?
}

private func mutedHostScrubUserDefaults() -> UserDefaults {
  let suiteName = "Lens.MutedHostPostSyncScrubTests.\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: suiteName)!
  defaults.removePersistentDomain(forName: suiteName)
  return defaults
}

@MainActor
private func mutedHostScrubSyncEngine(
  database: any DatabaseWriter,
  delegate: any SyncEngineDelegate,
) throws -> SyncEngine {
  try withDependencies {
    $0.context = .test
  } operation: {
    try PersonalSyncEngine.make(database: database, delegate: delegate)
  }
}

private func mutedHostSystemFields(for record: CKRecord) -> Data {
  let archiver = NSKeyedArchiver(requiringSecureCoding: true)
  record.encodeSystemFields(with: archiver)
  return archiver.encodedData
}

private final class MutedHostServerDeleteRecorder: Sendable {
  private let recordNames: Mutex<[String]> = .init([])

  @DatabaseFunction(
    "sqlitedata_icloud_didDelete",
    as: ((String, CKRecord?.SystemFieldsRepresentation, CKShare?.SystemFieldsRepresentation) -> Void).self,
  )
  func didDelete(recordName: String, record: CKRecord?, share: CKShare?) {
    _ = record
    _ = share
    recordNames.withLock { $0.append(recordName) }
  }

  func snapshot() -> [String] {
    recordNames.withLock { $0 }
  }
}
