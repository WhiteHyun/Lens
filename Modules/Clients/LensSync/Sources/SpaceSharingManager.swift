import CloudKit
import Foundation
import LensDatabase
import LensFoundation
import Observation
import SpaceAccessClient
import SQLiteData

public nonisolated enum SpaceSharingIntent: Equatable, Sendable {
  case create
  case manage
}

public nonisolated struct SpaceSharingDisclosure: Identifiable, Equatable, Sendable {
  public let spaceID: UUID
  public let intent: SpaceSharingIntent

  public var id: UUID {
    spaceID
  }
}

public nonisolated struct SpaceAccessProjection: Equatable, Sendable, Codable {
  public enum ParticipantPermission: Equatable, Sendable, Codable {
    case readOnly
    case readWrite
    case unavailable
  }

  public var isDefault: Bool
  public var hasLocalProvenance: Bool
  public var hasMetadata: Bool
  public var metadataIsDeleted = false
  public var ownerIsCurrentUser: Bool
  public var hasShare: Bool
  public var isPrivateShare: Bool
  public var participantPermission: ParticipantPermission
  public var participantCount: Int
  public var hasNonOwnerParticipant: Bool
  public var syncIsAvailable = true

  public init(
    isDefault: Bool,
    hasLocalProvenance: Bool,
    hasMetadata: Bool,
    metadataIsDeleted: Bool = false,
    ownerIsCurrentUser: Bool,
    hasShare: Bool,
    isPrivateShare: Bool,
    participantPermission: ParticipantPermission,
    participantCount: Int,
    hasNonOwnerParticipant: Bool,
    syncIsAvailable: Bool = true,
  ) {
    self.isDefault = isDefault
    self.hasLocalProvenance = hasLocalProvenance
    self.hasMetadata = hasMetadata
    self.metadataIsDeleted = metadataIsDeleted
    self.ownerIsCurrentUser = ownerIsCurrentUser
    self.hasShare = hasShare
    self.isPrivateShare = isPrivateShare
    self.participantPermission = participantPermission
    self.participantCount = participantCount
    self.hasNonOwnerParticipant = hasNonOwnerParticipant
    self.syncIsAvailable = syncIsAvailable
  }
}

@MainActor
public struct SpaceSharingContext {
  public var record: SpaceRecord
  public var projection: SpaceAccessProjection

  public nonisolated init(record: SpaceRecord, projection: SpaceAccessProjection) {
    self.record = record
    self.projection = projection
  }
}

extension SpaceSharingContext {
  public nonisolated static func read(
    _ spaceID: UUID,
    db: Database,
    syncIsAvailable: Bool,
  ) throws -> SpaceSharingContext? {
    guard let record = try SpaceRecord.find(spaceID).fetchOne(db) else { return nil }
    let hasLocalProvenance = try LocalSpaceProvenanceRecord.find(spaceID).fetchOne(db) != nil
    let metadata: SyncMetadata? =
      if try PersonalSyncEngine.metadataTableExists(in: db) {
        try SyncMetadata.find(record.syncMetadataID).fetchOne(db)
      } else {
        nil
      }
    let liveMetadata = metadata.flatMap { $0._isDeleted ? nil : $0 }
    let share = liveMetadata?.share
    let activeParticipants = share?.participants.filter { $0.acceptanceStatus != .removed } ?? []
    let currentParticipant = share?.currentUserParticipant
    let permission: SpaceAccessProjection.ParticipantPermission =
      switch (
        currentParticipant?.role,
        currentParticipant?.acceptanceStatus,
        currentParticipant?.permission,
      ) {
      case (.privateUser, .accepted, .readOnly):
        .readOnly
      case (.privateUser, .accepted, .readWrite):
        .readWrite
      default:
        .unavailable
      }
    return SpaceSharingContext(
      record: record,
      projection: SpaceAccessProjection(
        isDefault: record.id == Space.defaultID,
        hasLocalProvenance: hasLocalProvenance,
        hasMetadata: metadata != nil,
        metadataIsDeleted: metadata?._isDeleted == true,
        ownerIsCurrentUser: liveMetadata?.ownerName == CKCurrentUserDefaultName,
        hasShare: share != nil,
        isPrivateShare: share?.publicPermission == .none,
        participantPermission: permission,
        participantCount: activeParticipants.count,
        hasNonOwnerParticipant: activeParticipants.contains { $0.role != .owner },
        syncIsAvailable: syncIsAvailable,
      ),
    )
  }
}

