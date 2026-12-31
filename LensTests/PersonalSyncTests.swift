import CloudKit
import CustomDump
import Dependencies
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import SpaceAccessClient
import SQLiteData
import StructuredQueries
import Testing
@testable import Lens
@testable import LensSync
@testable import ProxyEngine

@MainActor
struct PersonalSyncMigrationTests {
  @Test
  func `legacy workspace migration preserves data and creates sync boundaries`() async throws {
    let database = try SQLiteData.defaultDatabase(path: temporaryDatabasePath())
    let migrator = LensDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false)
    try migrator.migrate(database, upTo: "Add modified response columns for PS-118")

    let spaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000128"))
    let mapLocalRuleID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000001128"))
    let captureRunID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000002128"))
    let legacyMutedHostID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000003128"))
    let transactionID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000004128"))
    let defaultSpaceRecord = SpaceRecord(from: .makeDefault())
    let spaceRecord = SpaceRecord(from: Space(
      id: spaceID,
      name: "Synced",
      sortOrder: 1,
      createdAt: Date(timeIntervalSinceReferenceDate: 128),
    ))
    let captureRunRecord = CaptureRunRecord(id: captureRunID, spaceId: spaceID, name: "Local capture")
    let headersData = try JSONEncoder().encode([["Content-Type", "application/json"]])

