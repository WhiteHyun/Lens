import CloudKit
import Foundation
import LensDatabase
import LensFoundation
import Observation
import os
import Security
import SQLiteData
import StructuredQueries
import SyncClient

public nonisolated enum PersonalSyncEngine {
  public enum InvitationAction: Equatable {
    case accept
    case fetchOnly
  }

  public static let containerIdentifier: String = LensDatabase.cloudKitContainerIdentifier

  public static var currentProcessCanAccessContainer: Bool {
    guard
      let task = SecTaskCreateFromSelf(nil),
      let identifiers = SecTaskCopyValueForEntitlement(
        task,
        "com.apple.developer.icloud-container-identifiers" as CFString,
        nil,
      ) as? [String]
    else { return false }
    return identifiers.contains(containerIdentifier)
  }

  private static let reseedEnvelopeVersion = 2
  public static let defaultZoneName = "co.pointfree.SQLiteData.defaultZone"

  public static func legacyMutedHostDatabaseScope(for recordID: CKRecord.ID) -> CKDatabase.Scope {
    recordID.zoneID.ownerName == CKCurrentUserDefaultName ? .private : .shared
  }

  public static func metadataTableExists(in db: Database) throws -> Bool {
    try LensDatabase.syncMetadataTableExists(in: db)
  }

  public struct RecordKey: Hashable, Sendable {
    public let recordType: String
    public let primaryKey: String
  }

  private static let syncedTableNames: Set<String> = [
    SpaceRecord.tableName,
    SpaceThemeRecord.tableName,
    SavedRequestCollection.tableName,
    SavedRequest.tableName,
    BreakpointRuleRecord.tableName,
    MapLocalRuleRecord.tableName,
    MapLocalRuleSchemaRecord.tableName,
    SavedRequestCaptureRecord.tableName,
    SavedRequestCollectionHeaderRecord.tableName,
    SavedRequestCollectionRefreshRecord.tableName,
    SavedRequestCollectionAuthRecord.tableName,
    SavedRequestAuthRecord.tableName,
    SavedRequestUncheckedRecord.tableName,
    RequestVariableSourceRecord.tableName,
    RequestEnvironmentRecord.tableName,
    RewriteRuleRecord.tableName,
    RuleFolderRecord.tableName,
    LegacyMutedHostRecord.tableName,
    SpacePreferenceRecord.tableName,
    MutedHostRecord.tableName,
  ]

  @discardableResult
  public static func markOwnedRecordsChanged(
    under parents: Set<RecordKey>?,
    database: any DatabaseWriter,
  ) async throws -> [RecordKey] {
    try await database.write { db in
      guard try metadataTableExists(in: db) else { return [] }
      let keys = try SyncMetadata.fetchAll(db)
        .filter { metadata in
          guard
            metadata.ownerName == CKCurrentUserDefaultName,
            !metadata._isDeleted,
            syncedTableNames.contains(metadata.recordType)
          else { return false }
          guard let parents else { return metadata.parentRecordType == nil }
          guard let type = metadata.parentRecordType, let key = metadata.parentRecordPrimaryKey else { return false }
          return parents.contains(RecordKey(recordType: type, primaryKey: key))
        }
        .map { RecordKey(recordType: $0.recordType, primaryKey: $0.recordPrimaryKey) }
      for key in keys {
        try db.execute(
          sql: #"UPDATE "\#(key.recordType)" SET "id" = "id" WHERE "id" = ?"#,
          arguments: [key.primaryKey],
        )
      }
      return keys
    }
  }

  public static func ownedSpacesOnServer(database: any DatabaseReader) async throws -> [(key: RecordKey, id: CKRecord.ID)] {
    try await database.read { db in
      guard try metadataTableExists(in: db) else { return [] }
      return try SyncMetadata.fetchAll(db).compactMap { metadata in
        guard
          metadata.recordType == SpaceRecord.tableName,
          metadata.ownerName == CKCurrentUserDefaultName,
          !metadata._isDeleted,
          let record = metadata.lastKnownServerRecord
        else { return nil }
        return (RecordKey(recordType: metadata.recordType, primaryKey: metadata.recordPrimaryKey), record.recordID)
      }
    }
  }

  public static func forgetServerCopies(of keys: [RecordKey], database: any DatabaseWriter) async throws {
    try await database.write { db in
      for key in keys {
        try db.execute(
          sql: """
            UPDATE "sqlitedata_icloud_metadata"
            SET "lastKnownServerRecord" = NULL, "_lastKnownServerRecordAllFields" = NULL
            WHERE "recordType" = ? AND "recordPrimaryKey" = ?
            """,
          arguments: [key.recordType, key.primaryKey],
        )
        try db.execute(
          sql: #"UPDATE "\#(key.recordType)" SET "id" = "id" WHERE "id" = ?"#,
          arguments: [key.primaryKey],
        )
      }
    }
  }

  @discardableResult
  public static func forgetServerCopies(
    under parents: Set<RecordKey>,
    database: any DatabaseWriter,
  ) async throws -> [RecordKey] {
    let keys = try await database.read { db in
      guard try metadataTableExists(in: db) else { return [RecordKey]() }
      return try SyncMetadata.fetchAll(db)
        .filter { metadata in
          guard
            metadata.ownerName == CKCurrentUserDefaultName,
            !metadata._isDeleted,
            syncedTableNames.contains(metadata.recordType),
            let type = metadata.parentRecordType,
            let key = metadata.parentRecordPrimaryKey
          else { return false }
          return parents.contains(RecordKey(recordType: type, primaryKey: key))
        }
        .map { RecordKey(recordType: $0.recordType, primaryKey: $0.recordPrimaryKey) }
    }
    try await forgetServerCopies(of: keys, database: database)
    return keys
  }

  private struct CaptureSpaceBinding: Codable {
    var captureID: UUID
    var spaceID: UUID
  }

  private struct WorkspaceReseedEnvelope: Codable {
    var version: Int
    var retainedSpaceIDs: [UUID]
    var spaces: [SpaceRecord]
    var themes: [SpaceThemeRecord]
    var spacePreferences: [SpacePreferenceRecord]
    var localProvenance: [LocalSpaceProvenanceRecord]
    var savedRequestCollections: [SavedRequestCollection]
    var savedRequests: [SavedRequest]
    var savedRequestCaptures: [SavedRequestCaptureRecord]?
    var savedRequestCollectionHeaders: [SavedRequestCollectionHeaderRecord]?
    var savedRequestCollectionRefreshes: [SavedRequestCollectionRefreshRecord]?
    var savedRequestCollectionAuths: [SavedRequestCollectionAuthRecord]?
    var savedRequestAuths: [SavedRequestAuthRecord]?
    var savedRequestUncheckedRows: [SavedRequestUncheckedRecord]?
    var requestEnvironments: [RequestEnvironmentRecord]?
    var requestEnvironmentSelections: [RequestEnvironmentSelectionRecord]?
    var requestEnvironmentQuestions: [RequestEnvironmentQuestionRecord]?
    var requestVariables: [RequestVariableRecord]?
    var requestVariableSources: [RequestVariableSourceRecord]?
    var requestVariableSourceStates: [RequestVariableSourceStateRecord]?
    var breakpointRules: [BreakpointRuleRecord]
    var mapLocalRules: [MapLocalRuleRecord]
    var mapLocalFileBindings: [MapLocalFileBindingRecord]
    var mapLocalRuleSchemas: [MapLocalRuleSchemaRecord]?
    var rewriteRules: [RewriteRuleRecord]
    var ruleFolders: [RuleFolderRecord]?
    var ruleDevices: [RuleDeviceRecord]?
    var mutedHosts: [MutedHostRecord]
    var captureSpaceBindings: [CaptureSpaceBinding]
  }

  private struct LegacyWorkspaceSnapshot: Decodable {
    var spaces: [SpaceRecord]
    var themes: [SpaceThemeRecord]
    var savedRequestCollections: [SavedRequestCollection]
    var savedRequests: [SavedRequest]
    var breakpointRules: [BreakpointRuleRecord]
    var mapLocalRules: [MapLocalRuleRecord]
    var mapLocalFileBindings: [MapLocalFileBindingRecord]
    var rewriteRules: [RewriteRuleRecord]
    var mutedHosts: [MutedHostRecord]
    var captureRuns: [CaptureRunRecord]

    private enum CodingKeys: String, CodingKey {
      case spaces
      case themes
      case savedRequestCollections
      case savedRequests
      case breakpointRules
      case mapLocalRules
      case mapLocalFileBindings
      case rewriteRules
      case mutedHosts
      case captureRuns
    }

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      spaces = try container.decode([SpaceRecord].self, forKey: .spaces)
      themes = try container.decode([SpaceThemeRecord].self, forKey: .themes)
      savedRequestCollections = try container.decodeIfPresent(
        [SavedRequestCollection].self,
        forKey: .savedRequestCollections,
      ) ?? []
      savedRequests = try container.decodeIfPresent([SavedRequest].self, forKey: .savedRequests) ?? []
      breakpointRules = try container.decode([BreakpointRuleRecord].self, forKey: .breakpointRules)
      mapLocalRules = try container.decode([MapLocalRuleRecord].self, forKey: .mapLocalRules)
      mapLocalFileBindings = try container.decode(
        [MapLocalFileBindingRecord].self,
        forKey: .mapLocalFileBindings,
      )
      rewriteRules = try container.decode([RewriteRuleRecord].self, forKey: .rewriteRules)
      mutedHosts = try container.decode([MutedHostRecord].self, forKey: .mutedHosts)
      captureRuns = try container.decode([CaptureRunRecord].self, forKey: .captureRuns)
    }
  }

  @Table("personalSyncReseedSnapshotRecords")
  public nonisolated struct PersonalSyncReseedSnapshotRecord: Identifiable, Sendable {
    public let id: Int
    var snapshotData: Data
  }

  @MainActor
  public static func make(
    database: any DatabaseWriter,
    delegate: any SyncEngineDelegate,
  ) throws -> SyncEngine {
    try SyncEngine(
      for: database,
      tables:
      SpaceRecord.self,
      SpaceThemeRecord.self,
      SavedRequestCollection.self,
      SavedRequest.self,
      BreakpointRuleRecord.self,
      MapLocalRuleRecord.self,
      MapLocalRuleSchemaRecord.self,
      SavedRequestCaptureRecord.self,
      SavedRequestCollectionHeaderRecord.self,
      SavedRequestCollectionRefreshRecord.self,
      SavedRequestCollectionAuthRecord.self,
      SavedRequestAuthRecord.self,
      SavedRequestUncheckedRecord.self,
      RequestVariableSourceRecord.self,
      RequestEnvironmentRecord.self,
      RewriteRuleRecord.self,
      RuleFolderRecord.self,
      LegacyMutedHostRecord.self,
      privateTables:
      SpacePreferenceRecord.self,
      MutedHostRecord.self,
      containerIdentifier: containerIdentifier,
      startImmediately: false,
      delegate: delegate,
    )
  }

  @MainActor
  public static func resetAccountMetadataAndReseed(
    database: any DatabaseWriter,
    syncEngine: SyncEngine,
  ) async throws {
    let envelope = try await database.write { db in
      if let stagedSnapshot = try PersonalSyncReseedSnapshotRecord.find(1).fetchOne(db) {
        let decoder = JSONDecoder()
        if
          let envelope = try? decoder.decode(WorkspaceReseedEnvelope.self, from: stagedSnapshot.snapshotData),
          envelope.version == reseedEnvelopeVersion {
          try validate(envelope)
          return envelope
        }
        let legacy = try decoder.decode(LegacyWorkspaceSnapshot.self, from: stagedSnapshot.snapshotData)
        let envelope = try makeEnvelope(
          db: db,
          spaces: legacy.spaces,
          themes: legacy.themes,
          savedRequestCollections: legacy.savedRequestCollections,
          savedRequests: legacy.savedRequests,
          breakpointRules: legacy.breakpointRules,
          mapLocalRules: legacy.mapLocalRules,
          mapLocalFileBindings: legacy.mapLocalFileBindings,
          rewriteRules: legacy.rewriteRules,
          ruleFolders: [],
          mutedHosts: legacy.mutedHosts,
          captureRuns: legacy.captureRuns,
        )
        let snapshotData = try JSONEncoder().encode(envelope)
        try PersonalSyncReseedSnapshotRecord.upsert {
          PersonalSyncReseedSnapshotRecord(
            id: 1,
            snapshotData: snapshotData,
          )
        }
        .execute(db)
        return envelope
      }

      let envelope = try makeEnvelope(
        db: db,
        spaces: SpaceRecord.fetchAll(db),
        themes: SpaceThemeRecord.fetchAll(db),
        savedRequestCollections: SavedRequestCollection.fetchAll(db),
        savedRequests: SavedRequest.fetchAll(db),
        breakpointRules: BreakpointRuleRecord.fetchAll(db),
        mapLocalRules: MapLocalRuleRecord.fetchAll(db),
        mapLocalFileBindings: MapLocalFileBindingRecord.fetchAll(db),
        rewriteRules: RewriteRuleRecord.fetchAll(db),
        ruleFolders: RuleFolderRecord.fetchAll(db),
        mutedHosts: MutedHostRecord.fetchAll(db),
        captureRuns: CaptureRunRecord.fetchAll(db),
      )
      let snapshotData = try JSONEncoder().encode(envelope)
      try PersonalSyncReseedSnapshotRecord.upsert {
        PersonalSyncReseedSnapshotRecord(
          id: 1,
          snapshotData: snapshotData,
        )
      }
      .execute(db)
      return envelope
    }

    try await database.write { db in
      try purgeRowsExcludedFromReseed(db: db, envelope: envelope)
    }
    try await syncEngine.deleteLocalData()
    try await database.write { db in
      try validate(envelope)
      try SpaceRecord.upsert { envelope.spaces }.execute(db)
      try SpacePreferenceRecord.upsert { envelope.spacePreferences }.execute(db)
      try LocalSpaceProvenanceRecord.upsert { envelope.localProvenance }.execute(db)
      try SpaceThemeRecord.upsert { envelope.themes }.execute(db)
      try SavedRequestCollection.upsert { envelope.savedRequestCollections }.execute(db)
      try SavedRequestCollectionHeaderRecord.upsert { envelope.savedRequestCollectionHeaders ?? [] }.execute(db)
      try SavedRequestCollectionRefreshRecord.upsert { envelope.savedRequestCollectionRefreshes ?? [] }.execute(db)
      try SavedRequestCollectionAuthRecord.upsert { envelope.savedRequestCollectionAuths ?? [] }.execute(db)
      try SavedRequest.upsert { envelope.savedRequests }.execute(db)
      try SavedRequestCaptureRecord.upsert { envelope.savedRequestCaptures ?? [] }.execute(db)
      try SavedRequestAuthRecord.upsert { envelope.savedRequestAuths ?? [] }.execute(db)
      try SavedRequestUncheckedRecord.upsert { envelope.savedRequestUncheckedRows ?? [] }.execute(db)
      try RequestEnvironmentRecord.upsert { envelope.requestEnvironments ?? [] }.execute(db)
      try RequestEnvironmentSelectionRecord.upsert { envelope.requestEnvironmentSelections ?? [] }.execute(db)
      try RequestEnvironmentQuestionRecord.upsert { envelope.requestEnvironmentQuestions ?? [] }.execute(db)
      try RequestVariableRecord.upsert { envelope.requestVariables ?? [] }.execute(db)
      try RequestVariableSourceRecord.upsert { envelope.requestVariableSources ?? [] }.execute(db)
      try RequestVariableSourceStateRecord.upsert { envelope.requestVariableSourceStates ?? [] }.execute(db)
      try BreakpointRuleRecord.upsert { envelope.breakpointRules }.execute(db)
      try MapLocalRuleRecord.upsert { envelope.mapLocalRules }.execute(db)
      try MapLocalFileBindingRecord.upsert { envelope.mapLocalFileBindings }.execute(db)
      try MapLocalRuleSchemaRecord.upsert { envelope.mapLocalRuleSchemas ?? [] }.execute(db)
      try RewriteRuleRecord.upsert { envelope.rewriteRules }.execute(db)
      try RuleFolderRecord.upsert { envelope.ruleFolders ?? [] }.execute(db)
      try RuleDeviceRecord.upsert { envelope.ruleDevices ?? [] }.execute(db)
      try MutedHostRecord.upsert { envelope.mutedHosts }.execute(db)
      for binding in envelope.captureSpaceBindings {
        try CaptureRunRecord.find(binding.captureID)
          .update { $0.spaceId = binding.spaceID }
          .execute(db)
      }
      if
        var configuration = try ConfigurationRecord.find(1).fetchOne(db),
        configuration.activeSpaceId != Space.defaultID,
        !envelope.retainedSpaceIDs.contains(configuration.activeSpaceId) {
        configuration.activeSpaceId = Space.defaultID
        try ConfigurationRecord.upsert { configuration }.execute(db)
      }
      try validateRestoredRows(db: db, envelope: envelope)
      try PersonalSyncReseedSnapshotRecord.find(1).delete().execute(db)
    }
  }

  public static func reconcilePrivateWorkspaceState(
    database: any DatabaseWriter,
    removeOrphanedPrivateRows: Bool = true,
  ) async throws -> Bool {
    try await database.write { db in
      let spaces = try SpaceRecord.fetchAll(db)
      let spaceIDs = Set(spaces.map(\.id))
      var preferences = try SpacePreferenceRecord.fetchAll(db)
      var changed = false

      if removeOrphanedPrivateRows {
        for preference in preferences where !spaceIDs.contains(preference.spaceId) {
          try SpacePreferenceRecord.find(preference.id).delete().execute(db)
          changed = true
        }
        preferences.removeAll { !spaceIDs.contains($0.spaceId) }
      }

      var nextSortOrder = (preferences.map(\.sortOrder).max() ?? -1) + 1
      let preferredSpaceIDs = Set(preferences.map(\.spaceId))
      for space in spaces
        .filter({ !preferredSpaceIDs.contains($0.id) })
        .sorted(by: { ($0.createdAtTimeInterval, $0.id.uuidString) < ($1.createdAtTimeInterval, $1.id.uuidString) }) {
        let preference = SpacePreferenceRecord(spaceId: space.id, sortOrder: nextSortOrder)
        try SpacePreferenceRecord.upsert { preference }.execute(db)
        preferences.append(preference)
        nextSortOrder += 1
        changed = true
      }

      let sortedPreferences = preferences.sorted { lhs, rhs in
        if (lhs.spaceId == Space.defaultID) != (rhs.spaceId == Space.defaultID) {
          return lhs.spaceId == Space.defaultID
        }
        if lhs.sortOrder != rhs.sortOrder {
          return lhs.sortOrder < rhs.sortOrder
        }
        return lhs.id.uuidString < rhs.id.uuidString
      }
      for (index, var preference) in sortedPreferences.enumerated() where preference.sortOrder != index {
        preference.sortOrder = index
        try SpacePreferenceRecord.upsert { preference }.execute(db)
        changed = true
      }

      if removeOrphanedPrivateRows {
        for mutedHost in try MutedHostRecord.fetchAll(db) where !spaceIDs.contains(mutedHost.spaceId) {
          try MutedHostRecord.find(mutedHost.id).delete().execute(db)
          changed = true
        }
      }

      for legacyRecord in try LegacyMutedHostRecord.fetchAll(db) {
        guard removeOrphanedPrivateRows || spaceIDs.contains(legacyRecord.spaceId) else { continue }
        let legacyMetadata = try SyncMetadata.find(legacyRecord.syncMetadataID).fetchOne(db)
        guard try legacyMutedHostBelongsToCurrentUser(legacyRecord, metadata: legacyMetadata, db: db)
        else { continue }

        let privateRecord = MutedHostRecord(host: legacyRecord.host, spaceId: legacyRecord.spaceId)
        if try MutedHostRecord.find(privateRecord.id).fetchOne(db) != privateRecord {
          try MutedHostRecord.upsert { privateRecord }.execute(db)
          changed = true
        }
        guard try privateMutedHostIsReady(privateRecord, db: db) else { continue }

        if let legacyMetadata {
          if !legacyMetadata.hasLastKnownServerRecord {
            let record = CKRecord(
              recordType: legacyMetadata.recordType,
              recordID: CKRecord.ID(
                recordName: legacyMetadata.recordName,
                zoneID: CKRecordZone.ID(
                  zoneName: legacyMetadata.zoneName,
                  ownerName: legacyMetadata.ownerName,
                ),
              ),
            )
            let systemFields = CKRecord.SystemFieldsRepresentation(queryOutput: record)
            try #sql("""
              UPDATE sqlitedata_icloud.sqlitedata_icloud_metadata
              SET "lastKnownServerRecord" = \(bind: systemFields)
              WHERE "recordPrimaryKey" = \(bind: legacyRecord.syncMetadataID.recordPrimaryKey)
                AND "recordType" = \(bind: legacyRecord.syncMetadataID.recordType)
              """)
            .execute(db)
          }
          try LegacyMutedHostCleanupRecord.upsert {
            LegacyMutedHostCleanupRecord(
              recordName: legacyMetadata.recordName,
              zoneName: legacyMetadata.zoneName,
              ownerName: legacyMetadata.ownerName,
            )
          }
          .execute(db)
        }
        try LegacyMutedHostRecord.find(legacyRecord.id).delete().execute(db)
        changed = true
      }

      for mutedHost in try MutedHostRecord.fetchAll(db) where spaceIDs.contains(mutedHost.spaceId) {
        guard try !privateMutedHostIsReady(mutedHost, db: db) else { continue }
        try MutedHostRecord.find(mutedHost.id)
          .update { $0.host = $0.host }
          .execute(db)
        changed = true
      }
      return changed
    }
  }

  public static func privateMutedHostsAreReady(
    database: any DatabaseWriter,
    allowOrphanedPrivateRows: Bool = false,
  ) async throws -> Bool {
    try await database.read { db in
      guard try LegacyMutedHostCleanupRecord.fetchCount(db) == 0 else { return false }
      let spaceIDs = try Set(SpaceRecord.select(\.id).fetchAll(db))
      for legacyRecord in try LegacyMutedHostRecord.fetchAll(db) {
        if allowOrphanedPrivateRows, !spaceIDs.contains(legacyRecord.spaceId) {
          continue
        }
        let metadata = try SyncMetadata.find(legacyRecord.syncMetadataID).fetchOne(db)
        if try legacyMutedHostBelongsToCurrentUser(legacyRecord, metadata: metadata, db: db) {
          return false
        }
      }
      for mutedHost in try MutedHostRecord.fetchAll(db) {
        guard spaceIDs.contains(mutedHost.spaceId) else {
          if allowOrphanedPrivateRows {
            continue
          }
          return false
        }
        guard try privateMutedHostIsReady(mutedHost, db: db) else { return false }
      }
      return true
    }
  }

  private static func privateMutedHostIsReady(_ record: MutedHostRecord, db: Database) throws -> Bool {
    guard
      let metadata = try SyncMetadata.find(record.syncMetadataID).fetchOne(db),
      !metadata._isDeleted,
      metadata.ownerName == CKCurrentUserDefaultName,
      metadata.zoneName == defaultZoneName,
      metadata.hasLastKnownServerRecord,
      metadata.lastKnownServerRecord?.recordID.zoneID == CKRecordZone.ID(
        zoneName: defaultZoneName,
        ownerName: CKCurrentUserDefaultName,
      ),
      metadata.lastKnownServerRecord?.parent == nil
    else { return false }
    return true
  }

  private static func legacyMutedHostBelongsToCurrentUser(
    _ record: LegacyMutedHostRecord,
    metadata: SyncMetadata?,
    db: Database,
  ) throws -> Bool {
    if let metadata {
      return metadata.ownerName == CKCurrentUserDefaultName
    }
    if record.spaceId == Space.defaultID {
      return true
    }
    if try LocalSpaceProvenanceRecord.find(record.spaceId).fetchOne(db) != nil {
      return true
    }
    guard
      let space = try SpaceRecord.find(record.spaceId).fetchOne(db),
      let rootMetadata = try SyncMetadata.find(space.syncMetadataID).fetchOne(db)
    else { return false }
    return !rootMetadata._isDeleted && rootMetadata.ownerName == CKCurrentUserDefaultName
  }

  public static func reconcileLegacyMutedHostCleanup(
    database: any DatabaseWriter,
    recordExists: @Sendable (CKRecord.ID) async throws -> Bool,
  ) async throws -> Bool {
    let obligations = try await database.read { db in
      try LegacyMutedHostCleanupRecord.fetchAll(db)
    }
    guard !obligations.isEmpty else { return false }

    var confirmedAbsentIDs = [String]()
    var unresolved = [LegacyMutedHostCleanupRecord]()
    for obligation in obligations {
      let recordID = CKRecord.ID(
        recordName: obligation.recordName,
        zoneID: CKRecordZone.ID(
          zoneName: obligation.zoneName,
          ownerName: obligation.ownerName,
        ),
      )
      if try await recordExists(recordID) {
        unresolved.append(obligation)
      } else {
        confirmedAbsentIDs.append(obligation.id)
      }
    }

    let absentIDs = confirmedAbsentIDs
    let pendingObligations = unresolved
    try await database.write { db in
      for id in absentIDs {
        try LegacyMutedHostCleanupRecord.find(id).delete().execute(db)
      }
      for obligation in pendingObligations {
        let metadata = SyncMetadata.where {
          $0.recordName.eq(obligation.recordName)
            && $0.zoneName.eq(obligation.zoneName)
            && $0.ownerName.eq(obligation.ownerName)
        }
        if let storedMetadata = try metadata.fetchOne(db) {
          if storedMetadata._isDeleted {
            try metadata.update { $0._isDeleted = false }.execute(db)
          }
          try metadata.update { $0._isDeleted = true }.execute(db)
        }
      }
    }
    return !pendingObligations.isEmpty
  }

  private static func purgeRowsExcludedFromReseed(
    db: Database,
    envelope: WorkspaceReseedEnvelope,
  ) throws {
    try LegacyMutedHostCleanupRecord.delete().execute(db)
    let spaceIDs = Set(envelope.spaces.map(\.id))
    let themeIDs = Set(envelope.themes.map(\.id))
    let preferenceIDs = Set(envelope.spacePreferences.map(\.id))
    let provenanceIDs = Set(envelope.localProvenance.map(\.id))
    let collectionIDs = Set(envelope.savedRequestCollections.map(\.id))
    let requestIDs = Set(envelope.savedRequests.map(\.id))
    let breakpointRuleIDs = Set(envelope.breakpointRules.map(\.id))
    let mapLocalRuleIDs = Set(envelope.mapLocalRules.map(\.id))
    let mapLocalBindingIDs = Set(envelope.mapLocalFileBindings.map(\.id))
    let rewriteRuleIDs = Set(envelope.rewriteRules.map(\.id))
    let ruleFolderIDs = Set((envelope.ruleFolders ?? []).map(\.id))
    let mutedHostIDs = Set(envelope.mutedHosts.map(\.id))

    for record in try SavedRequest.fetchAll(db) where !requestIDs.contains(record.id) {
      try SavedRequest.find(record.id).delete().execute(db)
    }
    for record in try SavedRequestCollection.fetchAll(db) where !collectionIDs.contains(record.id) {
      try SavedRequestCollection.find(record.id).delete().execute(db)
    }
    for record in try MapLocalFileBindingRecord.fetchAll(db) where !mapLocalBindingIDs.contains(record.id) {
      try MapLocalFileBindingRecord.find(record.id).delete().execute(db)
    }
    for record in try SpaceThemeRecord.fetchAll(db) where !themeIDs.contains(record.id) {
      try SpaceThemeRecord.find(record.id).delete().execute(db)
    }
    for record in try BreakpointRuleRecord.fetchAll(db) where !breakpointRuleIDs.contains(record.id) {
      try BreakpointRuleRecord.find(record.id).delete().execute(db)
    }
    for record in try MapLocalRuleRecord.fetchAll(db) where !mapLocalRuleIDs.contains(record.id) {
      try MapLocalRuleRecord.find(record.id).delete().execute(db)
    }
    for record in try RewriteRuleRecord.fetchAll(db) where !rewriteRuleIDs.contains(record.id) {
      try RewriteRuleRecord.find(record.id).delete().execute(db)
    }
    for record in try RuleFolderRecord.fetchAll(db) where !ruleFolderIDs.contains(record.id) {
      try RuleFolderRecord.find(record.id).delete().execute(db)
    }
    for record in try MutedHostRecord.fetchAll(db) where !mutedHostIDs.contains(record.id) {
      try MutedHostRecord.find(record.id).delete().execute(db)
    }
    for record in try SpacePreferenceRecord.fetchAll(db) where !preferenceIDs.contains(record.id) {
      try SpacePreferenceRecord.find(record.id).delete().execute(db)
    }
    for record in try LocalSpaceProvenanceRecord.fetchAll(db) where !provenanceIDs.contains(record.id) {
      try LocalSpaceProvenanceRecord.find(record.id).delete().execute(db)
    }
    for record in try CaptureRunRecord.fetchAll(db) where !spaceIDs.contains(record.spaceId) {
      try CaptureRunRecord.find(record.id)
        .update { $0.spaceId = Space.defaultID }
        .execute(db)
    }
    for record in try SpaceRecord.fetchAll(db) where !spaceIDs.contains(record.id) {
      try SpaceRecord.find(record.id).delete().execute(db)
    }

    guard
      try Set(SpaceRecord.fetchAll(db).map(\.id)).isSubset(of: spaceIDs),
      try Set(SpaceThemeRecord.fetchAll(db).map(\.id)).isSubset(of: themeIDs),
      try Set(SpacePreferenceRecord.fetchAll(db).map(\.id)).isSubset(of: preferenceIDs),
      try Set(LocalSpaceProvenanceRecord.fetchAll(db).map(\.id)).isSubset(of: provenanceIDs),
      try Set(SavedRequestCollection.fetchAll(db).map(\.id)).isSubset(of: collectionIDs),
      try Set(SavedRequest.fetchAll(db).map(\.id)).isSubset(of: requestIDs),
      try Set(BreakpointRuleRecord.fetchAll(db).map(\.id)).isSubset(of: breakpointRuleIDs),
      try Set(MapLocalRuleRecord.fetchAll(db).map(\.id)).isSubset(of: mapLocalRuleIDs),
      try Set(MapLocalFileBindingRecord.fetchAll(db).map(\.id)).isSubset(of: mapLocalBindingIDs),
      try Set(RewriteRuleRecord.fetchAll(db).map(\.id)).isSubset(of: rewriteRuleIDs),
      try Set(RuleFolderRecord.fetchAll(db).map(\.id)).isSubset(of: ruleFolderIDs),
      try Set(MutedHostRecord.fetchAll(db).map(\.id)).isSubset(of: mutedHostIDs),
      try CaptureRunRecord.fetchAll(db).allSatisfy({ spaceIDs.contains($0.spaceId) })
    else {
      throw PersonalSyncConfigurationError.invalidReseedEnvelope
    }
  }

  private static func validateRestoredRows(
    db: Database,
    envelope: WorkspaceReseedEnvelope,
  ) throws {
    let spaceIDs = Set(envelope.spaces.map(\.id))
    guard
      try Set(SpaceRecord.fetchAll(db).map(\.id)) == spaceIDs,
      try Set(SpaceThemeRecord.fetchAll(db).map(\.id)) == Set(envelope.themes.map(\.id)),
      try Set(SpacePreferenceRecord.fetchAll(db).map(\.id)) == Set(envelope.spacePreferences.map(\.id)),
      try Set(LocalSpaceProvenanceRecord.fetchAll(db).map(\.id)) == Set(envelope.localProvenance.map(\.id)),
      try Set(SavedRequestCollection.fetchAll(db).map(\.id)) == Set(envelope.savedRequestCollections.map(\.id)),
      try Set(SavedRequest.fetchAll(db).map(\.id)) == Set(envelope.savedRequests.map(\.id)),
      try Set(BreakpointRuleRecord.fetchAll(db).map(\.id)) == Set(envelope.breakpointRules.map(\.id)),
      try Set(MapLocalRuleRecord.fetchAll(db).map(\.id)) == Set(envelope.mapLocalRules.map(\.id)),
      try Set(MapLocalFileBindingRecord.fetchAll(db).map(\.id)) == Set(envelope.mapLocalFileBindings.map(\.id)),
      try Set(RewriteRuleRecord.fetchAll(db).map(\.id)) == Set(envelope.rewriteRules.map(\.id)),
      try Set(RuleFolderRecord.fetchAll(db).map(\.id)) == Set((envelope.ruleFolders ?? []).map(\.id)),
      try Set(MutedHostRecord.fetchAll(db).map(\.id)) == Set(envelope.mutedHosts.map(\.id)),
      try CaptureRunRecord.fetchAll(db).allSatisfy({ spaceIDs.contains($0.spaceId) })
    else {
      throw PersonalSyncConfigurationError.invalidReseedEnvelope
    }
  }

  public static func invitationIsDuplicate(
    spaceID: UUID,
    rootRecordID: CKRecord.ID,
    database: any DatabaseWriter,
  ) async throws -> Bool {
    try await database.read { db in
      let probe = SpaceRecord(from: Space(id: spaceID, name: ""))
      let storedMetadata = try SyncMetadata.find(probe.syncMetadataID).fetchOne(db)
      let hasLocalRoot = try SpaceRecord.find(spaceID).fetchOne(db) != nil
      let hasProvenance = try LocalSpaceProvenanceRecord.find(spaceID).fetchOne(db) != nil

      guard !hasProvenance else {
        throw PersonalSyncConfigurationError.sharedSpaceCollision
      }
      if hasLocalRoot {
        guard let storedMetadata else {
          throw PersonalSyncConfigurationError.sharedSpaceCollision
        }
        guard !storedMetadata._isDeleted else {
          throw PersonalSyncConfigurationError.sharedSpaceCollision
        }
        guard storedMetadata.zoneName == rootRecordID.zoneID.zoneName else {
          throw PersonalSyncConfigurationError.sharedSpaceCollision
        }
        guard storedMetadata.ownerName == rootRecordID.zoneID.ownerName else {
          throw PersonalSyncConfigurationError.sharedSpaceCollision
        }
        return true
      }

      guard storedMetadata == nil else {
        throw PersonalSyncConfigurationError.sharedSpaceCollision
      }
      let preferenceProbe = SpacePreferenceRecord(spaceId: spaceID, sortOrder: 0)
      let preferenceMetadata = try SyncMetadata.find(preferenceProbe.syncMetadataID).fetchOne(db)
      let hasStalePreference = try SpacePreferenceRecord.find(spaceID).fetchOne(db) != nil
      let hasOrphanedMutedHosts = try #sql(
        """
        SELECT EXISTS (
          SELECT 1
          FROM "privateMutedHostRecords" AS "mutedHost"
          LEFT JOIN "spaceRecords" AS "space" ON "space"."id" = "mutedHost"."spaceId"
          WHERE "space"."id" IS NULL
        )
        """,
        as: Bool.self,
      )
      .fetchOne(db) ?? false
      let hasPendingMutedHostDeletes = try SyncMetadata
        .where { $0.recordType.eq(MutedHostRecord.tableName) && $0._isDeleted }
        .fetchCount(db) > 0
      guard
        !hasStalePreference,
        preferenceMetadata == nil,
        !hasOrphanedMutedHosts,
        !hasPendingMutedHostDeletes
      else {
        throw PersonalSyncConfigurationError.privateWorkspaceMigrationIncomplete
      }
      return false
    }
  }

  public static func invitationAction(
    participantStatus: CKShare.ParticipantAcceptanceStatus,
    participantRole: CKShare.ParticipantRole,
    participantPermission: CKShare.ParticipantPermission,
    publicPermission: CKShare.ParticipantPermission,
    isDuplicate: Bool,
  ) throws -> InvitationAction {
    guard publicPermission == .none else {
      throw PersonalSyncConfigurationError.invalidSharedSpace
    }
    guard participantRole == .privateUser else {
      throw PersonalSyncConfigurationError.invalidSharedSpace
    }
    guard participantPermission == .readOnly || participantPermission == .readWrite else {
      throw PersonalSyncConfigurationError.invalidSharedSpace
    }
    switch participantStatus {
    case .pending:
      return isDuplicate ? .fetchOnly : .accept
    case .accepted:
      return .fetchOnly
    case .unknown, .removed:
      throw PersonalSyncConfigurationError.invalidSharedSpace
    @unknown default:
      throw PersonalSyncConfigurationError.invalidSharedSpace
    }
  }

  private static func makeEnvelope(
    db: Database,
    spaces: [SpaceRecord],
    themes: [SpaceThemeRecord],
    savedRequestCollections: [SavedRequestCollection],
    savedRequests: [SavedRequest],
    breakpointRules: [BreakpointRuleRecord],
    mapLocalRules: [MapLocalRuleRecord],
    mapLocalFileBindings: [MapLocalFileBindingRecord],
    rewriteRules: [RewriteRuleRecord],
    ruleFolders: [RuleFolderRecord],
    mutedHosts: [MutedHostRecord],
    captureRuns: [CaptureRunRecord],
  ) throws -> WorkspaceReseedEnvelope {
    let provenance = try LocalSpaceProvenanceRecord.fetchAll(db)
    let provenanceIDs = Set(provenance.map(\.id))
    var retainedSpaceIDs = Set<UUID>()
    for space in spaces {
      if space.id == Space.defaultID {
        retainedSpaceIDs.insert(space.id)
        continue
      }
      if let metadata = try SyncMetadata.find(space.syncMetadataID).fetchOne(db) {
        if !metadata._isDeleted, metadata.ownerName == CKCurrentUserDefaultName {
          retainedSpaceIDs.insert(space.id)
        }
      } else if provenanceIDs.contains(space.id) {
        retainedSpaceIDs.insert(space.id)
      }
    }

    let retainedCollections = savedRequestCollections.filter { retainedSpaceIDs.contains($0.spaceId) }
    let retainedCollectionIDs = Set(retainedCollections.map(\.id))
    let retainedMapLocalRules = mapLocalRules.filter { retainedSpaceIDs.contains($0.spaceId) }
    let retainedMapLocalRuleIDs = Set(retainedMapLocalRules.map(\.id))
    let retainedRequests = savedRequests.filter { retainedCollectionIDs.contains($0.collectionId) }
    let retainedRequestIDs = Set(retainedRequests.map(\.id))
    let retainedVariableSources = try RequestVariableSourceRecord.fetchAll(db).filter {
      retainedSpaceIDs.contains($0.spaceId)
    }
    let retainedVariableSourceIDs = Set(retainedVariableSources.map(\.id))
    let retainedEnvironments = try RequestEnvironmentRecord.fetchAll(db).filter {
      retainedSpaceIDs.contains($0.spaceId)
    }
    let retainedEnvironmentIDs = Set(retainedEnvironments.map(\.id))
    let retainedRuleItemIDs = Set(
      breakpointRules.filter { retainedSpaceIDs.contains($0.spaceId) }.map(\.id)
        + retainedMapLocalRules.map(\.id)
        + rewriteRules.filter { retainedSpaceIDs.contains($0.spaceId) }.map(\.id)
        + ruleFolders.filter { retainedSpaceIDs.contains($0.spaceId) }.map(\.id)
    )
    let envelope = try WorkspaceReseedEnvelope(
      version: reseedEnvelopeVersion,
      retainedSpaceIDs: retainedSpaceIDs.sorted { $0.uuidString < $1.uuidString },
      spaces: spaces.filter { retainedSpaceIDs.contains($0.id) },
      themes: themes.filter { retainedSpaceIDs.contains($0.id) },
      spacePreferences: SpacePreferenceRecord.fetchAll(db).filter {
        retainedSpaceIDs.contains($0.spaceId)
      },
      localProvenance: provenance.filter { retainedSpaceIDs.contains($0.id) },
      savedRequestCollections: retainedCollections,
      savedRequests: retainedRequests,
      savedRequestCaptures: SavedRequestCaptureRecord.fetchAll(db).filter { retainedRequestIDs.contains($0.id) },
      savedRequestCollectionHeaders: SavedRequestCollectionHeaderRecord.fetchAll(db).filter {
        retainedCollectionIDs.contains($0.id)
      },
      savedRequestCollectionRefreshes: SavedRequestCollectionRefreshRecord.fetchAll(db).filter {
        retainedCollectionIDs.contains($0.id)
      },
      savedRequestCollectionAuths: SavedRequestCollectionAuthRecord.fetchAll(db).filter {
        retainedCollectionIDs.contains($0.id)
      },
      savedRequestAuths: SavedRequestAuthRecord.fetchAll(db).filter { retainedRequestIDs.contains($0.id) },
      savedRequestUncheckedRows: SavedRequestUncheckedRecord.fetchAll(db).filter {
        retainedRequestIDs.contains($0.id)
      },
      requestEnvironments: retainedEnvironments,
      requestEnvironmentSelections: RequestEnvironmentSelectionRecord.fetchAll(db).filter {
        retainedSpaceIDs.contains($0.id) && retainedEnvironmentIDs.contains($0.environmentId)
      },
      requestEnvironmentQuestions: RequestEnvironmentQuestionRecord.fetchAll(db).filter {
        retainedEnvironmentIDs.contains($0.id)
      },
      requestVariables: RequestVariableRecord.fetchAll(db).filter { variable in
        retainedSpaceIDs.contains(variable.spaceId)
          && variable.environmentId.map(retainedEnvironmentIDs.contains) != false
      },
      requestVariableSources: retainedVariableSources,
      requestVariableSourceStates: RequestVariableSourceStateRecord.fetchAll(db).filter {
        retainedVariableSourceIDs.contains($0.id)
      },
      breakpointRules: breakpointRules.filter { retainedSpaceIDs.contains($0.spaceId) },
      mapLocalRules: retainedMapLocalRules,
      mapLocalFileBindings: mapLocalFileBindings.filter { retainedMapLocalRuleIDs.contains($0.id) },
      mapLocalRuleSchemas: MapLocalRuleSchemaRecord.fetchAll(db).filter { retainedMapLocalRuleIDs.contains($0.id) },
      rewriteRules: rewriteRules.filter { retainedSpaceIDs.contains($0.spaceId) },
      ruleFolders: ruleFolders.filter { retainedSpaceIDs.contains($0.spaceId) },
      ruleDevices: RuleDeviceRecord.fetchAll(db).filter { retainedRuleItemIDs.contains($0.id) },
      mutedHosts: mutedHosts.filter { retainedSpaceIDs.contains($0.spaceId) },
      captureSpaceBindings: captureRuns.compactMap { capture in
        retainedSpaceIDs.contains(capture.spaceId)
          ? CaptureSpaceBinding(captureID: capture.id, spaceID: capture.spaceId)
          : nil
      },
    )
    try validate(envelope)
    return envelope
  }

  private static func validate(_ envelope: WorkspaceReseedEnvelope) throws {
    guard envelope.version == reseedEnvelopeVersion else {
      throw PersonalSyncConfigurationError.invalidReseedEnvelope
    }
    let spaceIDs = Set(envelope.spaces.map(\.id))
    guard spaceIDs == Set(envelope.retainedSpaceIDs) else {
      throw PersonalSyncConfigurationError.invalidReseedEnvelope
    }
    let collectionIDs = Set(envelope.savedRequestCollections.map(\.id))
    let requestIDs = Set(envelope.savedRequests.map(\.id))
    let mapLocalRuleIDs = Set(envelope.mapLocalRules.map(\.id))
    let variableSourceIDs = Set((envelope.requestVariableSources ?? []).map(\.id))
    let environmentIDs = Set((envelope.requestEnvironments ?? []).map(\.id))
    guard
      envelope.themes.allSatisfy({ spaceIDs.contains($0.id) }),
      envelope.spacePreferences.allSatisfy({ spaceIDs.contains($0.spaceId) }),
      envelope.localProvenance.allSatisfy({ spaceIDs.contains($0.id) }),
      envelope.savedRequestCollections.allSatisfy({ spaceIDs.contains($0.spaceId) }),
      envelope.savedRequests.allSatisfy({ collectionIDs.contains($0.collectionId) }),
      (envelope.savedRequestCaptures ?? []).allSatisfy({ requestIDs.contains($0.id) }),
      (envelope.savedRequestCollectionHeaders ?? []).allSatisfy({ collectionIDs.contains($0.id) }),
      (envelope.savedRequestCollectionRefreshes ?? []).allSatisfy({ collectionIDs.contains($0.id) }),
      (envelope.savedRequestCollectionAuths ?? []).allSatisfy({ collectionIDs.contains($0.id) }),
      (envelope.savedRequestAuths ?? []).allSatisfy({ requestIDs.contains($0.id) }),
      (envelope.savedRequestUncheckedRows ?? []).allSatisfy({ requestIDs.contains($0.id) }),
      (envelope.requestEnvironments ?? []).allSatisfy({ spaceIDs.contains($0.spaceId) }),
      (envelope.requestEnvironmentSelections ?? []).allSatisfy({
        spaceIDs.contains($0.id) && environmentIDs.contains($0.environmentId)
      }),
      (envelope.requestEnvironmentQuestions ?? []).allSatisfy({ environmentIDs.contains($0.id) }),
      (envelope.requestVariables ?? []).allSatisfy({ variable in
        spaceIDs.contains(variable.spaceId) && variable.environmentId.map(environmentIDs.contains) != false
      }),
      (envelope.requestVariableSources ?? []).allSatisfy({ spaceIDs.contains($0.spaceId) }),
      (envelope.requestVariableSourceStates ?? []).allSatisfy({ variableSourceIDs.contains($0.id) }),
      envelope.breakpointRules.allSatisfy({ spaceIDs.contains($0.spaceId) }),
      envelope.mapLocalRules.allSatisfy({ spaceIDs.contains($0.spaceId) }),
      envelope.mapLocalFileBindings.allSatisfy({ mapLocalRuleIDs.contains($0.id) }),
      envelope.rewriteRules.allSatisfy({ spaceIDs.contains($0.spaceId) }),
      (envelope.ruleFolders ?? []).allSatisfy({ spaceIDs.contains($0.spaceId) }),
      envelope.mutedHosts.allSatisfy({ spaceIDs.contains($0.spaceId) }),
      envelope.captureSpaceBindings.allSatisfy({ spaceIDs.contains($0.spaceID) })
    else {
      throw PersonalSyncConfigurationError.invalidReseedEnvelope
    }
  }
}

public nonisolated enum PersonalSyncAccountStatus: Equatable, Sendable {
  case checking
  case available
  case noAccount
  case restricted
  case temporarilyUnavailable
  case couldNotDetermine
  case failed(String)

  public init(_ status: CKAccountStatus) {
    switch status {
    case .available:
      self = .available
    case .noAccount:
      self = .noAccount
    case .restricted:
      self = .restricted
    case .temporarilyUnavailable:
      self = .temporarilyUnavailable
    case .couldNotDetermine:
      self = .couldNotDetermine
    @unknown default:
      self = .couldNotDetermine
    }
  }
}

public nonisolated enum PersonalSyncAccountChangeNotice: String, Equatable, Sendable {
  case signedOut
  case switchedAccounts
}

@Observable
@MainActor
public final class PersonalSyncManager: SyncEngineDelegate {
  private enum DefaultsKey {
    static let isEnabled = "personalSpaceSyncEnabled"
    static let lastSyncActivityDate = "personalSpaceSyncLastSuccessfulDate"
    static let accountChangeNotice = "personalSpaceSyncAccountChangeNotice"
    static let requiresAccountReseed = "personalSpaceSyncRequiresAccountReseed"
    static let ownedRecordsResent = "personalSpaceSyncOwnedRecordsResent.sqliteData113"
  }

  public private(set) var accountStatus: PersonalSyncAccountStatus = .checking
  public private(set) var isEnabled: Bool
  public private(set) var lastSyncActivityDate: Date?
  public private(set) var accountChangeNotice: PersonalSyncAccountChangeNotice?
  private struct Detail: LocalizedError {
    let errorDescription: String?
  }

  private var lastFailure: (any Error)?
  var configurationError: PersonalSyncConfigurationError? {
    lastFailure as? PersonalSyncConfigurationError
  }

  public var lastError: String? {
    lastFailure?.localizedDescription
  }

  public var isConfigured: Bool {
    remoteState?.isConfigured ?? (syncEngine != nil)
  }

  public var isRunning: Bool {
    remoteState?.isRunning ?? syncEngine?.isRunning ?? false
  }

  public var isSynchronizing: Bool {
    if let remoteState {
      return remoteState.isSynchronizing
    }
    guard !isFetchingQuietly else { return false }
    return syncEngine?.isSynchronizing ?? false
  }

  public var canSyncNow: Bool {
    isConfigured && canUseSynchronizedSpaces && !isSynchronizing
  }

  public var canUseSynchronizedSpaces: Bool {
    if let remoteState {
      return remoteState.canUseSynchronizedSpaces
    }
    guard isEnabled else { return false }
    return switch accountStatus {
    case .available:
      true
    case .checking:
      accountAvailabilityWasConfirmed
    case .couldNotDetermine, .failed, .noAccount, .restricted, .temporarilyUnavailable:
      false
    }
  }

  private var remoteState: SpacesSync?
  @ObservationIgnored private var remote: SyncClient?
  @ObservationIgnored private var followTask: Task<Void, Never>?
  private var isFetchingQuietly = false
  @ObservationIgnored private var remoteChangeProbe: RemoteChangeProbe?
  @ObservationIgnored private var isSuspended = false
  @ObservationIgnored private var remoteDatabaseChanged: (@MainActor () -> Void)?
  @ObservationIgnored private var syncEngine: SyncEngine?
  @ObservationIgnored private var database: (any DatabaseWriter)?
  @ObservationIgnored private var reseedLocalData: (@MainActor (SyncEngine) async throws -> Void)?
  @ObservationIgnored private let userDefaults: UserDefaults
  @ObservationIgnored private let now: @Sendable () -> Date
  @ObservationIgnored private let privateRecordExists: @Sendable (CKRecord.ID) async throws -> Bool
  @ObservationIgnored private let accountStatusProvider: @Sendable () async throws -> CKAccountStatus
  @ObservationIgnored private let synchronizeChanges: @MainActor (SyncEngine) async throws -> Void
  @ObservationIgnored private let fetchChanges: @MainActor (SyncEngine) async throws -> Void
  @ObservationIgnored private let sendChanges: @MainActor (SyncEngine) async throws -> Void
  @ObservationIgnored private let legacySharedRecordExists: @Sendable (CKRecord.ID) async throws -> Bool
  @ObservationIgnored private var sharingPreparationTask: Task<Void, any Error>?
  @ObservationIgnored private var accountChangeCleanupTask: Task<Void, Never>?
  @ObservationIgnored private var accountChangeCleanupGeneration = 0
  @ObservationIgnored private var accountEpoch: UInt = 0
  @ObservationIgnored private var isPerformingAccountReseed = false
  @ObservationIgnored private var pendingAccountChangeCleanup: (epoch: UInt, syncEngine: SyncEngine)?
  @ObservationIgnored private var backgroundReconciliationTask: Task<Void, Never>?
  @ObservationIgnored private var hasFreshSharingPreparation = false
  @ObservationIgnored private var accountAvailabilityWasConfirmed = false
  @ObservationIgnored private var hasPrepared = false
  @ObservationIgnored private var accountStatusRequestID = 0
  @ObservationIgnored private var explicitSyncOperationDepth = 0
  @ObservationIgnored private var syncOperationIsRunning = false
  @ObservationIgnored private var syncOperationWaiters: [CheckedContinuation<Void, Never>] = []
  @ObservationIgnored private var requiresAccountReseed: Bool
  @ObservationIgnored private var wasSynchronizing = false
  @ObservationIgnored private var onWillSynchronize: (@MainActor () -> Void)?
  @ObservationIgnored private var onDidSynchronize: (@MainActor () -> Void)?

  private var isPerformingExplicitSync: Bool {
    explicitSyncOperationDepth > 0
  }

  private var accountStatusAllowsInFlightOperation: Bool {
    canUseSynchronizedSpaces
  }

  public var workspaceMutationsAreBlocked: Bool {
    remoteState?.workspaceMutationsAreBlocked ?? (requiresAccountReseed || isPerformingAccountReseed)
  }

  public var isFollowingCore: Bool {
    remote != nil
  }

  public init(
    userDefaults: UserDefaults = .standard,
    now: @escaping @Sendable () -> Date = Date.init,
    accountStatusProvider: (@Sendable () async throws -> CKAccountStatus)? = nil,
    synchronizeChanges: (@MainActor (SyncEngine) async throws -> Void)? = nil,
    fetchChanges: (@MainActor (SyncEngine) async throws -> Void)? = nil,
    sendChanges: (@MainActor (SyncEngine) async throws -> Void)? = nil,
    legacySharedRecordExists: (@Sendable (CKRecord.ID) async throws -> Bool)? = nil,
    privateRecordExists: (@Sendable (CKRecord.ID) async throws -> Bool)? = nil,
  ) {
    self.userDefaults = userDefaults
    self.now = now
    self.accountStatusProvider = accountStatusProvider ?? {
      guard PersonalSyncEngine.currentProcessCanAccessContainer else {
        throw PersonalSyncConfigurationError.missingCloudKitEntitlement
      }
      return try await CKContainer(identifier: PersonalSyncEngine.containerIdentifier).accountStatus()
    }
    self.synchronizeChanges = synchronizeChanges ?? { try await $0.syncChanges() }
    self.fetchChanges = fetchChanges ?? { try await $0.fetchChanges() }
    self.sendChanges = sendChanges ?? { try await $0.sendChanges() }
    self.legacySharedRecordExists = legacySharedRecordExists ?? { recordID in
      guard PersonalSyncEngine.currentProcessCanAccessContainer else {
        throw PersonalSyncConfigurationError.missingCloudKitEntitlement
      }
      let container = CKContainer(identifier: PersonalSyncEngine.containerIdentifier)
      let database =
        switch PersonalSyncEngine.legacyMutedHostDatabaseScope(for: recordID) {
        case .private:
          container.privateCloudDatabase
        case .shared:
          container.sharedCloudDatabase
        default:
          container.sharedCloudDatabase
        }
      do {
        _ = try await database.record(for: recordID)
        return true
      } catch let error as CKError {
        switch error.code {
        case .unknownItem, .zoneNotFound:
          return false
        default:
          throw error
        }
      }
    }
    self.privateRecordExists = privateRecordExists ?? { recordID in
      guard PersonalSyncEngine.currentProcessCanAccessContainer else {
        throw PersonalSyncConfigurationError.missingCloudKitEntitlement
      }
      do {
        _ = try await CKContainer(identifier: PersonalSyncEngine.containerIdentifier)
          .privateCloudDatabase.record(for: recordID)
        return true
      } catch let error as CKError {
        switch error.code {
        case .unknownItem, .zoneNotFound:
          return false
        default:
          throw error
        }
      }
    }
    isEnabled = userDefaults.bool(forKey: DefaultsKey.isEnabled)
    lastSyncActivityDate = userDefaults.object(forKey: DefaultsKey.lastSyncActivityDate) as? Date
    requiresAccountReseed = userDefaults.bool(forKey: DefaultsKey.requiresAccountReseed)
    accountChangeNotice = userDefaults.string(forKey: DefaultsKey.accountChangeNotice)
      .flatMap(PersonalSyncAccountChangeNotice.init(rawValue:))
  }

  public func attach(
    syncEngine: SyncEngine?,
    database: (any DatabaseWriter)? = nil,
    reseedLocalData: (@MainActor (SyncEngine) async throws -> Void)? = nil,
    bootstrapError: (any Error)? = nil,
  ) {
    self.syncEngine = syncEngine
    self.database = database
    self.reseedLocalData = reseedLocalData
    lastFailure = bootstrapError
    wasSynchronizing = syncEngine?.isSynchronizing ?? false
    observeSyncActivity()
  }

  public func configureCallbacks(
    onWillSynchronize: @escaping @MainActor () -> Void,
    onDidSynchronize: @escaping @MainActor () -> Void,
  ) {
    self.onWillSynchronize = onWillSynchronize
    self.onDidSynchronize = onDidSynchronize
  }

  @discardableResult
  public func fetchRemoteChanges() async -> Bool {
    if let remote {
      guard await remote.fetchRemoteChanges(), self.remote != nil else { return false }
      remoteDatabaseChanged?()
      onDidSynchronize?()
      return true
    }
    guard runsItsEngine, isEnabled, canUseSynchronizedSpaces, !workspaceMutationsAreBlocked else { return false }
    guard let syncEngine, syncEngine.isRunning, let database else { return false }
    guard !syncOperationIsRunning, !syncEngine.isSynchronizing, !wasSynchronizing else { return false }

    return await withSerializedSyncOperation {
      let expectedAccountEpoch = accountEpoch
      isFetchingQuietly = true
      defer {
        isFetchingQuietly = false
        wasSynchronizing = syncEngine.isSynchronizing
      }
      do {
        let before = try await RemoteChangeProbe.read(database, since: remoteChangeProbe)
        try? await fetchChanges(syncEngine)
        let after = try await RemoteChangeProbe.read(database, since: before)
        remoteChangeProbe = after
        guard after.differs(from: before) else { return false }
      } catch {
        return false
      }
      do {
        try ensureAccountOperationIsCurrent(expectedAccountEpoch)
        try await reconcilePrivateWorkspaceToFixedPoint(
          using: syncEngine,
          database: database,
          accountEpoch: expectedAccountEpoch,
          removeOrphanedPrivateRows: false,
        )
        try ensureAccountOperationIsCurrent(expectedAccountEpoch)
        recordSuccessfulSyncActivity()
        lastFailure = nil
      } catch {
        lastFailure = error
      }
      onDidSynchronize?()
      return true
    }
  }

  public func follow(_ remote: SyncClient?, databaseChanged: (@MainActor () -> Void)? = nil) async {
    followTask?.cancel()
    followTask = nil
    self.remote = remote
    remoteDatabaseChanged = remote == nil ? nil : databaseChanged
    guard let remote else {
      guard remoteState != nil else { return }
      remoteState = nil
      isEnabled = userDefaults.bool(forKey: DefaultsKey.isEnabled)
      lastSyncActivityDate = userDefaults.object(forKey: DefaultsKey.lastSyncActivityDate) as? Date
      requiresAccountReseed = userDefaults.bool(forKey: DefaultsKey.requiresAccountReseed)
      accountChangeNotice = userDefaults.string(forKey: DefaultsKey.accountChangeNotice)
        .flatMap(PersonalSyncAccountChangeNotice.init(rawValue:))
      lastFailure = nil
      wasSynchronizing = syncEngine?.isSynchronizing ?? false
      hasPrepared = false
      await prepare()
      return
    }
    syncEngine?.stop()
    wasSynchronizing = false
    remoteState = SpacesSync(self)
    followTask = Task { [weak self] in
      for await state in await remote.states() {
        guard !Task.isCancelled else { return }
        self?.show(state)
      }
    }
  }

  private func show(_ state: SpacesSync) {
    guard remote != nil else { return }
    accountStatus = PersonalSyncAccountStatus(state.accountStatus)
    isEnabled = state.isEnabled
    lastSyncActivityDate = state.lastSyncActivityDate
    accountChangeNotice = state.accountChange.map(PersonalSyncAccountChangeNotice.init)
    if let code = state.lastErrorCode, let issue = PersonalSyncConfigurationError(rawValue: code) {
      lastFailure = issue
    } else {
      lastFailure = state.lastError.map { Detail(errorDescription: $0) }
    }
    remoteState = state
    if wasSynchronizing || state.isSynchronizing {
      remoteDatabaseChanged?()
    }
    if !wasSynchronizing, state.isSynchronizing {
      onWillSynchronize?()
    }
    if wasSynchronizing, !state.isSynchronizing {
      onDidSynchronize?()
    }
    wasSynchronizing = state.isSynchronizing
  }

  public func suspend() {
    isSuspended = true
    syncEngine?.stop()
  }

  public func resume() async {
    guard isSuspended else { return }
    isSuspended = false
    hasPrepared = false
    await prepare()
  }

  private var runsItsEngine: Bool {
    remote == nil && !isSuspended
  }

  public func prepare() async {
    guard runsItsEngine else { return }
    guard !hasPrepared else { return }
    hasPrepared = true
    await refreshLatestAccountStatus()
    if requiresAccountReseed, let syncEngine {
      scheduleAccountChangeCleanup(using: syncEngine, epoch: accountEpoch)
      await waitForAccountChangeCleanup()
    }
    guard isEnabled else { return }
    if accountStatus == .noAccount, let syncEngine {
      preserveLocalDataAfterAccountChange(.signedOut, syncEngine: syncEngine)
      await waitForAccountChangeCleanup()
      return
    }
    _ = await startAndSynchronizeIfPossible()
  }

  @discardableResult
  public func refreshAccountStatus() async -> Bool {
    if let remote {
      await remote.refreshAccountStatus()
      return true
    }
    accountStatusRequestID &+= 1
    let requestID = accountStatusRequestID
    accountStatus = .checking
    do {
      let status = try await PersonalSyncAccountStatus(accountStatusProvider())
      guard requestID == accountStatusRequestID else { return false }
      accountStatus = status
      if case .available = accountStatus {
        accountAvailabilityWasConfirmed = true
        lastFailure = nil
      } else {
        accountAvailabilityWasConfirmed = false
      }
    } catch {
      guard requestID == accountStatusRequestID else { return false }
      accountStatus = .failed(error.localizedDescription)
      accountAvailabilityWasConfirmed = false
      lastFailure = error
    }
    return true
  }

  public func setEnabled(_ enabled: Bool) async {
    if let remote {
      _ = await remote.setEnabled(enabled)
      return
    }
    guard enabled != isEnabled else { return }
    if !enabled, await hasSharedSpaces() {
      lastFailure = PersonalSyncConfigurationError.sharingPreventsDisablingSync
      return
    }
    isEnabled = enabled
    userDefaults.set(enabled, forKey: DefaultsKey.isEnabled)

    guard enabled else {
      syncEngine?.stop()
      lastFailure = nil
      return
    }

    await refreshLatestAccountStatus()
    guard isEnabled else { return }
    _ = await startAndSynchronizeIfPossible()
  }

  @discardableResult
  public func syncNow() async -> Bool {
    if let remote {
      return await remote.syncNow()
    }
    guard syncEngine != nil else {
      if lastFailure == nil {
        lastFailure = PersonalSyncConfigurationError.missingSyncEngine
      }
      return false
    }
    guard isEnabled else {
      lastFailure = PersonalSyncConfigurationError.syncDisabled
      return false
    }
    guard canUseSynchronizedSpaces else {
      lastFailure = PersonalSyncConfigurationError.signInToSync
      return false
    }

    return await startAndSynchronizeIfPossible()
  }

  public func prepareForSharing() async throws {
    if let sharingPreparationTask {
      return try await sharingPreparationTask.value
    }
    let task = Task { @MainActor [self] in
      try await performSharingPreparation()
    }
    sharingPreparationTask = task
    defer { sharingPreparationTask = nil }
    try await task.value
  }

  public func createShare(for record: SpaceRecord) async throws -> SharedRecord {
    guard record.id != Space.defaultID else {
      throw PersonalSyncConfigurationError.defaultSpaceCannotBeShared
    }
    if !hasFreshSharingPreparation {
      try await prepareForSharing()
    }
    await waitForAccountChangeCleanup()
    return try await withSerializedSyncOperation {
      let expectedAccountEpoch = accountEpoch
      hasFreshSharingPreparation = false
      let (syncEngine, database) = try await operationalSyncContext()
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      return try await withSynchronizationCallbacks {
        try await synchronizeChanges(syncEngine)
        try ensureAccountOperationIsCurrent(expectedAccountEpoch)
        try await reconcilePrivateWorkspaceToFixedPoint(
          using: syncEngine,
          database: database,
          accountEpoch: expectedAccountEpoch,
        )
        try ensureAccountOperationIsCurrent(expectedAccountEpoch)
        let sharedRecord = try await syncEngine.share(record: record) { share in
          share.publicPermission = .none
          share[CKShare.SystemFieldKey.title] = record.name as any CKRecordValue
        }
        try ensureAccountOperationIsCurrent(expectedAccountEpoch)
        try await refreshAfterSharingCore(
          syncEngine: syncEngine,
          accountEpoch: expectedAccountEpoch,
        )
        return sharedRecord
      }
    }
  }

  public func existingShare(for spaceID: UUID) async throws -> CKShare? {
    guard let database else {
      throw PersonalSyncConfigurationError.missingDatabase
    }
    guard
      let record = try await database.read({ db in
        try SpaceRecord.find(spaceID).fetchOne(db)
      })
    else { return nil }
    return try await database.read { db in
      guard
        let metadata = try SyncMetadata.find(record.syncMetadataID).fetchOne(db),
        !metadata._isDeleted
      else { return nil }
      return metadata.share
    }
  }

  public func acceptShare(metadata: CKShare.Metadata) async throws {
    await waitForAccountChangeCleanup()
    try await withSerializedSyncOperation {
      let expectedAccountEpoch = accountEpoch
      guard let database else {
        throw PersonalSyncConfigurationError.missingDatabase
      }
      let invitation = try validateInvitationMetadata(metadata)
      _ = try PersonalSyncEngine.invitationAction(
        participantStatus: metadata.participantStatus,
        participantRole: metadata.participantRole,
        participantPermission: metadata.participantPermission,
        publicPermission: metadata.share.publicPermission,
        isDuplicate: false,
      )
      let (syncEngine, _) = try await operationalSyncContext()
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      try await withSynchronizationCallbacks {
        try await synchronizeBeforeAcceptingShareCore(
          using: syncEngine,
          accountEpoch: expectedAccountEpoch,
        )
        try ensureAccountOperationIsCurrent(expectedAccountEpoch)
        let isDuplicate = try await PersonalSyncEngine.invitationIsDuplicate(
          spaceID: invitation.spaceID,
          rootRecordID: invitation.rootRecordID,
          database: database,
        )
        try ensureAccountOperationIsCurrent(expectedAccountEpoch)
        let invitationAction = try PersonalSyncEngine.invitationAction(
          participantStatus: metadata.participantStatus,
          participantRole: metadata.participantRole,
          participantPermission: metadata.participantPermission,
          publicPermission: metadata.share.publicPermission,
          isDuplicate: isDuplicate,
        )
        if invitationAction == .accept {
          try await syncEngine.acceptShare(metadata: metadata)
          try ensureAccountOperationIsCurrent(expectedAccountEpoch)
          try await refreshAfterSharingCore(
            syncEngine: syncEngine,
            accountEpoch: expectedAccountEpoch,
          )
        }
      }
    }
  }

  public func stopSharing(for record: SpaceRecord) async throws {
    await waitForAccountChangeCleanup()
    try await withSerializedSyncOperation {
      let expectedAccountEpoch = accountEpoch
      let (syncEngine, _) = try await operationalSyncContext()
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      try await withSynchronizationCallbacks {
        try await syncEngine.unshare(record: record)
        try ensureAccountOperationIsCurrent(expectedAccountEpoch)
        try await refreshAfterSharingCore(
          syncEngine: syncEngine,
          accountEpoch: expectedAccountEpoch,
        )
      }
    }
  }

  public func refreshAfterSharing() async throws {
    await waitForAccountChangeCleanup()
    try await withSerializedSyncOperation {
      let expectedAccountEpoch = accountEpoch
      let (syncEngine, _) = try await operationalSyncContext()
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      try await withSynchronizationCallbacks {
        try await refreshAfterSharingCore(
          syncEngine: syncEngine,
          accountEpoch: expectedAccountEpoch,
        )
      }
    }
  }

  public func dismissAccountChangeNotice() {
    accountChangeNotice = nil
    if let remote {
      remote.dismissAccountChange()
      return
    }
    userDefaults.removeObject(forKey: DefaultsKey.accountChangeNotice)
  }

  public func dismissError() {
    lastFailure = nil
    remote?.dismissError()
  }

  public nonisolated func syncEngine(
    _ syncEngine: SyncEngine,
    accountChanged changeType: CKSyncEngine.Event.AccountChange.ChangeType,
  ) async {
    await accountChanged(changeType, syncEngine: syncEngine)
  }

  public nonisolated func syncEngine(_: SyncEngine, quotaExceeded: Bool, scope _: CKDatabase.Scope) {
    Task { @MainActor in quotaExceededChanged(quotaExceeded) }
  }

  private func quotaExceededChanged(_ isExceeded: Bool) {
    if isExceeded {
      lastFailure = PersonalSyncConfigurationError.storageFull
    } else if configurationError == .storageFull {
      lastFailure = nil
    }
  }

  private func accountChanged(
    _ changeType: CKSyncEngine.Event.AccountChange.ChangeType,
    syncEngine: SyncEngine,
  ) async {
    switch changeType {
    case .signIn:
      accountStatusRequestID &+= 1
      hasFreshSharingPreparation = false
      accountStatus = .available
      accountAvailabilityWasConfirmed = true
      if requiresAccountReseed, !isPerformingAccountReseed, accountChangeCleanupTask == nil {
        scheduleAccountChangeCleanup(using: syncEngine, epoch: accountEpoch)
      }
      if isEnabled {
        Task.detached { [self] in
          _ = await startAndSynchronizeIfPossible()
        }
      }

    case .signOut:
      preserveLocalDataAfterAccountChange(.signedOut, syncEngine: syncEngine)

    case .switchAccounts:
      preserveLocalDataAfterAccountChange(.switchedAccounts, syncEngine: syncEngine)

    @unknown default:
      break
    }
  }

  private func withSerializedSyncOperation<T>(
    _ operation: @MainActor () async throws -> T
  ) async rethrows -> T {
    await acquireSyncOperation()
    explicitSyncOperationDepth += 1
    defer {
      explicitSyncOperationDepth -= 1
      releaseSyncOperation()
    }
    return try await operation()
  }

  private func withSynchronizationCallbacks<T>(
    _ operation: @MainActor () async throws -> T
  ) async rethrows -> T {
    onWillSynchronize?()
    defer { onDidSynchronize?() }
    return try await operation()
  }

  private func acquireSyncOperation() async {
    guard syncOperationIsRunning else {
      syncOperationIsRunning = true
      return
    }
    await withCheckedContinuation { continuation in
      syncOperationWaiters.append(continuation)
    }
  }

  private func releaseSyncOperation() {
    guard !syncOperationWaiters.isEmpty else {
      syncOperationIsRunning = false
      return
    }
    syncOperationWaiters.removeFirst().resume()
  }

  public func waitForAccountChangeCleanup() async {
    while let accountChangeCleanupTask {
      await accountChangeCleanupTask.value
    }
  }

  private func ensureAccountOperationIsCurrent(_ epoch: UInt) throws {
    guard
      epoch == accountEpoch,
      isEnabled,
      accountStatusAllowsInFlightOperation
    else {
      throw PersonalSyncConfigurationError.iCloudAccountUnavailable
    }
  }

  @discardableResult
  private func startAndSynchronizeIfPossible() async -> Bool {
    await waitForAccountChangeCleanup()
    return await withSerializedSyncOperation {
      guard runsItsEngine else { return false }
      guard isEnabled else { return false }
      guard canUseSynchronizedSpaces else { return false }
      guard let syncEngine else {
        if lastFailure == nil {
          lastFailure = PersonalSyncConfigurationError.missingSyncEngine
        }
        return false
      }
      let expectedAccountEpoch = accountEpoch

      return await withSynchronizationCallbacks {
        do {
          try await performAccountReseedIfNeeded(using: syncEngine)
          do {
            try ensureAccountOperationIsCurrent(expectedAccountEpoch)
          } catch {
            syncEngine.stop()
            return false
          }
          guard runsItsEngine else { return false }
          try await syncEngine.start()
          do {
            try ensureAccountOperationIsCurrent(expectedAccountEpoch)
          } catch {
            syncEngine.stop()
            return false
          }
          guard runsItsEngine else {
            syncEngine.stop()
            return false
          }
          return await synchronize(
            using: syncEngine,
            accountEpoch: expectedAccountEpoch,
          )
        } catch {
          lastFailure = error
          return false
        }
      }
    }
  }

  private func performSharingPreparation() async throws {
    await waitForAccountChangeCleanup()
    try await withSerializedSyncOperation {
      try await withSynchronizationCallbacks {
        try await performSharingPreparationCore()
      }
    }
  }

  private func performSharingPreparationCore() async throws {
    let expectedAccountEpoch = accountEpoch
    let (syncEngine, database) = try await operationalSyncContext()
    try ensureAccountOperationIsCurrent(expectedAccountEpoch)
    try await database.write { db in
      try WorkspaceSharingMigrationRecord.upsert {
        WorkspaceSharingMigrationRecord(
          id: WorkspaceSharingMigrationRecord.singletonID,
          version: WorkspaceSharingMigrationRecord.currentVersion,
          stateRawValue: "preparing",
        )
      }
      .execute(db)
    }

    try await fetchChanges(syncEngine)
    try ensureAccountOperationIsCurrent(expectedAccountEpoch)
    try await reconcilePrivateWorkspaceToFixedPoint(
      using: syncEngine,
      database: database,
      accountEpoch: expectedAccountEpoch,
    )
    try ensureAccountOperationIsCurrent(expectedAccountEpoch)

    try await database.write { db in
      try WorkspaceSharingMigrationRecord.upsert {
        WorkspaceSharingMigrationRecord(
          id: WorkspaceSharingMigrationRecord.singletonID,
          version: WorkspaceSharingMigrationRecord.currentVersion,
          stateRawValue: "complete",
        )
      }
      .execute(db)
    }
    try ensureAccountOperationIsCurrent(expectedAccountEpoch)
    recordSuccessfulSyncActivity()
    lastFailure = nil
    hasFreshSharingPreparation = true
  }

  private func operationalSyncContext() async throws -> (SyncEngine, any DatabaseWriter) {
    guard let syncEngine else {
      throw PersonalSyncConfigurationError.missingSyncEngine
    }
    guard let database else {
      throw PersonalSyncConfigurationError.missingDatabase
    }
    guard runsItsEngine else {
      throw PersonalSyncConfigurationError.syncRunsElsewhere
    }

    if !isEnabled {
      isEnabled = true
      userDefaults.set(true, forKey: DefaultsKey.isEnabled)
    }
    await refreshLatestAccountStatus()
    guard isEnabled, accountStatus == .available else {
      throw PersonalSyncConfigurationError.iCloudAccountUnavailable
    }
    try await performAccountReseedIfNeeded(using: syncEngine)
    guard isEnabled, accountStatus == .available else {
      syncEngine.stop()
      throw PersonalSyncConfigurationError.iCloudAccountUnavailable
    }
    try await syncEngine.start()
    return (syncEngine, database)
  }

  private func performAccountReseedIfNeeded(using syncEngine: SyncEngine) async throws {
    guard requiresAccountReseed else { return }
    let reseedEpoch = accountEpoch
    try await reseedAccountLocalData(using: syncEngine)
    markAccountChangeCleanupSucceeded(epoch: reseedEpoch)
  }

  private func reseedAccountLocalData(using syncEngine: SyncEngine) async throws {
    guard let reseedLocalData else {
      throw PersonalSyncConfigurationError.missingReseedOperation
    }
    isPerformingAccountReseed = true
    defer { isPerformingAccountReseed = false }
    try await reseedLocalData(syncEngine)
  }

  @discardableResult
  private func markAccountChangeCleanupSucceeded(epoch: UInt) -> Bool {
    guard epoch == accountEpoch else { return false }
    requiresAccountReseed = false
    userDefaults.set(false, forKey: DefaultsKey.requiresAccountReseed)
    return true
  }

  private func reconcilePrivateWorkspaceToFixedPoint(
    using syncEngine: SyncEngine,
    database: any DatabaseWriter,
    accountEpoch expectedAccountEpoch: UInt,
    removeOrphanedPrivateRows: Bool = true,
  ) async throws {
    for _ in 0 ..< 8 {
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      let changed = try await PersonalSyncEngine.reconcilePrivateWorkspaceState(
        database: database,
        removeOrphanedPrivateRows: removeOrphanedPrivateRows,
      )
      let hasPendingLegacyCleanup = try await PersonalSyncEngine.reconcileLegacyMutedHostCleanup(
        database: database,
        recordExists: legacySharedRecordExists,
      )
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      if !changed, !hasPendingLegacyCleanup {
        guard
          try await PersonalSyncEngine.privateMutedHostsAreReady(
            database: database,
            allowOrphanedPrivateRows: !removeOrphanedPrivateRows,
          )
        else {
          hasFreshSharingPreparation = false
          throw PersonalSyncConfigurationError.privateWorkspaceMigrationIncomplete
        }
        return
      }
      hasFreshSharingPreparation = false
      try await sendChanges(syncEngine)
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      try await fetchChanges(syncEngine)
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
    }
    hasFreshSharingPreparation = false
    throw PersonalSyncConfigurationError.privateWorkspaceMigrationIncomplete
  }

  private func refreshAfterSharingCore(
    syncEngine: SyncEngine,
    accountEpoch expectedAccountEpoch: UInt,
  ) async throws {
    guard let database else {
      throw PersonalSyncConfigurationError.missingDatabase
    }
    hasFreshSharingPreparation = false
    try ensureAccountOperationIsCurrent(expectedAccountEpoch)
    try await fetchChanges(syncEngine)
    try ensureAccountOperationIsCurrent(expectedAccountEpoch)
    try await reconcilePrivateWorkspaceToFixedPoint(
      using: syncEngine,
      database: database,
      accountEpoch: expectedAccountEpoch,
    )
    try ensureAccountOperationIsCurrent(expectedAccountEpoch)
    recordSuccessfulSyncActivity()
    lastFailure = nil
  }

  public func synchronizeBeforeAcceptingShare() async throws {
    await waitForAccountChangeCleanup()
    try await withSerializedSyncOperation {
      let (operationalSyncEngine, _) = try await operationalSyncContext()
      let expectedAccountEpoch = accountEpoch
      try await withSynchronizationCallbacks {
        try await synchronizeBeforeAcceptingShareCore(
          using: operationalSyncEngine,
          accountEpoch: expectedAccountEpoch,
        )
      }
    }
  }

  private func synchronizeBeforeAcceptingShareCore(
    using syncEngine: SyncEngine,
    accountEpoch expectedAccountEpoch: UInt,
  ) async throws {
    guard let database else {
      throw PersonalSyncConfigurationError.missingDatabase
    }
    defer { wasSynchronizing = syncEngine.isSynchronizing }
    do {
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      try await synchronizeChanges(syncEngine)
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      try await reconcilePrivateWorkspaceToFixedPoint(
        using: syncEngine,
        database: database,
        accountEpoch: expectedAccountEpoch,
      )
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      recordSuccessfulSyncActivity()
      lastFailure = nil
    } catch {
      lastFailure = error
      throw error
    }
  }

  private func validateInvitationMetadata(
    _ metadata: CKShare.Metadata
  ) throws -> (spaceID: UUID, rootRecordID: CKRecord.ID) {
    guard metadata.containerIdentifier == PersonalSyncEngine.containerIdentifier else {
      throw PersonalSyncConfigurationError.wrongShareContainer
    }
    guard let rootRecordID = metadata.hierarchicalRootRecordID else {
      throw PersonalSyncConfigurationError.invalidSharedSpace
    }
    let suffix = ":spaceRecords"
    let recordName = rootRecordID.recordName
    guard recordName.hasSuffix(suffix) else {
      throw PersonalSyncConfigurationError.invalidSharedSpace
    }
    let spaceIDText = String(recordName.dropLast(suffix.count))
    guard let spaceID = UUID(uuidString: spaceIDText) else {
      throw PersonalSyncConfigurationError.invalidSharedSpace
    }
    guard spaceID != Space.defaultID else {
      throw PersonalSyncConfigurationError.invalidSharedSpace
    }

    return (spaceID, rootRecordID)
  }

  private func hasSharedSpaces() async -> Bool {
    guard let database else { return false }
    do {
      return try await database.read { db in
        try SyncMetadata
          .where { $0.recordType.eq("spaceRecords") }
          .fetchAll(db)
          .contains {
            !$0._isDeleted && ($0.ownerName != CKCurrentUserDefaultName || $0.share != nil)
          }
      }
    } catch {
      lastFailure = error
      return true
    }
  }

  @discardableResult
  private func synchronize(
    using syncEngine: SyncEngine,
    accountEpoch expectedAccountEpoch: UInt,
  ) async -> Bool {
    defer { wasSynchronizing = syncEngine.isSynchronizing }
    do {
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      try await syncEngine.start()
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      try await synchronizeChanges(syncEngine)
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      if let database {
        try await reconcilePrivateWorkspaceToFixedPoint(
          using: syncEngine,
          database: database,
          accountEpoch: expectedAccountEpoch,
        )
        try ensureAccountOperationIsCurrent(expectedAccountEpoch)
        await restoreSpacesMissingFromServer(using: syncEngine, database: database)
        try ensureAccountOperationIsCurrent(expectedAccountEpoch)
        try await resendOwnedRecordsIfNeeded(using: syncEngine, database: database)
      }
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      recordSuccessfulSyncActivity()
      lastFailure = nil
      return true
    } catch {
      lastFailure = error
      return false
    }
  }

  private func resendOwnedRecordsIfNeeded(using syncEngine: SyncEngine, database: any DatabaseWriter) async throws {
    guard !userDefaults.bool(forKey: DefaultsKey.ownedRecordsResent) else { return }
    var parents: Set<PersonalSyncEngine.RecordKey>?
    for _ in 0 ..< 8 {
      let keys = try await PersonalSyncEngine.markOwnedRecordsChanged(under: parents, database: database)
      guard !keys.isEmpty else { break }
      try await sendChanges(syncEngine)
      try await sendChanges(syncEngine)
      parents = Set(keys)
    }
    userDefaults.set(true, forKey: DefaultsKey.ownedRecordsResent)
  }

  // CloudKit: refuses every record under a Space it doesn't have, and SQLiteData then deletes the row here.
  private func restoreSpacesMissingFromServer(using syncEngine: SyncEngine, database: any DatabaseWriter) async {
    do {
      var missing = [PersonalSyncEngine.RecordKey]()
      for (key, recordID) in try await PersonalSyncEngine.ownedSpacesOnServer(database: database) {
        if try await !privateRecordExists(recordID) {
          missing.append(key)
        }
      }
      guard !missing.isEmpty else { return }
      Self.logger.notice("Restoring \(missing.count, privacy: .public) Space record(s) iCloud no longer has")
      try await PersonalSyncEngine.forgetServerCopies(of: missing, database: database)
      try await sendChanges(syncEngine)
      var parents = Set(missing)
      for _ in 0 ..< 8 {
        let children = try await PersonalSyncEngine.forgetServerCopies(under: parents, database: database)
        guard !children.isEmpty else { break }
        try await sendChanges(syncEngine)
        try await sendChanges(syncEngine)
        parents = Set(children)
      }
    } catch {
      Self.logger.error("Couldn't check the Spaces in iCloud: \(error.localizedDescription, privacy: .public)")
    }
  }

  private static let logger: Logger = .init(subsystem: "com.whitehyun.Lens", category: "PersonalSync")

  private func refreshLatestAccountStatus() async {
    while await !refreshAccountStatus() {
    }
  }

  private func preserveLocalDataAfterAccountChange(
    _ notice: PersonalSyncAccountChangeNotice,
    syncEngine: SyncEngine,
  ) {
    accountStatusRequestID &+= 1
    accountEpoch &+= 1
    hasFreshSharingPreparation = false
    let cleanupEpoch = accountEpoch
    syncEngine.stop()
    isEnabled = false
    userDefaults.set(false, forKey: DefaultsKey.isEnabled)
    requiresAccountReseed = true
    userDefaults.set(true, forKey: DefaultsKey.requiresAccountReseed)
    accountStatus = notice == .signedOut ? .noAccount : .couldNotDetermine
    accountAvailabilityWasConfirmed = false
    accountChangeNotice = notice
    userDefaults.set(notice.rawValue, forKey: DefaultsKey.accountChangeNotice)
    lastFailure = nil
    onDidSynchronize?()
    scheduleAccountChangeCleanup(using: syncEngine, epoch: cleanupEpoch)
  }

  private func scheduleAccountChangeCleanup(using syncEngine: SyncEngine, epoch: UInt) {
    pendingAccountChangeCleanup = (epoch, syncEngine)
    startPendingAccountChangeCleanupIfNeeded()
  }

  private func startPendingAccountChangeCleanupIfNeeded() {
    guard accountChangeCleanupTask == nil else { return }
    guard let pendingAccountChangeCleanup else { return }
    self.pendingAccountChangeCleanup = nil
    accountChangeCleanupGeneration &+= 1
    let generation = accountChangeCleanupGeneration
    accountChangeCleanupTask = Task.detached { [weak self] in
      guard let self else { return }
      await withSerializedSyncOperation {
        await self.purgeParticipantDataAfterAccountChange(
          using: pendingAccountChangeCleanup.syncEngine,
          epoch: pendingAccountChangeCleanup.epoch,
        )
      }
      await accountChangeCleanupFinished(generation: generation)
    }
  }

  private func accountChangeCleanupFinished(generation: Int) {
    guard accountChangeCleanupGeneration == generation else { return }
    accountChangeCleanupTask = nil
    startPendingAccountChangeCleanupIfNeeded()
  }

  private func purgeParticipantDataAfterAccountChange(
    using syncEngine: SyncEngine,
    epoch: UInt,
  ) async {
    defer { syncEngine.stop() }
    onWillSynchronize?()
    defer { onDidSynchronize?() }
    do {
      try await reseedAccountLocalData(using: syncEngine)
      if markAccountChangeCleanupSucceeded(epoch: epoch) {
        lastFailure = nil
      }
    } catch {
      lastFailure = error
    }
  }

  private func recordSuccessfulSyncActivity() {
    let date = now()
    lastSyncActivityDate = date
    userDefaults.set(date, forKey: DefaultsKey.lastSyncActivityDate)
    dismissAccountChangeNotice()
  }

  private func observeSyncActivity() {
    guard let syncEngine else { return }
    withObservationTracking {
      _ = syncEngine.isSynchronizing
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        self?.syncActivityChanged()
      }
    }
  }

  private func syncActivityChanged() {
    if remote == nil {
      let isSynchronizing = syncEngine?.isSynchronizing ?? false
      handleSyncActivityTransition(to: isSynchronizing)
    }
    observeSyncActivity()
  }

  public func handleSyncActivityTransition(to isSynchronizing: Bool) {
    if !wasSynchronizing, isSynchronizing, !isPerformingExplicitSync {
      onWillSynchronize?()
    }
    if wasSynchronizing, !isSynchronizing, !isPerformingExplicitSync {
      scheduleBackgroundReconciliation()
    }
    wasSynchronizing = isSynchronizing
  }

  public func waitForBackgroundReconciliation() async {
    while let backgroundReconciliationTask {
      await backgroundReconciliationTask.value
    }
  }

  private func scheduleBackgroundReconciliation() {
    guard backgroundReconciliationTask == nil, let syncEngine else { return }
    backgroundReconciliationTask = Task { @MainActor [weak self] in
      guard let self else { return }
      await withSerializedSyncOperation {
        await performBackgroundReconciliation(using: syncEngine)
      }
    }
  }

  private func performBackgroundReconciliation(using syncEngine: SyncEngine) async {
    defer {
      wasSynchronizing = syncEngine.isSynchronizing
      backgroundReconciliationTask = nil
    }

    do {
      let expectedAccountEpoch = accountEpoch
      guard isEnabled, accountStatusAllowsInFlightOperation else {
        onDidSynchronize?()
        return
      }
      if let database {
        try await reconcilePrivateWorkspaceToFixedPoint(
          using: syncEngine,
          database: database,
          accountEpoch: expectedAccountEpoch,
          removeOrphanedPrivateRows: false,
        )
      }
      try ensureAccountOperationIsCurrent(expectedAccountEpoch)
      recordSuccessfulSyncActivity()
      onDidSynchronize?()
      lastFailure = nil
    } catch {
      onDidSynchronize?()
      lastFailure = error
    }
  }
}

public nonisolated enum PersonalSyncConfigurationError: String, CatalogError, Codable {
  case sharingPreventsDisablingSync
  case syncDisabled
  case signInToSync
  case storageFull
  case unreadableShare
  case defaultSpaceCannotBeShared
  case iCloudAccountUnavailable
  case invalidReseedEnvelope
  case invalidSharedSpace
  case missingDatabase
  case missingCloudKitEntitlement
  case missingReseedOperation
  case missingSyncEngine
  case privateWorkspaceMigrationIncomplete
  case sharedSpaceCollision
  case syncRunsElsewhere
  case wrongShareContainer

  public func description(in locale: Locale) -> String {
    switch self {
    case .sharingPreventsDisablingSync:
      catalogText("Leave or stop sharing every shared Space before turning off iCloud sync.", in: locale)
    case .syncDisabled:
      catalogText("Turn on Personal Space sync first.", in: locale)
    case .signInToSync:
      catalogText("Sign in to iCloud before synchronizing Personal Spaces.", in: locale)
    case .storageFull:
      catalogText("iCloud storage is full. Lens will sync again once there's space.", in: locale)
    case .unreadableShare:
      catalogText("The CloudKit share couldn't be read. Synchronize and try again.", in: locale)
    case .syncRunsElsewhere:
      catalogText("iCloud sync is running in another part of Lens. Try again in a moment.", in: locale)
    case .defaultSpaceCannotBeShared:
      catalogText("The Default Space cannot be shared.", in: locale)
    case .iCloudAccountUnavailable:
      catalogText("Sign in to iCloud before sharing a Space.", in: locale)
    case .invalidReseedEnvelope:
      catalogText("The local Workspace recovery plan is invalid.", in: locale)
    case .invalidSharedSpace:
      catalogText("This invitation does not contain a valid Lens Space.", in: locale)
    case .missingDatabase:
      catalogText("The Workspace database is not available.", in: locale)
    case .missingCloudKitEntitlement:
      catalogText("This build is not signed for the Lens CloudKit container.", in: locale)
    case .missingReseedOperation:
      catalogText("Local Personal Spaces could not be prepared for the current iCloud account.", in: locale)
    case .missingSyncEngine:
      catalogText("CloudKit sync could not be configured for this build.", in: locale)
    case .privateWorkspaceMigrationIncomplete:
      catalogText("Private Workspace data is still being prepared. Retry after iCloud sync completes.", in: locale)
    case .sharedSpaceCollision:
      catalogText("A different local or shared Space already uses this invitation's identifier.", in: locale)
    case .wrongShareContainer:
      catalogText("This invitation belongs to a different iCloud container.", in: locale)
    }
  }
}