@MainActor
public struct SpaceSharingClient {
  public var spaceIDs: () async throws -> [UUID]
  public var context: (_ spaceID: UUID) async throws -> SpaceSharingContext?
  public var prepareForSharing: () async throws -> Void
  public var createShare: (_ record: SpaceRecord) async throws -> CKShare
  public var existingShare: (_ spaceID: UUID) async throws -> CKShare?
  public var acceptShare: (_ metadata: CKShare.Metadata) async throws -> Void
  public var stopSharing: (_ record: SpaceRecord) async throws -> Void
  public var refreshAfterSharing: () async throws -> Void

  public init(
    spaceIDs: @escaping () async throws -> [UUID],
    context: @escaping (_ spaceID: UUID) async throws -> SpaceSharingContext?,
    prepareForSharing: @escaping () async throws -> Void,
    createShare: @escaping (_ record: SpaceRecord) async throws -> CKShare,
    existingShare: @escaping (_ spaceID: UUID) async throws -> CKShare?,
    acceptShare: @escaping (_ metadata: CKShare.Metadata) async throws -> Void,
    stopSharing: @escaping (_ record: SpaceRecord) async throws -> Void,
    refreshAfterSharing: @escaping () async throws -> Void,
  ) {
    self.spaceIDs = spaceIDs
    self.context = context
    self.prepareForSharing = prepareForSharing
    self.createShare = createShare
    self.existingShare = existingShare
    self.acceptShare = acceptShare
    self.stopSharing = stopSharing
    self.refreshAfterSharing = refreshAfterSharing
  }

  public static func live(
    database: any DatabaseWriter,
    syncManager: PersonalSyncManager,
  ) -> Self {
    Self(
      spaceIDs: {
        try await database.read { db in
          try SpaceRecord.select(\.id).fetchAll(db)
        }
      },
      context: { spaceID in
        let syncIsAvailable = syncManager.canUseSynchronizedSpaces
        return try await database.read { db in
          try SpaceSharingContext.read(spaceID, db: db, syncIsAvailable: syncIsAvailable)
        }
      },
      prepareForSharing: {
        try await syncManager.prepareForSharing()
      },
      createShare: { record in
        try await syncManager.createShare(for: record).share
      },
      existingShare: { spaceID in
        try await syncManager.existingShare(for: spaceID)
      },
      acceptShare: { metadata in
        try await syncManager.acceptShare(metadata: metadata)
      },
      stopSharing: { record in
        try await syncManager.stopSharing(for: record)
      },
      refreshAfterSharing: {
        try await syncManager.refreshAfterSharing()
      },
    )
  }
}

@MainActor
public final class SpaceSharingRoute {
  public var remote: SpaceSharingClient?

  public init() {
  }
}

extension SpaceSharingClient {
  public func routed(through route: SpaceSharingRoute) -> SpaceSharingClient {
    SpaceSharingClient(
      spaceIDs: { try await (route.remote ?? self).spaceIDs() },
      context: { try await (route.remote ?? self).context($0) },
      prepareForSharing: { try await (route.remote ?? self).prepareForSharing() },
      createShare: { try await (route.remote ?? self).createShare($0) },
      existingShare: { try await (route.remote ?? self).existingShare($0) },
      acceptShare: { try await (route.remote ?? self).acceptShare($0) },
      stopSharing: { try await (route.remote ?? self).stopSharing($0) },
      refreshAfterSharing: { try await (route.remote ?? self).refreshAfterSharing() },
    )
  }
}