    try await database.write { db in
      try SpaceRecord.insert { [defaultSpaceRecord, spaceRecord] }.execute(db)
      try #sql("""
        INSERT INTO "mapLocalRuleRecords" (
          "id", "spaceId", "isEnabled", "name", "matchPattern", "matchMethod",
          "matchModeRawValue", "responseSourceRawValue", "localPath", "responseBody",
          "responseContentType", "statusCode", "responseHeadersData", "sortOrder"
        ) VALUES (
          \(bind: mapLocalRuleID), \(bind: spaceID), 1, 'Local fixture', '*', NULL,
          'glob', 'localFile', '/tmp/fixture.json', 'legacy body', NULL, 200, \(bind: headersData), 0
        )
        """)
      .execute(db)
      try #sql("""
        INSERT INTO "mutedHostRecords" ("id", "spaceId", "host")
        VALUES (\(bind: legacyMutedHostID), \(bind: spaceID), 'API.Example.com.')
        """)
      .execute(db)
      try CaptureRunRecord.insert { captureRunRecord }.execute(db)
      try #sql("""
        INSERT INTO "httpTransactionRecords" (
          "id", "captureRunId", "sequenceNumber", "method", "urlString", "host",
          "requestHeadersData", "requestSize", "contentTypeRawValue", "connectionStateRawValue",
          "isHTTPS", "startTimeInterval", "isWebSocket", "webSocketMessageCount"
        ) VALUES (
          \(bind: transactionID), \(bind: captureRunID), 1, 'GET', 'https://api.example.com',
          'api.example.com', \(bind: Data()), 0, 'other', 'complete', 1, 128, 0, 0
        )
        """)
      .execute(db)
    }

    try migrator.migrate(database)

    let persistence = PersistenceManager(database: database)
    let mapLocalRules = persistence.loadMapLocalRules(forSpace: spaceID)
    let mutedHosts = persistence.loadMutedHosts(forSpace: spaceID)
    let schema = try await database.read { db in
      let mapLocalColumns = try #sql(
        "SELECT name FROM pragma_table_info('mapLocalRuleRecords')",
        as: String.self,
      )
      .fetchAll(db)
      let mapLocalColumnTypes = try #sql(
        "SELECT name, type FROM pragma_table_info('mapLocalRuleRecords')",
        as: (String, String).self,
      )
      .fetchAll(db)
      let mapLocalParents = try #sql(
        "SELECT \"table\" FROM pragma_foreign_key_list('mapLocalRuleRecords')",
        as: String.self,
      )
      .fetchAll(db)
      let captureParents = try #sql(
        "SELECT \"table\" FROM pragma_foreign_key_list('captureRunRecords')",
        as: String.self,
      )
      .fetchAll(db)
      let mutedHostID = try MutedHostRecord.select(\.id).fetchOne(db)
      return (mapLocalColumns, mapLocalColumnTypes, mapLocalParents, captureParents, mutedHostID)
    }

    expectNoDifference(mapLocalRules.map(\.localPath), ["/tmp/fixture.json"])
    expectNoDifference(mapLocalRules.map(\.responseBody), ["legacy body"])
    expectNoDifference(mutedHosts, ["api.example.com"])
    #expect(!schema.0.contains("localPath"))
    #expect(Dictionary(uniqueKeysWithValues: schema.1)["responseBodyData"] == "BLOB")
    expectNoDifference(schema.2, ["spaceRecords"])
    expectNoDifference(schema.3, ["spaceRecords"])
    #expect(schema.4 == MutedHostRecord.stableID(spaceId: spaceID, host: "api.example.com"))

    try await database.write { db in
      try SpaceRecord.find(spaceID).delete().execute(db)
    }
    let deletionResult = try await database.read { db in
      try (
        CaptureRunRecord.find(captureRunID).select(\.spaceId).fetchOne(db),
        HttpTransactionRecord.find(transactionID).fetchOne(db),
        MapLocalRuleRecord.find(mapLocalRuleID).fetchOne(db),
        MapLocalFileBindingRecord.find(mapLocalRuleID).fetchOne(db),
      )
    }
    #expect(deletionResult.0 == Space.defaultID)
    #expect(deletionResult.1?.captureRunId == captureRunID)
    #expect(deletionResult.2 == nil)
    #expect(deletionResult.3 == nil)
  }
}

@MainActor
struct PersonalSyncManagerTests {
  @Test
  func `enabling sync promotes only portable workspace tables`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    persistence.saveSpaceTheme(Data("theme".utf8), forSpace: Space.defaultID)
    persistence.saveBreakpointRules([
      BreakpointRule(name: "Pause", matchPattern: "*/checkout")
    ], forSpace: Space.defaultID)
    persistence.saveMapLocalRules([
      MapLocalRule(name: "Fixture", matchPattern: "*", localPath: "/tmp/fixture.json")
    ], forSpace: Space.defaultID)
    persistence.saveRewriteRules([
      RewriteRule(name: "Header", matchPattern: "*/api/*")
    ], forSpace: Space.defaultID)
    persistence.saveMutedHosts(["API.Example.com"], forSpace: Space.defaultID)
    let folderID = UUID()
    try persistence.createRuleFolder(id: folderID, name: "Checkout", parentFolderID: nil, inSpace: Space.defaultID)
    let collection = SavedRequestCollection(
      id: UUID(),
      spaceId: Space.defaultID,
      name: "Health checks",
      sortOrder: 0,
      createdAtTimeInterval: 128,
    )
    let savedRequest = SavedRequest(
      id: UUID(),
      collectionId: collection.id,
      name: "Status",
      method: "GET",
      urlString: "https://api.example.com/status",
      headersData: Data(),
      bodyData: nil,
      sortOrder: 0,
      createdAtTimeInterval: 128,
    )
    let captureRun = CaptureRunRecord(name: "Local capture")
    try await database.write { db in
      try SavedRequestCollection.insert { collection }.execute(db)
      try SavedRequest.insert { savedRequest }.execute(db)
      try CaptureRunRecord.insert { captureRun }.execute(db)
    }

    let defaults = makeUserDefaults()
    let syncDate = Date(timeIntervalSinceReferenceDate: 128)
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      now: { syncDate },
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(
      syncEngine: syncEngine,
      reseedLocalData: { engine in
        try await PersonalSyncEngine.resetAccountMetadataAndReseed(
          database: database,
          syncEngine: engine,
        )
      },
    )

    await manager.setEnabled(true)

    let recordTypes = try await database.write { db in
      try SyncMetadata.select(\.recordType).fetchAll(db)
    }
    expectNoDifference(
      Set(recordTypes),
      [
        "spaceRecords",
        "spaceThemeRecords",
        "savedRequestCollections",
        "savedRequests",
        "breakpointRuleRecords",
        "mapLocalRuleRecords",
        "rewriteRuleRecords",
        "ruleFolderRecords",
        "spacePreferenceRecords",
        "privateMutedHostRecords",
      ],
    )
    #expect(!recordTypes.contains("captureRunRecords"))
    #expect(!recordTypes.contains("mapLocalFileBindingRecords"))
    #expect(!recordTypes.contains("ruleDeviceRecords"))
    #expect(manager.isEnabled)
    #expect(manager.isRunning)
    #expect(manager.lastSyncActivityDate == syncDate)
  }

  @Test
  func `account sign out immediately purges participant workspace data`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let participant = Space(name: "Participant", sortOrder: 1)
    persistence.saveSpace(participant)
    let collection = SavedRequestCollection(
      id: UUID(),
      spaceId: participant.id,
      name: "Credentials",
      sortOrder: 0,
      createdAtTimeInterval: 129,
    )
    let request = try SavedRequest(
      id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000398")),
      collectionId: collection.id,
      name: "Authenticated",
      method: "GET",
      urlString: "https://private.example.com",
      headersData: Data("Authorization: secret".utf8),
      bodyData: nil,
      sortOrder: 0,
      createdAtTimeInterval: 129,
    )
    let captureRun = CaptureRunRecord(spaceId: participant.id, name: "Preserved")
    try await database.write { db in
      try SavedRequestCollection.insert { collection }.execute(db)
      try SavedRequest.insert { request }.execute(db)
      try CaptureRunRecord.insert { captureRun }.execute(db)
    }

    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(
      syncEngine: syncEngine,
      database: database,
      reseedLocalData: { engine in
        try await PersonalSyncEngine.resetAccountMetadataAndReseed(
          database: database,
          syncEngine: engine,
        )
      },
    )
    await manager.prepare()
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
    var didReloadWorkspace = false
    manager.configureCallbacks(
      onWillSynchronize: {
      },
      onDidSynchronize: { didReloadWorkspace = true },
    )

    await manager.syncEngine(
      syncEngine,
      accountChanged: .signOut(previousUser: CKRecord.ID(recordName: "previous-user")),
    )
    await manager.waitForAccountChangeCleanup()

    let localRows = try await database.read { db in
      try (
        SpaceRecord.find(Space.defaultID).fetchOne(db),
        SpaceRecord.find(participant.id).fetchOne(db),
        SavedRequest.find(request.id).fetchOne(db),
        CaptureRunRecord.find(captureRun.id).select(\.spaceId).fetchOne(db),
      )
    }
    #expect(!manager.isEnabled)
    #expect(!manager.isRunning)
    #expect(manager.accountChangeNotice == .signedOut)
    #expect(!defaults.bool(forKey: "personalSpaceSyncRequiresAccountReseed"))
    #expect(didReloadWorkspace)
    #expect(localRows.0 != nil)
    #expect(localRows.1 == nil)
    #expect(localRows.2 == nil)
    #expect(localRows.3 == Space.defaultID)
  }

  @Test
  func `failed account cleanup falls back from an unavailable shared workspace before deletion`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let shared = Space(name: "Partially cleared", sortOrder: 1)
    let defaultRules = [RewriteRule(name: "Default")]
    let sharedRules = [RewriteRule(name: "Shared secret")]
    persistence.saveSpace(shared)
    try persistence.replaceRewriteRules(defaultRules, forSpace: Space.defaultID)
    try persistence.replaceRewriteRules(sharedRules, forSpace: shared.id)

    var sharedAccess = SpaceAccess.editor
    let appState = try AppState(
      rewriteRules: sharedRules,
      spaces: persistence.reloadSpaces(),
      activeSpaceId: shared.id,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { $0 == shared.id ? sharedAccess : .personal },
        requestRefresh: { _ in },
      ),
    )
    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(
      syncEngine: syncEngine,
      database: database,
      reseedLocalData: { _ in
        throw PersonalSyncTestError.injectedFailure
      },
    )
    var didReloadCount = 0
    manager.configureCallbacks(
      onWillSynchronize: {
      },
      onDidSynchronize: {
        didReloadCount += 1
        sharedAccess = .unavailable
        appState.reloadWorkspaceAfterSync()
        appState.fallBackFromUnavailableActiveSpace()
      },
    )

    await manager.syncEngine(
      syncEngine,
      accountChanged: .signOut(previousUser: CKRecord.ID(recordName: "previous-user")),
    )
    await manager.waitForAccountChangeCleanup()

    #expect(didReloadCount == 2)
    #expect(try await database.read { db in try SpaceRecord.find(shared.id).fetchOne(db) } != nil)
    #expect(appState.activeSpaceId == Space.defaultID)
    expectNoDifference(appState.coordinator.rewriteEngine.rules, defaultRules)
    #expect(manager.lastError == PersonalSyncTestError.injectedFailure.localizedDescription)
    #expect(defaults.bool(forKey: "personalSpaceSyncRequiresAccountReseed"))
    #expect(manager.accountChangeNotice == .signedOut)
  }

  @Test
  func `successive account events fall back immediately and finish the latest cleanup epoch`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let shared = Space(name: "Deferred account cleanup", sortOrder: 1)
    let defaultRules = [RewriteRule(name: "Default")]
    let sharedRules = [RewriteRule(name: "Shared")]
    persistence.saveSpace(shared)
    try persistence.replaceRewriteRules(defaultRules, forSpace: Space.defaultID)
    try persistence.replaceRewriteRules(sharedRules, forSpace: shared.id)
    var sharedAccess = SpaceAccess.editor
    let appState = try AppState(
      rewriteRules: sharedRules,
      spaces: persistence.reloadSpaces(),
      activeSpaceId: shared.id,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { $0 == shared.id ? sharedAccess : .personal },
        requestRefresh: { _ in },
      ),
    )
    let deferredCleanup = DeferredSyncChanges(immediateCallCount: 0)
    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(
      syncEngine: syncEngine,
      database: database,
      reseedLocalData: { _ in try await deferredCleanup.run() },
    )
    var didReloadCount = 0
    manager.configureCallbacks(
      onWillSynchronize: {
      },
      onDidSynchronize: {
        didReloadCount += 1
        sharedAccess = .unavailable
        appState.reloadWorkspaceAfterSync()
        appState.fallBackFromUnavailableActiveSpace()
      },
    )

    await manager.syncEngine(
      syncEngine,
      accountChanged: .signOut(previousUser: CKRecord.ID(recordName: "first-user")),
    )
    await deferredCleanup.waitUntilCallCount(1)

    #expect(appState.activeSpaceId == Space.defaultID)
    expectNoDifference(appState.coordinator.rewriteEngine.rules, defaultRules)
    #expect(didReloadCount == 1)

    await manager.syncEngine(
      syncEngine,
      accountChanged: .switchAccounts(
        previousUser: CKRecord.ID(recordName: "first-user"),
        currentUser: CKRecord.ID(recordName: "second-user"),
      ),
    )
    await deferredCleanup.resumeCall(1)
    await deferredCleanup.waitUntilCallCount(2)
    #expect(defaults.bool(forKey: "personalSpaceSyncRequiresAccountReseed"))

    await deferredCleanup.resumeCall(2)
    await manager.waitForAccountChangeCleanup()

    #expect(!defaults.bool(forKey: "personalSpaceSyncRequiresAccountReseed"))
    #expect(manager.accountChangeNotice == .switchedAccounts)
    #expect(didReloadCount == 4)
  }

  @Test
  func `account sign in restarts enabled sync outside the delegate callback`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine)

    await manager.syncEngine(
      syncEngine,
      accountChanged: .signIn(currentUser: CKRecord.ID(recordName: "current-user")),
    )

    for _ in 0 ..< 100 where !manager.isRunning {
      await Task.yield()
    }
    #expect(manager.isEnabled)
    #expect(manager.isRunning)
  }

  @Test
  func `account sign in supersedes an older in-flight account status result`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    let accountStatus = QueuedAccountStatus()
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { await accountStatus.value() },
      synchronizeChanges: { _ in },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)

    let refreshTask = Task { await manager.refreshAccountStatus() }
    await accountStatus.waitUntilRequestCount(1)
    #expect(manager.accountStatus == .checking)

    await manager.syncEngine(
      syncEngine,
      accountChanged: .signIn(currentUser: CKRecord.ID(recordName: "current-user")),
    )
    await accountStatus.resumeRequest(1, with: .noAccount)

    #expect(await !refreshTask.value)
    #expect(manager.accountStatus == .available)
    #expect(manager.canUseSynchronizedSpaces)
  }

  @Test
  func `engine sign in during account reseed does not enqueue a second reseed`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncRequiresAccountReseed")
    var reseedCount = 0
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(
      syncEngine: syncEngine,
      database: database,
      reseedLocalData: { engine in
        reseedCount += 1
        await manager.syncEngine(
          engine,
          accountChanged: .signIn(currentUser: CKRecord.ID(recordName: "recreated-engine-user")),
        )
      },
    )

    await manager.prepare()
    await manager.waitForAccountChangeCleanup()

    #expect(reseedCount == 1)
    #expect(!defaults.bool(forKey: "personalSpaceSyncRequiresAccountReseed"))
    #expect(manager.accountStatus == .available)
  }

  @Test
  func `disabled sync leaves local persistence behavior unchanged`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()

    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { .noAccount },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine)
    await manager.prepare()

    let space = Space(name: "Local only", sortOrder: 1)
    persistence.saveSpace(space)
    persistence.saveMutedHosts(["API.Example.com"], forSpace: space.id)

    #expect(!manager.isEnabled)
    #expect(!manager.isRunning)
    #expect(manager.accountStatus == .noAccount)
    expectNoDifference(persistence.loadSpaces().map(\.id), [Space.defaultID, space.id])
    expectNoDifference(persistence.loadMutedHosts(forSpace: space.id), ["api.example.com"])
    let trackedRecordTypes = try await database.write { db in
      try Set(
        #sql(
          "SELECT recordType FROM sqlitedata_icloud.sqlitedata_icloud_metadata",
          as: String.self,
        )
        .fetchAll(db)
      )
    }
    #expect(trackedRecordTypes.contains("spaceRecords"))
    #expect(trackedRecordTypes.contains("privateMutedHostRecords"))
  }

  @Test
  func `cold launch resumes pending account recovery while sync is disabled`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let defaults = makeUserDefaults()
    defaults.set(false, forKey: "personalSpaceSyncEnabled")
    defaults.set(true, forKey: "personalSpaceSyncRequiresAccountReseed")
    defaults.set("signedOut", forKey: "personalSpaceSyncAccountChangeNotice")
    var reseedCount = 0
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .noAccount },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(
      syncEngine: syncEngine,
      database: database,
      reseedLocalData: { engine in
        reseedCount += 1
        try await PersonalSyncEngine.resetAccountMetadataAndReseed(
          database: database,
          syncEngine: engine,
        )
      },
    )

    await manager.prepare()

    #expect(!manager.isEnabled)
    #expect(reseedCount == 1)
    #expect(manager.accountStatus == .noAccount)
    #expect(manager.accountChangeNotice == .signedOut)
    #expect(!defaults.bool(forKey: "personalSpaceSyncRequiresAccountReseed"))
    #expect(!manager.isRunning)
    #expect(manager.lastError == nil)
  }

  @Test
  func `invitation action accepts only pending private participants`() throws {
    #expect(try PersonalSyncEngine.invitationAction(
      participantStatus: .pending,
      participantRole: .privateUser,
      participantPermission: .readWrite,
      publicPermission: .none,
      isDuplicate: false,
    ) == .accept)
    #expect(try PersonalSyncEngine.invitationAction(
      participantStatus: .pending,
      participantRole: .privateUser,
      participantPermission: .readOnly,
      publicPermission: .none,
      isDuplicate: true,
    ) == .fetchOnly)
    #expect(try PersonalSyncEngine.invitationAction(
      participantStatus: .accepted,
      participantRole: .privateUser,
      participantPermission: .readOnly,
      publicPermission: .none,
      isDuplicate: false,
    ) == .fetchOnly)
    #expect(throws: PersonalSyncConfigurationError.self) {
      try PersonalSyncEngine.invitationAction(
        participantStatus: .pending,
        participantRole: .privateUser,
        participantPermission: .readOnly,
        publicPermission: .readOnly,
        isDuplicate: false,
      )
    }
    #expect(throws: PersonalSyncConfigurationError.self) {
      try PersonalSyncEngine.invitationAction(
        participantStatus: .removed,
        participantRole: .privateUser,
        participantPermission: .readOnly,
        publicPermission: .none,
        isDuplicate: false,
      )
    }
  }

  @Test
  func `invitation preflight flushes pending server work even without local reconciliation changes`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    _ = try await PersonalSyncEngine.reconcilePrivateWorkspaceState(database: database)
    var fullSyncCount = 0
    var followUpSendCount = 0
    var followUpFetchCount = 0
    var didReloadCount = 0
    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in fullSyncCount += 1 },
      fetchChanges: { _ in followUpFetchCount += 1 },
      sendChanges: { _ in followUpSendCount += 1 },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    manager.configureCallbacks(
      onWillSynchronize: {
      },
      onDidSynchronize: { didReloadCount += 1 },
    )

    try await manager.synchronizeBeforeAcceptingShare()

    #expect(fullSyncCount == 1)
    #expect(followUpSendCount == 0)
    #expect(followUpFetchCount == 0)
    #expect(didReloadCount == 1)
    #expect(manager.lastError == nil)
  }

  @Test
  func `invitation preflight failure reloads applied rows and stops before acceptance`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    var followUpSendCount = 0
    var didReloadCount = 0
    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in throw PersonalSyncTestError.injectedFailure },
      sendChanges: { _ in followUpSendCount += 1 },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    manager.configureCallbacks(
      onWillSynchronize: {
      },
      onDidSynchronize: { didReloadCount += 1 },
    )

    await #expect(throws: PersonalSyncTestError.self) {
      try await manager.synchronizeBeforeAcceptingShare()
    }

    #expect(followUpSendCount == 0)
    #expect(didReloadCount == 1)
    #expect(manager.lastError == PersonalSyncTestError.injectedFailure.localizedDescription)
  }

  @Test
  func `manual sync reports failure instead of confirming a shared mutation`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in throw PersonalSyncTestError.injectedFailure },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    await manager.refreshAccountStatus()

    let didSynchronize = await manager.syncNow()

    #expect(!didSynchronize)
    #expect(manager.lastError == PersonalSyncTestError.injectedFailure.localizedDescription)
  }

  @Test
  func `invitation preflight reconciles rows introduced by its final fetch to a fixed point`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    _ = try await PersonalSyncEngine.reconcilePrivateWorkspaceState(database: database)
    let firstOrphanID = UUID()
    let secondOrphanID = UUID()
    try await database.write { db in
      try SpacePreferenceRecord.insert {
        SpacePreferenceRecord(spaceId: firstOrphanID, sortOrder: 1)
      }
      .execute(db)
    }
    var sendCount = 0
    var fetchCount = 0
    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in },
      fetchChanges: { _ in
        fetchCount += 1
        guard fetchCount == 1 else { return }
        try await database.write { db in
          try SpacePreferenceRecord.insert {
            SpacePreferenceRecord(spaceId: secondOrphanID, sortOrder: 2)
          }
          .execute(db)
        }
      },
      sendChanges: { _ in sendCount += 1 },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)

    try await manager.synchronizeBeforeAcceptingShare()

    let remainingOrphans = try await database.read { db in
      try SpacePreferenceRecord.fetchAll(db).count {
        $0.spaceId == firstOrphanID || $0.spaceId == secondOrphanID
      }
    }
    #expect(remainingOrphans == 0)
    #expect(sendCount == 2)
    #expect(fetchCount == 2)
  }

  @Test
  func `explicit invitation preflight suppresses overlapping background reconciliation`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    _ = try await PersonalSyncEngine.reconcilePrivateWorkspaceState(database: database)
    let deferredSync = DeferredSyncChanges(immediateCallCount: 0)
    var didReloadCount = 0
    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in try await deferredSync.run() },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    manager.configureCallbacks(
      onWillSynchronize: {
      },
      onDidSynchronize: { didReloadCount += 1 },
    )

    let preflight = Task {
      try await manager.synchronizeBeforeAcceptingShare()
    }
    await deferredSync.waitUntilCallCount(1)

    manager.handleSyncActivityTransition(to: true)
    manager.handleSyncActivityTransition(to: false)
    await manager.waitForBackgroundReconciliation()
    #expect(didReloadCount == 0)

    await deferredSync.resumeCall(1)
    try await preflight.value

    #expect(didReloadCount == 1)
  }

  @Test
  func `account change invalidates an in flight invitation preflight without clearing its notice`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    _ = try await PersonalSyncEngine.reconcilePrivateWorkspaceState(database: database)
    let deferredSync = DeferredSyncChanges(immediateCallCount: 0)
    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in try await deferredSync.run() },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(
      syncEngine: syncEngine,
      database: database,
      reseedLocalData: { _ in },
    )

    let preflight = Task {
      try await manager.synchronizeBeforeAcceptingShare()
    }
    await deferredSync.waitUntilCallCount(1)
    await manager.syncEngine(
      syncEngine,
      accountChanged: .signOut(previousUser: CKRecord.ID(recordName: "previous-user")),
    )
    await deferredSync.resumeCall(1)

    await #expect(throws: PersonalSyncConfigurationError.self) {
      try await preflight.value
    }
    await manager.waitForAccountChangeCleanup()

    #expect(!manager.isEnabled)
    #expect(manager.lastSyncActivityDate == nil)
    #expect(manager.accountChangeNotice == .signedOut)
  }

  @Test
  func `rapid enable then disable cannot restart sync`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let accountStatus = DeferredAccountStatus()
    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { await accountStatus.value() },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine)

    let enableTask = Task { await manager.setEnabled(true) }
    await accountStatus.waitUntilRequested()
    await manager.setEnabled(false)
    await accountStatus.resume(with: .available)
    await enableTask.value

    #expect(!manager.isEnabled)
    #expect(!manager.isRunning)
  }

  @Test
  func `disabling during account reseed cannot restart sync`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncRequiresAccountReseed")
    let deferredReseed = DeferredReseed()
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(
      syncEngine: syncEngine,
      reseedLocalData: { _ in try await deferredReseed.run() },
    )

    let enableTask = Task { await manager.setEnabled(true) }
    await deferredReseed.waitUntilRequested()
    await manager.setEnabled(false)
    await deferredReseed.resume()
    await enableTask.value

    #expect(!manager.isEnabled)
    #expect(!manager.isRunning)
  }

  @Test
  func `manual sync retries a failed account reseed before syncing`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncRequiresAccountReseed")
    var reseedAttempts = 0
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(
      syncEngine: syncEngine,
      reseedLocalData: { _ in
        reseedAttempts += 1
        if reseedAttempts == 1 {
          throw PersonalSyncTestError.injectedFailure
        }
      },
    )

    await manager.setEnabled(true)
    #expect(reseedAttempts == 1)
    #expect(manager.isEnabled)
    #expect(!manager.isRunning)

    await manager.syncNow()

    #expect(reseedAttempts == 2)
    #expect(manager.isRunning)
    #expect(!defaults.bool(forKey: "personalSpaceSyncRequiresAccountReseed"))
  }

  @Test
  func `successful sync reloads while account status refresh is checking`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let accountStatus = QueuedAccountStatus(immediateValues: [.available])
    let syncChanges = DeferredSyncChanges(immediateCallCount: 1)
    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { await accountStatus.value() },
      synchronizeChanges: { _ in try await syncChanges.run() },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine)
    await manager.setEnabled(true)
    var didSynchronizeCount = 0
    manager.configureCallbacks(
      onWillSynchronize: {
      },
      onDidSynchronize: { didSynchronizeCount += 1 },
    )

    let syncTask = Task { await manager.syncNow() }
    await syncChanges.waitUntilCallCount(2)
    let refreshTask = Task { await manager.refreshAccountStatus() }
    await accountStatus.waitUntilRequestCount(2)
    #expect(manager.accountStatus == .checking)
    #expect(manager.canUseSynchronizedSpaces)

    await syncChanges.resumeCall(2)
    _ = await syncTask.value

    #expect(didSynchronizeCount == 1)
    await accountStatus.resumeRequest(2, with: .available)
    _ = await refreshTask.value
  }

  @Test
  func `manual sync remains available during a previously confirmed account check`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let accountStatus = QueuedAccountStatus(immediateValues: [.available])
    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    var syncCount = 0
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { await accountStatus.value() },
      synchronizeChanges: { _ in syncCount += 1 },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    await manager.prepare()
    let refreshTask = Task { await manager.refreshAccountStatus() }
    await accountStatus.waitUntilRequestCount(2)

    let didSynchronize = await manager.syncNow()

    #expect(manager.accountStatus == .checking)
    #expect(manager.canUseSynchronizedSpaces)
    #expect(didSynchronize)
    #expect(syncCount == 2)
    await accountStatus.resumeRequest(2, with: .available)
    _ = await refreshTask.value
  }

  @Test
  func `prepare retries when its account refresh is superseded`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    let accountStatus = QueuedAccountStatus()
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { await accountStatus.value() },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine)

    let prepareTask = Task { await manager.prepare() }
    await accountStatus.waitUntilRequestCount(1)
    let refreshTask = Task { await manager.refreshAccountStatus() }
    await accountStatus.waitUntilRequestCount(2)

    await accountStatus.resumeRequest(1, with: .available)
    await accountStatus.waitUntilRequestCount(3)
    await accountStatus.resumeRequest(2, with: .available)
    _ = await refreshTask.value
    await accountStatus.resumeRequest(3, with: .available)
    await prepareTask.value

    #expect(manager.accountStatus == .available)
    #expect(manager.isRunning)
  }

  @Test
  func `account switch reseeds workspace while preserving device local data`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let space = Space(name: "Preserved", sortOrder: 1)
    let mapLocalRule = MapLocalRule(
      name: "Fixture",
      matchPattern: "*",
      localPath: "/tmp/preserved.json",
    )
    persistence.saveSpace(space)
    persistence.saveSpaceTheme(Data("theme".utf8), forSpace: space.id)
    persistence.saveMapLocalRules([mapLocalRule], forSpace: space.id)
    persistence.saveMutedHosts(["API.Example.com"], forSpace: space.id)
    let folderID = UUID()
    try persistence.createRuleFolder(id: folderID, name: "Preserved folder", parentFolderID: nil, inSpace: space.id)
    try persistence.moveRuleTreeItem(.rule(mapLocalRule.id), toFolder: folderID, at: 0, inSpace: space.id)
    let collection = SavedRequestCollection(
      id: UUID(),
      spaceId: space.id,
      name: "Preserved collection",
      sortOrder: 0,
      createdAtTimeInterval: 128,
    )
    let savedRequest = SavedRequest(
      id: UUID(),
      collectionId: collection.id,
      name: "Preserved request",
      method: "POST",
      urlString: "https://api.example.com/preserved",
      headersData: Data("headers".utf8),
      bodyData: Data([0x00, 0xFF]),
      sortOrder: 0,
      createdAtTimeInterval: 129,
    )
    let captureRun = CaptureRunRecord(spaceId: space.id, name: "Local capture")
    try await database.write { db in
      try SavedRequestCollection.insert { collection }.execute(db)
      try SavedRequest.insert { savedRequest }.execute(db)
      try CaptureRunRecord.insert { captureRun }.execute(db)
    }
    let environment = RequestEnvironmentRecord(id: UUID(), spaceId: space.id, name: "Dev")
    let sharedVariable = RequestVariableRecord(
      id: UUID(),
      spaceId: space.id,
      name: "baseURL",
      value: "https://api.example.com",
      isSecret: false,
      updatedAtTimeInterval: 130,
    )
    let environmentVariable = RequestVariableRecord(
      id: UUID(),
      spaceId: space.id,
      name: "baseURL",
      value: "https://dev.example.com",
      isSecret: false,
      updatedAtTimeInterval: 131,
      environmentId: environment.id,
    )
    let uncheckedRows = UncheckedRows(
      parameters: [UncheckedRows.Pair(position: 0, text: "page=1")],
      headers: [UncheckedRows.Header(position: 1, name: "X-Debug", value: "1")],
    )
    try await database.write { db in
      try RequestEnvironmentRecord.insert { environment }.execute(db)
      try RequestEnvironmentStore.select(environment.id, inSpace: space.id, db: db)
      try RequestEnvironmentStore.setAsks(true, id: environment.id, inSpace: space.id, db: db)
      try RequestVariableRecord.insert { sharedVariable }.execute(db)
      try RequestVariableRecord.insert { environmentVariable }.execute(db)
      try RequestAuthStore.setAuth(.bearer(token: "{{token}}"), forCollection: collection.id, db: db)
      try RequestAuthStore.setAuth(RequestAuth.none, forRequest: savedRequest.id, db: db)
      try RequestUncheckedStore.setRows(uncheckedRows, forRequest: savedRequest.id, db: db)
    }

    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    var reseedCount = 0
    manager.attach(
      syncEngine: syncEngine,
      reseedLocalData: { engine in
        reseedCount += 1
        try await PersonalSyncEngine.resetAccountMetadataAndReseed(
          database: database,
          syncEngine: engine,
        )
      },
    )
    await manager.prepare()

    await manager.syncEngine(
      syncEngine,
      accountChanged: .switchAccounts(
        previousUser: CKRecord.ID(recordName: "previous-user"),
        currentUser: CKRecord.ID(recordName: "current-user"),
      ),
    )
    #expect(!manager.isEnabled)
    #expect(manager.accountChangeNotice == .switchedAccounts)

    await manager.setEnabled(true)

    let localData = try await database.read { db in
      try (
        SpaceRecord.find(space.id).fetchOne(db),
        SavedRequestCollection.find(collection.id).fetchOne(db),
        SavedRequest.find(savedRequest.id).fetchOne(db),
        MapLocalFileBindingRecord.find(mapLocalRule.id).fetchOne(db),
        CaptureRunRecord.find(captureRun.id).fetchOne(db),
      )
    }
    #expect(reseedCount == 1)
    #expect(manager.isEnabled)
    #expect(manager.accountChangeNotice == nil)
    #expect(!defaults.bool(forKey: "personalSpaceSyncRequiresAccountReseed"))
    #expect(localData.0?.name == "Preserved")
    #expect(localData.1 == collection)
    #expect(localData.2 == savedRequest)
    #expect(localData.3?.localPath == "/tmp/preserved.json")
    #expect(localData.4?.spaceId == space.id)
    expectNoDifference(persistence.loadMutedHosts(forSpace: space.id), ["api.example.com"])
    let tree = try persistence.loadRuleTree(forSpace: space.id)
    #expect(tree.folder(folderID)?.name == "Preserved folder")
    #expect(tree.items(in: folderID) == [.rule(mapLocalRule.id)])
    let environments = try await database.read { db in
      try (
        RequestEnvironmentStore.environments(inSpace: space.id, db: db),
        RequestEnvironmentStore.selected(inSpace: space.id, db: db),
        RequestEnvironmentStore.asks(environment, db: db),
        RequestVariableStore.allVariables(inSpace: space.id, db: db).sorted { $0.value < $1.value },
      )
    }
    #expect(environments.0 == [environment])
    #expect(environments.1 == environment.id)
    #expect(environments.2)
    #expect(environments.3 == [sharedVariable, environmentVariable])
    let auths = try await database.read { db in
      try (
        RequestAuthStore.auth(forCollection: collection.id, db: db),
        RequestAuthStore.auth(forRequest: savedRequest.id, db: db),
      )
    }
    #expect(auths.0 == .bearer(token: "{{token}}"))
    #expect(auths.1 == RequestAuth.none)
    let unchecked = try await database.read { db in
      try RequestUncheckedStore.rows(forRequest: savedRequest.id, db: db)
    }
    expectNoDifference(unchecked, uncheckedRows)
  }

  @Test
  func `legacy durable snapshot fails closed without positive provenance`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let space = try Space(
      id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000115")),
      name: "Legacy snapshot",
      sortOrder: 1,
      createdAt: Date(timeIntervalSinceReferenceDate: 115),
    )
    let legacySnapshot = LegacyWorkspaceSnapshotFixture(
      spaces: [SpaceRecord(from: .makeDefault()), SpaceRecord(from: space)],
      themes: [],
      breakpointRules: [],
      mapLocalRules: [],
      mapLocalFileBindings: [],
      rewriteRules: [],
      mutedHosts: [],
      captureRuns: [],
    )
    let snapshotRecord = try PersonalSyncEngine.PersonalSyncReseedSnapshotRecord(
      id: 1,
      snapshotData: JSONEncoder().encode(legacySnapshot),
    )
    try await database.write { db in
      try PersonalSyncEngine.PersonalSyncReseedSnapshotRecord.insert { snapshotRecord }.execute(db)
    }

    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    try await PersonalSyncEngine.resetAccountMetadataAndReseed(
      database: database,
      syncEngine: syncEngine,
    )

    let recovered = try await database.read { db in
      try (
        SpaceRecord.find(space.id).fetchOne(db),
        SavedRequestCollection.fetchCount(db),
        SavedRequest.fetchCount(db),
        PersonalSyncEngine.PersonalSyncReseedSnapshotRecord.fetchCount(db),
      )
    }
    #expect(recovered.0 == nil)
    #expect(recovered.1 == 0)
    #expect(recovered.2 == 0)
    #expect(recovered.3 == 0)
  }

  @Test
  func `failed account reseed keeps a durable snapshot for retry`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let spaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000228"))
    let space = Space(
      id: spaceID,
      name: "Retry preserved",
      sortOrder: 1,
      createdAt: Date(timeIntervalSinceReferenceDate: 228),
    )
    let mapLocalRule = MapLocalRule(
      name: "Retry fixture",
      matchPattern: "*",
      localPath: "/tmp/retry-preserved.json",
    )
    let captureRun = CaptureRunRecord(spaceId: space.id, name: "Retry capture")
    persistence.saveSpace(space)
    persistence.saveMapLocalRules([mapLocalRule], forSpace: space.id)
    try await database.write { db in
      try CaptureRunRecord.insert { captureRun }.execute(db)
    }

    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    try await database.write { db in
      try #sql("""
        CREATE TRIGGER "fail_personal_sync_reseed_restore"
        BEFORE INSERT ON "spaceRecords"
        WHEN NEW."id" = '00000000-0000-0000-0000-000000000228'
        BEGIN
          SELECT RAISE(ABORT, 'Injected reseed restore failure');
        END
        """)
      .execute(db)
    }

    var didFail = false
    do {
      try await PersonalSyncEngine.resetAccountMetadataAndReseed(
        database: database,
        syncEngine: syncEngine,
      )
    } catch {
      didFail = true
    }
    #expect(didFail)
    let failedState = try await database.read { db in
      try (
        SpaceRecord.find(space.id).fetchOne(db),
        CaptureRunRecord.find(captureRun.id).select(\.spaceId).fetchOne(db),
        #sql(
          #"SELECT COUNT(*) FROM "personalSyncReseedSnapshotRecords""#,
          as: Int.self,
        )
        .fetchOne(db),
      )
    }
    #expect(failedState.0 == nil)
    #expect(failedState.1 == Space.defaultID)
    #expect(failedState.2 == 1)

    try await database.write { db in
      try #sql(#"DROP TRIGGER "fail_personal_sync_reseed_restore""#).execute(db)
    }
    try await PersonalSyncEngine.resetAccountMetadataAndReseed(
      database: database,
      syncEngine: syncEngine,
    )

    let restoredState = try await database.read { db in
      try (
        SpaceRecord.find(space.id).fetchOne(db),
        MapLocalFileBindingRecord.find(mapLocalRule.id).fetchOne(db),
        CaptureRunRecord.find(captureRun.id).fetchOne(db),
        #sql(
          #"SELECT COUNT(*) FROM "personalSyncReseedSnapshotRecords""#,
          as: Int.self,
        )
        .fetchOne(db),
      )
    }
    #expect(restoredState.0?.name == "Retry preserved")
    #expect(restoredState.1?.localPath == "/tmp/retry-preserved.json")
    #expect(restoredState.2?.spaceId == space.id)
    #expect(restoredState.3 == 0)
  }

  @Test
  func `account reseed cannot succeed while excluded credentials remain on disk`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let participant = Space(name: "Foreign participant", sortOrder: 1)
    let collection = SavedRequestCollection(
      id: UUID(),
      spaceId: participant.id,
      name: "Secrets",
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    let request = try SavedRequest(
      id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000398")),
      collectionId: collection.id,
      name: "Credential",
      method: "GET",
      urlString: "https://private.example.com",
      headersData: Data("Authorization: secret".utf8),
      bodyData: nil,
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    persistence.saveSpace(participant)
    try await database.write { db in
      try SavedRequestCollection.insert { collection }.execute(db)
      try SavedRequest.insert { request }.execute(db)
    }

    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncEnabled")
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    await manager.prepare()
    try await database.write { db in
      try LocalSpaceProvenanceRecord.find(participant.id).delete().execute(db)
      try #sql("""
        UPDATE sqlitedata_icloud.sqlitedata_icloud_metadata
        SET "ownerName" = 'foreign-owner', "zoneName" = 'foreign-zone'
        WHERE "recordPrimaryKey" = \(bind: participant.id.uuidString.lowercased())
          AND "recordType" = 'spaceRecords'
        """)
      .execute(db)
      try #sql("""
        CREATE TRIGGER "fail_excluded_saved_request_delete"
        BEFORE DELETE ON "savedRequests"
        WHEN OLD."id" = '00000000-0000-0000-0000-000000000398'
        BEGIN
          SELECT RAISE(ABORT, 'Injected excluded credential delete failure');
        END
        """)
      .execute(db)
    }

    await #expect(throws: (any Error).self) {
      try await PersonalSyncEngine.resetAccountMetadataAndReseed(
        database: database,
        syncEngine: syncEngine,
      )
    }
    let failedState = try await database.read { db in
      try (
        SpaceRecord.find(participant.id).fetchOne(db),
        SavedRequest.find(request.id).fetchOne(db),
        PersonalSyncEngine.PersonalSyncReseedSnapshotRecord.fetchCount(db),
      )
    }
    #expect(failedState.0 != nil)
    #expect(failedState.1 != nil)
    #expect(failedState.2 == 1)

    try await database.write { db in
      try #sql(#"DROP TRIGGER "fail_excluded_saved_request_delete""#).execute(db)
    }
    try await PersonalSyncEngine.resetAccountMetadataAndReseed(
      database: database,
      syncEngine: syncEngine,
    )

    let recoveredState = try await database.read { db in
      try (
        SpaceRecord.find(participant.id).fetchOne(db),
        SavedRequest.find(request.id).fetchOne(db),
        PersonalSyncEngine.PersonalSyncReseedSnapshotRecord.fetchCount(db),
      )
    }
    #expect(recoveredState.0 == nil)
    #expect(recoveredState.1 == nil)
    #expect(recoveredState.2 == 0)
  }
}

@MainActor
struct PersonalSyncReloadTests {
  @Test
  func `completed sync reloads remote spaces and active runtime`() throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let appState = AppState(
      breakpointRules: [BreakpointRule(name: "Stale")],
      persistence: persistence,
    )
    let remoteSpace = Space(name: "Remote", sortOrder: 1)
    persistence.saveSpace(remoteSpace)
    persistence.saveBreakpointRules([
      BreakpointRule(name: "Synced")
    ], forSpace: Space.defaultID)

    appState.reloadWorkspaceAfterSync()

    expectNoDifference(appState.spaces.map(\.id), [Space.defaultID, remoteSpace.id])
    expectNoDifference(appState.coordinator.breakpointEngine.rules.map(\.name), ["Synced"])
  }

  @Test
  func `remote active space deletion falls back to default`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let removedSpace = Space(name: "Removed", sortOrder: 1)
    persistence.saveSpace(removedSpace)
    persistence.saveActiveSpaceId(removedSpace.id)
    persistence.saveBreakpointRules([
      BreakpointRule(name: "Default")
    ], forSpace: Space.defaultID)
    let appState = AppState(
      breakpointRules: [BreakpointRule(name: "Removed")],
      spaces: [.makeDefault(), removedSpace],
      activeSpaceId: removedSpace.id,
      persistence: persistence,
    )

    try await database.write { db in
      try SpaceRecord.find(removedSpace.id).delete().execute(db)
    }
    appState.reloadWorkspaceAfterSync()

    #expect(appState.activeSpaceId == Space.defaultID)
    expectNoDifference(appState.spaces.map(\.id), [Space.defaultID])
    expectNoDifference(appState.coordinator.breakpointEngine.rules.map(\.name), ["Default"])
    #expect(persistence.loadActiveSpaceId() == Space.defaultID)
  }

  @Test
  func `completed sync discards runtime edits that bypass DB first commands`() throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let appState = AppState(
      breakpointRules: [BreakpointRule(name: "Before sync")],
      persistence: persistence,
    )
    appState.prepareWorkspaceForSync()
    appState.coordinator.breakpointEngine.rules = [BreakpointRule(name: "Edited in flight")]
    persistence.saveBreakpointRules([
      BreakpointRule(name: "Remote")
    ], forSpace: Space.defaultID)

    appState.reloadWorkspaceAfterSync()

    expectNoDifference(appState.coordinator.breakpointEngine.rules.map(\.name), ["Remote"])
    expectNoDifference(persistence.loadBreakpointRules(forSpace: Space.defaultID).map(\.name), ["Remote"])
  }
}

private func temporaryDatabasePath() -> String {
  FileManager.default.temporaryDirectory
    .appendingPathComponent("Lens-SyncMigration-\(UUID().uuidString).sqlite")
    .path
}

private func makeUserDefaults() -> UserDefaults {
  let suiteName = "Lens.PersonalSyncTests.\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: suiteName)!
  defaults.removePersistentDomain(forName: suiteName)
  return defaults
}

private struct LegacyWorkspaceSnapshotFixture: Encodable {
  var spaces: [SpaceRecord]
  var themes: [SpaceThemeRecord]
  var breakpointRules: [BreakpointRuleRecord]
  var mapLocalRules: [MapLocalRuleRecord]
  var mapLocalFileBindings: [MapLocalFileBindingRecord]
  var rewriteRules: [RewriteRuleRecord]
  var mutedHosts: [MutedHostRecord]
  var captureRuns: [CaptureRunRecord]
}

@MainActor
private func makeTestSyncEngine(
  database: any DatabaseWriter,
  delegate: any SyncEngineDelegate,
) throws -> SyncEngine {
  try withDependencies {
    $0.context = .test
  } operation: {
    try PersonalSyncEngine.make(database: database, delegate: delegate)
  }
}

@MainActor
struct OwnedRecordResendTests {
  @Test
  func `owned rows are marked changed a generation at a time`() async throws {
    let database = try LensDatabase.makeTemporary()
    let (collection, request) = try await seedLibrary(in: database)
    let manager = PersonalSyncManager(userDefaults: makeUserDefaults(), accountStatusProvider: { .available })
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine)
    await manager.setEnabled(true)

    let before = try await modificationTimes(in: database)
    let roots = try await PersonalSyncEngine.markOwnedRecordsChanged(under: nil, database: database)
    let children = try await PersonalSyncEngine.markOwnedRecordsChanged(under: Set(roots), database: database)
    let grandchildren = try await PersonalSyncEngine.markOwnedRecordsChanged(under: Set(children), database: database)
    let rest = try await PersonalSyncEngine.markOwnedRecordsChanged(under: Set(grandchildren), database: database)
    let after = try await modificationTimes(in: database)

    #expect(roots.contains(key(SpaceRecord.tableName, Space.defaultID)))
    #expect(children.contains(key(SavedRequestCollection.tableName, collection)))
    #expect(!roots.contains(key(SavedRequestCollection.tableName, collection)))
    #expect(grandchildren == [key(SavedRequest.tableName, request)])
    #expect(rest.isEmpty)
    for (record, time) in before {
      #expect(after[record].map { $0 > time } == true, "\(record.recordType) was not marked")
    }
  }

  @Test
  func `without sync metadata nothing is marked`() async throws {
    let database = try LensDatabase.makeTemporary()
    PersistenceManager(database: database).ensureDefaultSpace()

    #expect(try await PersonalSyncEngine.markOwnedRecordsChanged(under: nil, database: database).isEmpty)
  }

  @Test
  func `the manager resends owned rows once`() async throws {
    #expect(try await sendCount(alreadyResent: false) == sendCount(alreadyResent: true) + 6)
  }

  @Test
  func `a Mac that resent before SQLiteData 1_13 resends once more`() async throws {
    #expect(try await sendCount(alreadyResent: false, key: "personalSpaceSyncOwnedRecordsResent")
      == sendCount(alreadyResent: false))
  }

  @Test
  func `forgetting a Space's server copy, and its children's, takes them off the server list`() async throws {
    let database = try LensDatabase.makeTemporary()
    _ = try await seedLibrary(in: database)
    let defaults = makeUserDefaults()
    defaults.set(true, forKey: "personalSpaceSyncOwnedRecordsResent.sqliteData113")
    let manager = PersonalSyncManager(userDefaults: defaults, accountStatusProvider: { .available })
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    await manager.setEnabled(true)

    let onServer = try await PersonalSyncEngine.ownedSpacesOnServer(database: database)
    let space = try #require(onServer.first)
    #expect(space.id.recordName.hasSuffix(":spaceRecords"))

    try await PersonalSyncEngine.forgetServerCopies(of: [space.key], database: database)
    #expect(try await PersonalSyncEngine.ownedSpacesOnServer(database: database).isEmpty)
    let children = try await PersonalSyncEngine.forgetServerCopies(under: [space.key], database: database)
    #expect(!children.isEmpty)
  }

  @Test
  func `the manager re-sends only the Spaces iCloud says it lacks`() async throws {
    #expect(try await sendCount(alreadyResent: true, spaceOnServer: false)
      == sendCount(alreadyResent: true, spaceOnServer: true) + 5)
  }

  private func sendCount(
    alreadyResent: Bool,
    key: String = "personalSpaceSyncOwnedRecordsResent.sqliteData113",
    spaceOnServer: Bool = true,
  ) async throws -> Int {
    let database = try LensDatabase.makeTemporary()
    _ = try await seedLibrary(in: database)
    let defaults = makeUserDefaults()
    defaults.set(alreadyResent, forKey: key)
    if key != "personalSpaceSyncOwnedRecordsResent.sqliteData113" {
      defaults.set(true, forKey: key)
    }
    var sends = 0
    let manager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
      sendChanges: { engine in
        sends += 1
        try await engine.sendChanges()
      },
      privateRecordExists: { _ in spaceOnServer },
    )
    let syncEngine = try makeTestSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    await manager.setEnabled(true)
    #expect(defaults.bool(forKey: "personalSpaceSyncOwnedRecordsResent.sqliteData113"))
    return sends
  }

  private func seedLibrary(in database: any DatabaseWriter) async throws -> (collection: UUID, request: UUID) {
    PersistenceManager(database: database).ensureDefaultSpace()
    let collection = SavedRequestCollection(
      id: UUID(),
      spaceId: Space.defaultID,
      name: "Health checks",
      sortOrder: 0,
      createdAtTimeInterval: 128,
    )
    let request = SavedRequest(
      id: UUID(),
      collectionId: collection.id,
      name: "Status",
      method: "GET",
      urlString: "https://api.example.com/status",
      headersData: Data(),
      bodyData: nil,
      sortOrder: 0,
      createdAtTimeInterval: 128,
    )
    try await database.write { db in
      try SavedRequestCollection.insert { collection }.execute(db)
      try SavedRequest.insert { request }.execute(db)
    }
    return (collection.id, request.id)
  }

  private func key(_ table: String, _ id: UUID) -> PersonalSyncEngine.RecordKey {
    PersonalSyncEngine.RecordKey(recordType: table, primaryKey: id.uuidString.lowercased())
  }

  private func modificationTimes(in database: any DatabaseWriter) async throws -> [PersonalSyncEngine.RecordKey: Int64] {
    try await database.read { db in
      try Dictionary(
        SyncMetadata.fetchAll(db).map {
          (PersonalSyncEngine.RecordKey(recordType: $0.recordType, primaryKey: $0.recordPrimaryKey), $0.userModificationTime)
        },
        uniquingKeysWith: { first, _ in first },
      )
    }
  }
}

private actor DeferredAccountStatus {
  private var continuation: CheckedContinuation<CKAccountStatus, Never>?
  private var didRequest = false
  private var requestWaiters: [CheckedContinuation<Void, Never>] = []

  func value() async -> CKAccountStatus {
    didRequest = true
    for waiter in requestWaiters {
      waiter.resume()
    }
    requestWaiters.removeAll()
    return await withCheckedContinuation { continuation = $0 }
  }

  func waitUntilRequested() async {
    guard !didRequest else { return }
    await withCheckedContinuation { requestWaiters.append($0) }
  }

  func resume(with status: CKAccountStatus) {
    continuation?.resume(returning: status)
    continuation = nil
  }
}

private actor DeferredReseed {
  private var continuation: CheckedContinuation<Void, Never>?
  private var didRequest = false
  private var requestWaiters: [CheckedContinuation<Void, Never>] = []

  func run() async throws {
    didRequest = true
    for waiter in requestWaiters {
      waiter.resume()
    }
    requestWaiters.removeAll()
    await withCheckedContinuation { continuation = $0 }
  }

  func waitUntilRequested() async {
    guard !didRequest else { return }
    await withCheckedContinuation { requestWaiters.append($0) }
  }

  func resume() {
    continuation?.resume()
    continuation = nil
  }
}

private actor QueuedAccountStatus {
  private var immediateValues: [CKAccountStatus]
  private var nextRequest = 1
  private var continuations: [Int: CheckedContinuation<CKAccountStatus, Never>] = [:]
  private var requestWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

  init(immediateValues: [CKAccountStatus] = []) {
    self.immediateValues = immediateValues
  }

  func value() async -> CKAccountStatus {
    let request = nextRequest
    nextRequest += 1
    if !immediateValues.isEmpty {
      let value = immediateValues.removeFirst()
      notifyRequestWaiters()
      return value
    }
    return await withCheckedContinuation { continuation in
      continuations[request] = continuation
      notifyRequestWaiters()
    }
  }

  func waitUntilRequestCount(_ count: Int) async {
    guard nextRequest - 1 < count else { return }
    await withCheckedContinuation { requestWaiters.append((count, $0)) }
  }

  func resumeRequest(_ request: Int, with status: CKAccountStatus) {
    continuations.removeValue(forKey: request)?.resume(returning: status)
  }

  private func notifyRequestWaiters() {
    let requestCount = nextRequest - 1
    let ready = requestWaiters.filter { $0.count <= requestCount }
    requestWaiters.removeAll { $0.count <= requestCount }
    for waiter in ready {
      waiter.continuation.resume()
    }
  }
}

private actor DeferredSyncChanges {
  private let immediateCallCount: Int
  private var callCount = 0
  private var continuations: [Int: CheckedContinuation<Void, Never>] = [:]
  private var callWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

  init(immediateCallCount: Int) {
    self.immediateCallCount = immediateCallCount
  }

  func run() async throws {
    callCount += 1
    let call = callCount
    notifyCallWaiters()
    guard call > immediateCallCount else { return }
    await withCheckedContinuation { continuations[call] = $0 }
  }

  func waitUntilCallCount(_ count: Int) async {
    guard callCount < count else { return }
    await withCheckedContinuation { callWaiters.append((count, $0)) }
  }

  func resumeCall(_ call: Int) {
    continuations.removeValue(forKey: call)?.resume()
  }

  private func notifyCallWaiters() {
    let ready = callWaiters.filter { $0.count <= callCount }
    callWaiters.removeAll { $0.count <= callCount }
    for waiter in ready {
      waiter.continuation.resume()
    }
  }
}

private enum PersonalSyncTestError: Error {
  case injectedFailure
}
