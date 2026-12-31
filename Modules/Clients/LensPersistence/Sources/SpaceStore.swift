import CloudKit
import Foundation
import LensDatabase
import LensFoundation
import os.log
import SpaceAccessClient
import SpaceManagementClient
import SQLiteData
import StructuredQueries

public nonisolated struct SpaceStore: Sendable {
  private let database: any DatabaseWriter
  private nonisolated static let logger: Logger = .init(
    subsystem: "com.whitehyun.Lens",
    category: "SpaceStore",
  )

  public init(database: any DatabaseWriter) {
    self.database = database
  }

  public func loadSpaces() -> [Space] {
    do {
      return try reloadSpaces()
    } catch {
      Self.logger.error("Failed to load spaces: \(error)")
      return []
    }
  }

  public func reloadSpaces() throws -> [Space] {
    try database.read { db in
      try Self.spaces(db: db)
    }
  }

  public func saveSpace(_ space: Space) {
    do {
      try saveSpaceMetadata(space)
    } catch {
      Self.logger.error("Failed to save space: \(error)")
    }
  }

  @discardableResult
  public func saveSpaceMetadata(_ space: Space) throws -> Space {
    try database.write { db in
      let existing = try SpaceRecord.find(space.id).fetchOne(db)
      var record = SpaceRecord(from: space)
      if let existing {
        guard try Self.workspaceIsWritable(spaceID: space.id, db: db) else {
          throw SpacePersistenceError.workspaceReadOnly
        }
        record.sortOrder = existing.sortOrder
        record.isShared = existing.isShared
      }
      if existing != record {
        try SpaceRecord.upsert { record }.execute(db)
      }

      let preference = SpacePreferenceRecord(spaceId: space.id, sortOrder: space.sortOrder)
      if try SpacePreferenceRecord.find(space.id).fetchOne(db) != preference {
        try SpacePreferenceRecord.upsert { preference }.execute(db)
      }
      if existing == nil, space.id != Space.defaultID {
        try LocalSpaceProvenanceRecord.upsert {
          LocalSpaceProvenanceRecord(id: space.id)
        }
        .execute(db)
      }
      guard let committed = try Self.space(id: space.id, db: db) else {
        throw SpacePersistenceError.spaceUnavailable
      }
      return committed
    }
  }

  public func createPersonalSpace(_ space: Space, themeData: Data) throws -> Space {
    try database.write { db in
      guard try SpaceRecord.find(space.id).fetchOne(db) == nil else {
        throw SpacePersistenceError.spaceUnavailable
      }
      try SpaceRecord.insert { SpaceRecord(from: space) }.execute(db)
      try SpacePreferenceRecord.insert {
        SpacePreferenceRecord(spaceId: space.id, sortOrder: space.sortOrder)
      }.execute(db)
      try LocalSpaceProvenanceRecord.insert { LocalSpaceProvenanceRecord(id: space.id) }.execute(db)
      try SpaceThemeRecord.insert { SpaceThemeRecord(id: space.id, themeData: themeData) }.execute(db)
      guard let committed = try Self.space(id: space.id, db: db) else {
        throw SpacePersistenceError.spaceUnavailable
      }
      return committed
    }
  }

  public func saveSpaceTheme(_ data: Data?, forSpace id: UUID) {
    do {
      try saveSpaceThemeCommand(data, forSpace: id)
    } catch {
      Self.logger.error("Failed to save space theme: \(error)")
    }
  }

  @discardableResult
  public func saveSpaceThemeData(_ themeData: Data, forSpace spaceID: UUID) throws -> Space {
    try database.write { db in
      guard try SpaceRecord.find(spaceID).fetchOne(db) != nil else {
        throw SpacePersistenceError.spaceUnavailable
      }
      let record = SpaceThemeRecord(id: spaceID, themeData: themeData)
      if try SpaceThemeRecord.find(spaceID).fetchOne(db) != record {
        try SpaceThemeRecord.upsert { record }.execute(db)
      }
      guard let committed = try Self.space(id: spaceID, db: db) else {
        throw SpacePersistenceError.spaceUnavailable
      }
      return committed
    }
  }

  @discardableResult
  public func saveSpaceThemeCommand(_ data: Data?, forSpace id: UUID) throws -> Data? {
    try database.write { db in
      guard try SpaceRecord.find(id).fetchOne(db) != nil else {
        throw SpacePersistenceError.spaceUnavailable
      }
      if let data {
        let record = SpaceThemeRecord(id: id, themeData: data)
        if try SpaceThemeRecord.find(id).fetchOne(db) != record {
          try SpaceThemeRecord.upsert { record }.execute(db)
        }
      } else {
        try SpaceThemeRecord.find(id).delete().execute(db)
      }
      return try SpaceThemeRecord.find(id).select(\.themeData).fetchOne(db)
    }
  }

  public func loadSpaceThemes() -> [UUID: Data] {
    do {
      return try reloadSpaceThemes()
    } catch {
      Self.logger.error("Failed to load space themes: \(error)")
      return [:]
    }
  }

  public func reloadSpaceThemes() throws -> [UUID: Data] {
    try database.read { db in
      try SpaceThemeRecord.fetchAll(db).reduce(into: [:]) { result, record in
        result[record.id] = record.themeData
      }
    }
  }

  public func contents(ofSpace spaceId: UUID) -> SpaceContents? {
    do {
      return try database.read { db in
        let collectionIds = SavedRequestCollection.where { $0.spaceId.eq(spaceId) }.select(\.id)
        return try SpaceContents(
          savedSessions: CaptureRunRecord.where { $0.spaceId.eq(spaceId) }.fetchCount(db),
          savedRequests: SavedRequest.where { $0.collectionId.in(collectionIds) }.fetchCount(db),
          rules: MapLocalRuleRecord.where { $0.spaceId.eq(spaceId) }.fetchCount(db)
            + RewriteRuleRecord.where { $0.spaceId.eq(spaceId) }.fetchCount(db)
            + BreakpointRuleRecord.where { $0.spaceId.eq(spaceId) }.fetchCount(db),
          mutedHosts: MutedHostRecord.where { $0.spaceId.eq(spaceId) }.fetchCount(db),
        )
      }
    } catch {
      Self.logger.error("Failed to count the contents of space \(spaceId): \(error)")
      return nil
    }
  }

  public func deleteSpace(_ spaceId: UUID) {
    do {
      try deletePersonalSpace(spaceId)
    } catch {
      Self.logger.error("Failed to delete space \(spaceId): \(error)")
    }
  }

  @discardableResult
  public func deletePersonalSpace(_ spaceId: UUID) throws -> [Space] {
    guard spaceId != Space.defaultID else {
      throw SpacePersistenceError.defaultSpaceCannotBeDeleted
    }
    return try database.write { db in
      guard let root = try SpaceRecord.find(spaceId).fetchOne(db) else {
        throw SpacePersistenceError.spaceUnavailable
      }
      let hasLocalProvenance = try LocalSpaceProvenanceRecord.find(spaceId).fetchOne(db) != nil
      if try LensDatabase.syncMetadataTableExists(in: db) {
        if let metadata = try SyncMetadata.find(root.syncMetadataID).fetchOne(db) {
          guard !metadata._isDeleted else {
            throw SpacePersistenceError.spaceUnavailable
          }
          guard metadata.share == nil, metadata.ownerName == CKCurrentUserDefaultName else {
            throw SpacePersistenceError.sharedSpaceRequiresSharingWorkflow
          }
        } else if !hasLocalProvenance {
          throw SpacePersistenceError.sharedSpaceRequiresSharingWorkflow
        }
      } else if !hasLocalProvenance {
        throw SpacePersistenceError.sharedSpaceRequiresSharingWorkflow
      }

      let captureRunIds = try CaptureRunRecord
        .where { $0.spaceId.eq(spaceId) }
        .fetchAll(db)
        .map(\.id)
      for captureRunId in captureRunIds {
        try WebSocketPayloadRecord.where { $0.captureRunId.eq(captureRunId) }.delete().execute(db)
        try WebSocketMessageRecord.where { $0.captureRunId.eq(captureRunId) }.delete().execute(db)
        try HttpBodyRecord.where { $0.captureRunId.eq(captureRunId) }.delete().execute(db)
        try HttpTransactionRecord.where { $0.captureRunId.eq(captureRunId) }.delete().execute(db)
        try CaptureRunRecord.find(captureRunId).delete().execute(db)
      }
      let collectionIds = try SavedRequestCollection
        .where { $0.spaceId.eq(spaceId) }
        .select(\.id)
        .fetchAll(db)
      for collectionId in collectionIds {
        try SavedRequest.where { $0.collectionId.eq(collectionId) }.delete().execute(db)
      }
      try SavedRequestCollection.where { $0.spaceId.eq(spaceId) }.delete().execute(db)
      try BreakpointRuleRecord.where { $0.spaceId.eq(spaceId) }.delete().execute(db)
      try MapLocalRuleRecord.where { $0.spaceId.eq(spaceId) }.delete().execute(db)
      try RewriteRuleRecord.where { $0.spaceId.eq(spaceId) }.delete().execute(db)
      try RuleFolderRecord.where { $0.spaceId.eq(spaceId) }.delete().execute(db)
      try MutedHostRecord.where { $0.spaceId.eq(spaceId) }.delete().execute(db)
      try SpacePreferenceRecord.find(spaceId).delete().execute(db)
      try SpaceThemeRecord.find(spaceId).delete().execute(db)
      try SpaceRecord.find(spaceId).delete().execute(db)
      if var config = try ConfigurationRecord.find(1).fetchOne(db), config.activeSpaceId == spaceId {
        config.activeSpaceId = Space.defaultID
        try ConfigurationRecord.upsert { config }.execute(db)
      }
      return try Self.spaces(db: db)
    }
  }

  public func ensureDefaultSpace() {
    do {
      try database.write { db in
        if try SpaceRecord.find(Space.defaultID).fetchOne(db) == nil {
          try SpaceRecord.upsert { SpaceRecord(from: .makeDefault()) }.execute(db)
        }
        if try SpacePreferenceRecord.find(Space.defaultID).fetchOne(db) == nil {
          try SpacePreferenceRecord.upsert {
            SpacePreferenceRecord(spaceId: Space.defaultID, sortOrder: 0)
          }
          .execute(db)
        }
      }
    } catch {
      Self.logger.error("Failed to ensure default space: \(error)")
    }
  }

  @discardableResult
  public func reorderSpacePreferences(_ orderedSpaceIDs: [UUID]) throws -> [Space] {
    try database.write { db in
      let storedIDs = try SpaceRecord.select(\.id).fetchAll(db)
      guard
        orderedSpaceIDs.count == storedIDs.count,
        Set(orderedSpaceIDs).count == orderedSpaceIDs.count,
        Set(orderedSpaceIDs) == Set(storedIDs)
      else {
        throw SpacePersistenceError.invalidSpaceOrder
      }

      let canonicalOrder = [Space.defaultID] + orderedSpaceIDs.filter { $0 != Space.defaultID }
      let storedIDSet = Set(storedIDs)
      var preferences = try SpacePreferenceRecord.fetchAll(db)
      let preferredSpaceIDs = Set(preferences.map(\.spaceId))
      var nextSortOrder = (preferences.map(\.sortOrder).max() ?? -1) + 1
      for spaceID in storedIDs where !preferredSpaceIDs.contains(spaceID) {
        preferences.append(SpacePreferenceRecord(spaceId: spaceID, sortOrder: nextSortOrder))
        nextSortOrder += 1
      }

      var canonicalVisibleIndex = 0
      var completeOrder = [UUID]()
      for preference in Self.sortedSpacePreferences(preferences) {
        if storedIDSet.contains(preference.spaceId) {
          guard canonicalVisibleIndex < canonicalOrder.count else {
            throw SpacePersistenceError.invalidSpaceOrder
          }
          completeOrder.append(canonicalOrder[canonicalVisibleIndex])
          canonicalVisibleIndex += 1
        } else {
          completeOrder.append(preference.spaceId)
        }
      }
      guard canonicalVisibleIndex == canonicalOrder.count else {
        throw SpacePersistenceError.invalidSpaceOrder
      }

      for (sortOrder, spaceID) in completeOrder.enumerated() {
        let preference = SpacePreferenceRecord(spaceId: spaceID, sortOrder: sortOrder)
        if try SpacePreferenceRecord.find(spaceID).fetchOne(db) != preference {
          try SpacePreferenceRecord.upsert { preference }.execute(db)
        }
      }
      return try Self.spaces(db: db)
    }
  }

  public func normalizeSortOrder() {
    do {
      try database.write { db in
        let records = try SpaceRecord.fetchAll(db)
        var preferences = try SpacePreferenceRecord.fetchAll(db)
        let preferredSpaceIDs = Set(preferences.map(\.spaceId))
        var nextSortOrder = (preferences.map(\.sortOrder).max() ?? -1) + 1
        for record in records where !preferredSpaceIDs.contains(record.id) {
          let preference = SpacePreferenceRecord(spaceId: record.id, sortOrder: nextSortOrder)
          preferences.append(preference)
          nextSortOrder += 1
          try SpacePreferenceRecord.upsert { preference }.execute(db)
        }
        let sortedPreferences = Self.sortedSpacePreferences(preferences)
        for (index, var preference) in sortedPreferences.enumerated() where preference.sortOrder != index {
          preference.sortOrder = index
          try SpacePreferenceRecord.upsert { preference }.execute(db)
        }
      }
    } catch {
      Self.logger.error("Failed to normalize Space sort order: \(error)")
    }
  }

  public func normalizeCollectionSortOrders() {
    do {
      try database.write { db in
        for space in try SpaceRecord.fetchAll(db) where try Self.workspaceIsWritable(spaceID: space.id, db: db) {
          try CollectionStore.normalizeSortOrders(inSpace: space.id, db: db)
        }
      }
    } catch {
      Self.logger.error("Failed to normalize Collections sort order: \(error)")
    }
  }

  private static func space(id: UUID, db: Database) throws -> Space? {
    guard let record = try SpaceRecord.find(id).fetchOne(db) else { return nil }
    let preference = try SpacePreferenceRecord.find(id).fetchOne(db)
    var space = record.toSpace()
    space.sortOrder = preference?.sortOrder ?? record.sortOrder
    return space
  }

  private static func sortedSpacePreferences(
    _ preferences: [SpacePreferenceRecord]
  ) -> [SpacePreferenceRecord] {
    preferences.sorted { lhs, rhs in
      if (lhs.spaceId == Space.defaultID) != (rhs.spaceId == Space.defaultID) {
        return lhs.spaceId == Space.defaultID
      }
      if lhs.sortOrder != rhs.sortOrder {
        return lhs.sortOrder < rhs.sortOrder
      }
      return lhs.id.uuidString < rhs.id.uuidString
    }
  }

  public static func workspaceIsWritable(spaceID: UUID, db: Database) throws -> Bool {
    guard let root = try SpaceRecord.find(spaceID).fetchOne(db) else { return false }
    let hasLocalProvenance = try LocalSpaceProvenanceRecord.find(spaceID).fetchOne(db) != nil
    let hasLocalProof = spaceID == Space.defaultID || hasLocalProvenance
    guard try LensDatabase.syncMetadataTableExists(in: db) else { return hasLocalProof }
    guard let metadata = try SyncMetadata.find(root.syncMetadataID).fetchOne(db) else { return hasLocalProof }
    guard !metadata._isDeleted else { return false }
    guard let share = metadata.share else { return metadata.ownerName == CKCurrentUserDefaultName }
    guard share.publicPermission == .none else { return false }
    if metadata.ownerName == CKCurrentUserDefaultName {
      return true
    }
    guard let participant = share.currentUserParticipant else { return false }
    guard participant.role == .privateUser, participant.acceptanceStatus == .accepted else { return false }
    return participant.permission == .readWrite
  }

  private static func spaces(db: Database) throws -> [Space] {
    let preferences = try Dictionary(
      uniqueKeysWithValues: SpacePreferenceRecord.fetchAll(db).map { ($0.spaceId, $0.sortOrder) }
    )
    return try SpaceRecord.fetchAll(db)
      .map { record in
        var space = record.toSpace()
        space.sortOrder = preferences[record.id] ?? record.sortOrder
        return space
      }
      .sorted { lhs, rhs in
        if (lhs.id == Space.defaultID) != (rhs.id == Space.defaultID) {
          return lhs.id == Space.defaultID
        }
        if lhs.sortOrder != rhs.sortOrder {
          return lhs.sortOrder < rhs.sortOrder
        }
        return lhs.id.uuidString < rhs.id.uuidString
      }
  }
}