@Observable
@MainActor
public final class SpaceSharingManager {
  public private(set) var statusBySpaceID: [UUID: SpaceSharingStatus] = [:]
  public private(set) var pendingDisclosure: SpaceSharingDisclosure?
  public private(set) var isWorking = false
  public private(set) var lastError: String?

  public var hasSharedSpaces: Bool {
    statusBySpaceID.values.contains { $0.access.isShared }
  }

  public var isSensitiveDataDisclosurePresented: Bool {
    get { pendingDisclosure != nil }
    set {
      if !newValue {
        sensitiveDataDisclosureCancelled()
      }
    }
  }

  public var isSharingErrorPresented: Bool {
    get { lastError != nil }
    set {
      if !newValue {
        dismissError()
      }
    }
  }

  @ObservationIgnored private let client: SpaceSharingClient
  @ObservationIgnored private let presentation: CloudSharingPresentationClient
  @ObservationIgnored private var accessRefreshID = 0

  public init(
    client: SpaceSharingClient,
    presentation: CloudSharingPresentationClient,
  ) {
    self.client = client
    self.presentation = presentation
  }

  public func task() async {
    await refreshAllAccess()
  }

  public func reconcileAfterSync() async {
    await refreshAllAccess()
  }

  public func access(for spaceID: UUID) -> SpaceAccess {
    statusBySpaceID[spaceID]?.access ?? (spaceID == Space.defaultID ? .personal : .unavailable)
  }

  public func registerPersonalSpace(_ spaceID: UUID) {
    guard spaceID != Space.defaultID else { return }
    accessRefreshID &+= 1
    statusBySpaceID[spaceID] = SpaceSharingStatus(access: .personal, participantCount: 0)
  }

  public func status(for spaceID: UUID) -> SpaceSharingStatus {
    statusBySpaceID[spaceID] ?? SpaceSharingStatus(access: access(for: spaceID), participantCount: 0)
  }

  public func shareButtonTapped(spaceID: UUID) {
    guard spaceID != Space.defaultID else {
      lastError = SpaceSharingManagerError.defaultSpaceCannotBeShared.localizedDescription
      return
    }
    guard access(for: spaceID) == .personal || access(for: spaceID) == .setupIncomplete else {
      lastError = SpaceSharingManagerError.sharingUnavailable.localizedDescription
      return
    }
    pendingDisclosure = SpaceSharingDisclosure(spaceID: spaceID, intent: .create)
  }

  public func manageSharingButtonTapped(spaceID: UUID) {
    guard spaceID != Space.defaultID else {
      lastError = SpaceSharingManagerError.defaultSpaceCannotBeShared.localizedDescription
      return
    }
    guard access(for: spaceID) == .owner else {
      lastError = SpaceSharingManagerError.onlyOwnerCanManageSharing.localizedDescription
      return
    }
    pendingDisclosure = SpaceSharingDisclosure(spaceID: spaceID, intent: .manage)
  }

  public func sharedSpaceDetailsButtonTapped(spaceID: UUID) async {
    guard spaceID != Space.defaultID else {
      lastError = SpaceSharingManagerError.defaultSpaceCannotBeShared.localizedDescription
      return
    }
    isWorking = true
    lastError = nil
    defer { isWorking = false }

    do {
      try await performExistingShare(spaceID: spaceID)
    } catch {
      lastError = error.localizedDescription
      await refreshAccess(for: spaceID)
    }
  }

  public func sensitiveDataDisclosureCancelled() {
    pendingDisclosure = nil
  }

  public func consumeSensitiveDataDisclosure() -> SpaceSharingDisclosure? {
    guard let disclosure = pendingDisclosure else {
      lastError = SpaceSharingManagerError.missingDisclosure.localizedDescription
      return nil
    }
    pendingDisclosure = nil
    return disclosure
  }

  public func sensitiveDataDisclosureConfirmed(_ disclosure: SpaceSharingDisclosure) async {
    isWorking = true
    lastError = nil
    defer { isWorking = false }

    do {
      switch disclosure.intent {
      case .create:
        try await performFirstShare(spaceID: disclosure.spaceID)
      case .manage:
        try await performExistingShare(spaceID: disclosure.spaceID, ownerOnly: true)
      }
    } catch {
      lastError = error.localizedDescription
      await refreshAccess(for: disclosure.spaceID)
    }
  }

  public func cloudKitShareAccepted(_ metadata: CKShare.Metadata) async {
    isWorking = true
    lastError = nil
    defer { isWorking = false }

    do {
      try await client.acceptShare(metadata)
      await refreshAllAccess()
    } catch {
      lastError = error.localizedDescription
    }
  }

  public func refreshAllAccess() async {
    accessRefreshID &+= 1
    let refreshID = accessRefreshID
    do {
      let spaceIDs = try await client.spaceIDs()
      var statuses = [UUID: SpaceSharingStatus]()
      for spaceID in spaceIDs {
        guard let context = try await client.context(spaceID) else { continue }
        statuses[spaceID] = Self.resolve(context.projection)
      }
      guard refreshID == accessRefreshID else { return }
      statusBySpaceID = statuses
    } catch {
      guard refreshID == accessRefreshID else { return }
      lastError = error.localizedDescription
      statusBySpaceID = statusBySpaceID.keys.reduce(into: [:]) { statuses, spaceID in
        statuses[spaceID] = SpaceSharingStatus(
          access: spaceID == Space.defaultID ? .personal : .unavailable,
          participantCount: 0,
        )
      }
    }
  }

  public func dismissError() {
    lastError = nil
  }

  public static func resolve(_ projection: SpaceAccessProjection) -> SpaceSharingStatus {
    let unavailable = SpaceSharingStatus(access: .unavailable, participantCount: 0)
    guard !projection.metadataIsDeleted else { return unavailable }
    if projection.isDefault {
      guard !projection.hasShare, !projection.hasMetadata || projection.ownerIsCurrentUser else {
        return unavailable
      }
      return SpaceSharingStatus(access: .personal, participantCount: 0)
    }
    guard projection.hasMetadata else {
      return SpaceSharingStatus(
        access: projection.hasLocalProvenance ? .personal : .unavailable,
        participantCount: 0,
      )
    }
    guard projection.hasShare else {
      return SpaceSharingStatus(
        access: projection.ownerIsCurrentUser ? .personal : .unavailable,
        participantCount: 0,
      )
    }
    guard projection.syncIsAvailable else { return unavailable }
    guard projection.isPrivateShare else { return unavailable }
    if projection.ownerIsCurrentUser {
      return SpaceSharingStatus(
        access: projection.hasNonOwnerParticipant ? .owner : .setupIncomplete,
        participantCount: projection.participantCount,
      )
    }
    switch projection.participantPermission {
    case .readOnly:
      return SpaceSharingStatus(access: .viewer, participantCount: projection.participantCount)
    case .readWrite:
      return SpaceSharingStatus(access: .editor, participantCount: projection.participantCount)
    case .unavailable:
      return unavailable
    }
  }

  private func performFirstShare(spaceID: UUID) async throws {
    guard let context = try await client.context(spaceID) else {
      throw SpaceSharingManagerError.spaceNotFound
    }
    let currentStatus = Self.resolve(context.projection)
    if currentStatus.access == .setupIncomplete {
      try await client.prepareForSharing()
      guard let share = try await client.existingShare(spaceID) else {
        throw SpaceSharingManagerError.shareNotFound
      }
      let result = try await presentation.presentExistingShare(share)
      try await client.refreshAfterSharing()
      await refreshAccess(for: spaceID)
      if let error = result.error {
        throw error
      }
      return
    }
    guard currentStatus.access == .personal else {
      throw SpaceSharingManagerError.spaceAlreadyShared
    }

    try await client.prepareForSharing()
    let result = try await presentation.presentFirstShare {
      try await self.client.createShare(context.record)
    }

    try await client.refreshAfterSharing()
    await refreshAccess(for: spaceID)

    if !result.didStopSharing, !result.hasNonOwnerParticipant {
      guard let refreshedContext = try await client.context(spaceID) else {
        throw SpaceSharingManagerError.spaceNotFound
      }
      let refreshedAccess = Self.resolve(refreshedContext.projection).access
      guard refreshedAccess == .setupIncomplete else {
        if let error = result.error {
          throw error
        }
        return
      }
      do {
        try await client.stopSharing(context.record)
      } catch {
        try? await client.refreshAfterSharing()
        await refreshAccess(for: spaceID)
        throw SpaceSharingManagerError.ownerOnlyCleanupFailed(error.localizedDescription)
      }
      try await client.refreshAfterSharing()
      await refreshAccess(for: spaceID)
    }
    if let error = result.error {
      throw error
    }
  }

  private func performExistingShare(spaceID: UUID, ownerOnly: Bool = false) async throws {
    guard let context = try await client.context(spaceID) else {
      throw SpaceSharingManagerError.spaceNotFound
    }
    let access = Self.resolve(context.projection).access
    if ownerOnly {
      guard access == .owner else {
        throw SpaceSharingManagerError.onlyOwnerCanManageSharing
      }
    } else {
      guard access == .owner || access == .editor || access == .viewer else {
        throw SpaceSharingManagerError.sharingUnavailable
      }
    }
    guard let share = try await client.existingShare(spaceID) else {
      throw SpaceSharingManagerError.shareNotFound
    }
    let result = try await presentation.presentExistingShare(share)
    try await client.refreshAfterSharing()
    await refreshAccess(for: spaceID)
    if let error = result.error {
      throw error
    }
  }

  private func refreshAccess(for spaceID: UUID) async {
    accessRefreshID &+= 1
    let refreshID = accessRefreshID
    do {
      guard let context = try await client.context(spaceID) else {
        guard refreshID == accessRefreshID else { return }
        statusBySpaceID.removeValue(forKey: spaceID)
        return
      }
      guard refreshID == accessRefreshID else { return }
      statusBySpaceID[spaceID] = Self.resolve(context.projection)
    } catch {
      guard refreshID == accessRefreshID else { return }
      lastError = error.localizedDescription
      statusBySpaceID[spaceID] = SpaceSharingStatus(
        access: spaceID == Space.defaultID ? .personal : .unavailable,
        participantCount: 0,
      )
    }
  }
}

private enum SpaceSharingManagerError: CatalogError {
  case defaultSpaceCannotBeShared
  case missingDisclosure
  case onlyOwnerCanManageSharing
  case ownerOnlyCleanupFailed(String)
  case shareNotFound
  case sharingUnavailable
  case spaceAlreadyShared
  case spaceNotFound

  func description(in locale: Locale) -> String {
    switch self {
    case .defaultSpaceCannotBeShared:
      catalogText("The Default Space cannot be shared.", in: locale)
    case .missingDisclosure:
      catalogText("Confirm the saved-request credential disclosure before sharing.", in: locale)
    case .onlyOwnerCanManageSharing:
      catalogText("Only the owner can manage participants and sharing permissions.", in: locale)
    case let .ownerOnlyCleanupFailed(message):
      catalogText("Share setup could not be cleaned up. Retry before sharing again. \(message)", in: locale)
    case .shareNotFound:
      catalogText("The CloudKit share is unavailable. Synchronize and try again.", in: locale)
    case .sharingUnavailable:
      catalogText("Sharing access could not be verified. Synchronize and try again.", in: locale)
    case .spaceAlreadyShared:
      catalogText("This Space is already shared.", in: locale)
    case .spaceNotFound:
      catalogText("The Space no longer exists.", in: locale)
    }
  }
}
