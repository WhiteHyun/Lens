import AppKit
import CloudKit
import CustomDump
import LensDatabase
import LensFoundation
import LensPersistence
import LensSync
import SpaceAccessClient
import SQLiteData
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct SpaceSharingManagerTests {
  @Test
  func `access resolution fails closed and distinguishes collaboration roles`() {
    let personal = projection(hasLocalProvenance: true)
    let owner = projection(
      hasMetadata: true,
      ownerIsCurrentUser: true,
      hasShare: true,
      participantCount: 2,
      hasNonOwnerParticipant: true,
    )
    let setupIncomplete = projection(
      hasMetadata: true,
      ownerIsCurrentUser: true,
      hasShare: true,
      participantCount: 1,
    )
    let editor = projection(
      hasMetadata: true,
      hasShare: true,
      participantPermission: .readWrite,
      participantCount: 2,
      hasNonOwnerParticipant: true,
    )
    let viewer = projection(
      hasMetadata: true,
      hasShare: true,
      participantPermission: .readOnly,
      participantCount: 2,
      hasNonOwnerParticipant: true,
    )
    let missingMetadata = projection()
    let publicShare = projection(
      hasMetadata: true,
      ownerIsCurrentUser: true,
      hasShare: true,
      isPrivateShare: false,
      participantCount: 2,
      hasNonOwnerParticipant: true,
    )
    let offlineShared = projection(
      hasMetadata: true,
      hasShare: true,
      participantPermission: .readWrite,
      participantCount: 2,
      hasNonOwnerParticipant: true,
      syncIsAvailable: false,
    )

    expectNoDifference(
      [personal, owner, setupIncomplete, editor, viewer, missingMetadata, publicShare, offlineShared]
        .map { SpaceSharingManager.resolve($0).access },
      [.personal, .owner, .setupIncomplete, .editor, .viewer, .unavailable, .unavailable, .unavailable],
    )
  }

  @Test
  func `live access keeps positively proven local spaces personal before sync metadata exists`() async throws {
    let database = try LensDatabase.makeTemporary()
    let store = SpaceStore(database: database)
    store.ensureDefaultSpace()
    let space = Space(name: "Local only", sortOrder: 1)
    try store.saveSpaceMetadata(space)
    let suiteName = "Lens.SpaceSharingManagerTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
    let syncManager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
    )
    let client = SpaceSharingClient.live(database: database, syncManager: syncManager)

    let context = try await client.context(space.id)
    let projection = try #require(context).projection

    #expect(!projection.hasMetadata)
    #expect(projection.hasLocalProvenance)
    #expect(SpaceSharingManager.resolve(projection).access == .personal)
  }

  @Test
  func `account reseed barrier makes every Space unavailable for mutation`() async throws {
    let spaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000127"))
    let record = SpaceRecord(from: Space(id: spaceID, name: "Recovering"))
    let suiteName = "Lens.SpaceSharingManagerTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
    defaults.set(true, forKey: "personalSpaceSyncRequiresAccountReseed")
    let syncManager = PersonalSyncManager(
      userDefaults: defaults,
      accountStatusProvider: { .available },
    )
    let sharingManager = SpaceSharingManager(
      client: SpaceSharingClient(
        spaceIDs: { [spaceID] },
        context: { _ in
          SpaceSharingContext(record: record, projection: projection(hasLocalProvenance: true))
        },
        prepareForSharing: {
        },
        createShare: { _ in CKShare(rootRecord: CKRecord(recordType: SpaceRecord.tableName)) },
        existingShare: { _ in nil },
        acceptShare: { _ in },
        stopSharing: { _ in },
        refreshAfterSharing: {
        },
      ),
      presentation: CloudSharingPresentationClient(
        presentFirstShare: { _ in
          CloudSharingResult(didStopSharing: false, hasNonOwnerParticipant: false, error: nil)
        },
        presentExistingShare: { _ in
          CloudSharingResult(didStopSharing: false, hasNonOwnerParticipant: false, error: nil)
        },
      ),
    )
    await sharingManager.task()
    #expect(sharingManager.access(for: spaceID) == .personal)

    let access = SpaceAccessClient(manager: sharingManager, syncManager: syncManager)

    #expect(syncManager.workspaceMutationsAreBlocked)
    #expect(!access.workspaceMutationsAllowed())
    #expect(access.access(spaceID) == .unavailable)
  }

  @Test
  func `committed local Space is immediately registered as Personal`() throws {
    let spaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000128"))
    let manager = SpaceSharingManager(
      client: SpaceSharingClient(
        spaceIDs: { [] },
        context: { _ in nil },
        prepareForSharing: {
        },
        createShare: { _ in CKShare(rootRecord: CKRecord(recordType: SpaceRecord.tableName)) },
        existingShare: { _ in nil },
        acceptShare: { _ in },
        stopSharing: { _ in },
        refreshAfterSharing: {
        },
      ),
      presentation: CloudSharingPresentationClient(
        presentFirstShare: { _ in
          CloudSharingResult(didStopSharing: false, hasNonOwnerParticipant: false, error: nil)
        },
        presentExistingShare: { _ in
          CloudSharingResult(didStopSharing: false, hasNonOwnerParticipant: false, error: nil)
        },
      ),
    )

    #expect(manager.access(for: spaceID) == .unavailable)
    manager.registerPersonalSpace(spaceID)
    #expect(manager.access(for: spaceID) == .personal)
  }

  @Test
  func `post-sync access reconciliation preserves an active Personal Space`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let space = Space(name: "Active", sortOrder: 1)
    try persistence.saveSpaceMetadata(space)
    let record = SpaceRecord(from: space)
    let manager = SpaceSharingManager(
      client: SpaceSharingClient(
        spaceIDs: { [space.id] },
        context: { _ in
          SpaceSharingContext(
            record: record,
            projection: projection(hasLocalProvenance: true),
          )
        },
        prepareForSharing: {
        },
        createShare: { _ in CKShare(rootRecord: CKRecord(recordType: SpaceRecord.tableName)) },
        existingShare: { _ in nil },
        acceptShare: { _ in },
        stopSharing: { _ in },
        refreshAfterSharing: {
        },
      ),
      presentation: CloudSharingPresentationClient(
        presentFirstShare: { _ in
          CloudSharingResult(didStopSharing: false, hasNonOwnerParticipant: false, error: nil)
        },
        presentExistingShare: { _ in
          CloudSharingResult(didStopSharing: false, hasNonOwnerParticipant: false, error: nil)
        },
      ),
    )
    let appState = AppState(
      spaces: persistence.loadSpaces(),
      activeSpaceId: space.id,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { manager.access(for: $0) },
        requestRefresh: { _ in },
      ),
    )

    #expect(manager.access(for: space.id) == .unavailable)
    let didFallBack = await LensApp.reconcileSpaceAccessAfterSync(
      appState: appState,
      sharingManager: manager,
    )

    #expect(!didFallBack)
    #expect(manager.access(for: space.id) == .personal)
    #expect(appState.activeSpaceId == space.id)
  }

  @Test
  func `first share requires disclosure and removes an owner-only share after dismissal`() async throws {
    let tracker = WorkflowTracker()
    let spaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000129"))
    let record = SpaceRecord(from: Space(id: spaceID, name: "Team"))
    var currentProjection = projection(hasLocalProvenance: true)
    let client = SpaceSharingClient(
      spaceIDs: { [spaceID] },
      context: { _ in SpaceSharingContext(record: record, projection: currentProjection) },
      prepareForSharing: { tracker.prepareCount += 1 },
      createShare: { _ in
        tracker.createCount += 1
        currentProjection = projection(
          hasMetadata: true,
          ownerIsCurrentUser: true,
          hasShare: true,
          participantCount: 1,
        )
        let root = CKRecord(recordType: SpaceRecord.tableName)
        let share = CKShare(rootRecord: root)
        share.publicPermission = .none
        return share
      },
      existingShare: { _ in nil },
      acceptShare: { _ in },
      stopSharing: { _ in
        tracker.stopCount += 1
        currentProjection = projection(hasMetadata: true, ownerIsCurrentUser: true)
      },
      refreshAfterSharing: { tracker.refreshCount += 1 },
    )
    let presentation = CloudSharingPresentationClient(
      presentFirstShare: { prepare in
        _ = try await prepare()
        return CloudSharingResult(
          didStopSharing: false,
          hasNonOwnerParticipant: false,
          error: nil,
        )
      },
      presentExistingShare: { _ in
        Issue.record("Existing-share presentation was not expected")
        return CloudSharingResult(
          didStopSharing: false,
          hasNonOwnerParticipant: false,
          error: nil,
        )
      },
    )
    let manager = SpaceSharingManager(client: client, presentation: presentation)

    await manager.task()
    manager.shareButtonTapped(spaceID: spaceID)
    expectNoDifference(tracker.snapshot, WorkflowSnapshot())
    #expect(manager.pendingDisclosure?.intent == .create)

    let disclosure = try #require(manager.consumeSensitiveDataDisclosure())
    await manager.sensitiveDataDisclosureConfirmed(disclosure)

    expectNoDifference(
      tracker.snapshot,
      WorkflowSnapshot(prepareCount: 1, createCount: 1, stopCount: 1, refreshCount: 2),
    )
    #expect(manager.pendingDisclosure == nil)
    #expect(manager.lastError == nil)
  }

  @Test
  func `first share cleanup preserves a participant added from another Mac`() async throws {
    let tracker = WorkflowTracker()
    let spaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000132"))
    let record = SpaceRecord(from: Space(id: spaceID, name: "Concurrent"))
    var currentProjection = projection(hasLocalProvenance: true)
    let client = SpaceSharingClient(
      spaceIDs: { [spaceID] },
      context: { _ in SpaceSharingContext(record: record, projection: currentProjection) },
      prepareForSharing: { tracker.prepareCount += 1 },
      createShare: { _ in
        tracker.createCount += 1
        currentProjection = projection(
          hasMetadata: true,
          ownerIsCurrentUser: true,
          hasShare: true,
          participantCount: 1,
        )
        return CKShare(rootRecord: CKRecord(recordType: SpaceRecord.tableName))
      },
      existingShare: { _ in nil },
      acceptShare: { _ in },
      stopSharing: { _ in
        tracker.stopCount += 1
        Issue.record("A share with a freshly fetched participant must not be deleted")
      },
      refreshAfterSharing: {
        tracker.refreshCount += 1
        currentProjection = projection(
          hasMetadata: true,
          ownerIsCurrentUser: true,
          hasShare: true,
          participantCount: 2,
          hasNonOwnerParticipant: true,
        )
      },
    )
    let manager = SpaceSharingManager(
      client: client,
      presentation: CloudSharingPresentationClient(
        presentFirstShare: { prepare in
          _ = try await prepare()
          return CloudSharingResult(didStopSharing: false, hasNonOwnerParticipant: false, error: nil)
        },
        presentExistingShare: { _ in
          Issue.record("Existing-share presentation was not expected")
          return CloudSharingResult(didStopSharing: false, hasNonOwnerParticipant: false, error: nil)
        },
      ),
    )

    await manager.task()
    manager.shareButtonTapped(spaceID: spaceID)
    let disclosure = try #require(manager.consumeSensitiveDataDisclosure())
    await manager.sensitiveDataDisclosureConfirmed(disclosure)

    expectNoDifference(
      tracker.snapshot,
      WorkflowSnapshot(prepareCount: 1, createCount: 1, refreshCount: 1),
    )
    #expect(manager.access(for: spaceID) == .owner)
    #expect(manager.lastError == nil)
  }

  @Test
  func `owner-only share retry reopens the existing share without deleting it`() async throws {
    let tracker = WorkflowTracker()
    let spaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000131"))
    let record = SpaceRecord(from: Space(id: spaceID, name: "Incomplete"))
    let share = CKShare(rootRecord: CKRecord(recordType: SpaceRecord.tableName))
    var currentProjection = projection(
      hasMetadata: true,
      ownerIsCurrentUser: true,
      hasShare: true,
      participantCount: 1,
    )
    let client = SpaceSharingClient(
      spaceIDs: { [spaceID] },
      context: { _ in SpaceSharingContext(record: record, projection: currentProjection) },
      prepareForSharing: {
        tracker.prepareCount += 1
      },
      createShare: { _ in
        Issue.record("Creating a replacement share was not expected")
        throw CancellationError()
      },
      existingShare: { _ in share },
      acceptShare: { _ in },
      stopSharing: { _ in
        Issue.record("Deleting an owner-only share from another Mac was not expected")
      },
      refreshAfterSharing: { tracker.refreshCount += 1 },
    )
    let manager = SpaceSharingManager(
      client: client,
      presentation: CloudSharingPresentationClient(
        presentFirstShare: { prepare in
          Issue.record("First-share presentation was not expected")
          _ = try await prepare()
          return CloudSharingResult(didStopSharing: false, hasNonOwnerParticipant: false, error: nil)
        },
        presentExistingShare: { _ in
          tracker.existingPresentationCount += 1
          currentProjection = projection(
            hasMetadata: true,
            ownerIsCurrentUser: true,
            hasShare: true,
            participantCount: 2,
            hasNonOwnerParticipant: true,
          )
          return CloudSharingResult(didStopSharing: false, hasNonOwnerParticipant: true, error: nil)
        },
      ),
    )

    await manager.task()

    expectNoDifference(tracker.snapshot, WorkflowSnapshot())
    #expect(manager.access(for: spaceID) == .setupIncomplete)

    manager.shareButtonTapped(spaceID: spaceID)
    let disclosure = try #require(manager.consumeSensitiveDataDisclosure())
    await manager.sensitiveDataDisclosureConfirmed(disclosure)

    expectNoDifference(
      tracker.snapshot,
      WorkflowSnapshot(prepareCount: 1, existingPresentationCount: 1, refreshCount: 1),
    )
    #expect(manager.access(for: spaceID) == .owner)
    #expect(manager.lastError == nil)
  }

  @Test
  func `owner management requires disclosure while participant details open directly`() async throws {
    let spaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000130"))
    let record = SpaceRecord(from: Space(id: spaceID, name: "Team"))
    let share = CKShare(rootRecord: CKRecord(recordType: SpaceRecord.tableName))

    let ownerTracker = WorkflowTracker()
    let owner = makeExistingShareManager(
      spaceID: spaceID,
      record: record,
      share: share,
      projection: projection(
        hasMetadata: true,
        ownerIsCurrentUser: true,
        hasShare: true,
        participantCount: 2,
        hasNonOwnerParticipant: true,
      ),
      tracker: ownerTracker,
    )
    await owner.task()

    owner.manageSharingButtonTapped(spaceID: spaceID)
    #expect(owner.pendingDisclosure?.intent == .manage)
    #expect(ownerTracker.existingPresentationCount == 0)
    let disclosure = try #require(owner.consumeSensitiveDataDisclosure())
    await owner.sensitiveDataDisclosureConfirmed(disclosure)
    #expect(ownerTracker.existingPresentationCount == 1)

    let viewerTracker = WorkflowTracker()
    let viewer = makeExistingShareManager(
      spaceID: spaceID,
      record: record,
      share: share,
      projection: projection(
        hasMetadata: true,
        hasShare: true,
        participantPermission: .readOnly,
        participantCount: 2,
        hasNonOwnerParticipant: true,
      ),
      tracker: viewerTracker,
    )
    await viewer.task()

    await viewer.sharedSpaceDetailsButtonTapped(spaceID: spaceID)
    #expect(viewer.pendingDisclosure == nil)
    #expect(viewerTracker.existingPresentationCount == 1)
  }

  @Test
  func `manage disclosure revalidates owner role before presentation`() async throws {
    let spaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000133"))
    let record = SpaceRecord(from: Space(id: spaceID, name: "Team"))
    let share = CKShare(rootRecord: CKRecord(recordType: SpaceRecord.tableName))
    let tracker = WorkflowTracker()
    var currentProjection = projection(
      hasMetadata: true,
      ownerIsCurrentUser: true,
      hasShare: true,
      participantCount: 2,
      hasNonOwnerParticipant: true,
    )
    let manager = SpaceSharingManager(
      client: SpaceSharingClient(
        spaceIDs: { [spaceID] },
        context: { _ in SpaceSharingContext(record: record, projection: currentProjection) },
        prepareForSharing: {
        },
        createShare: { _ in share },
        existingShare: { _ in share },
        acceptShare: { _ in },
        stopSharing: { _ in },
        refreshAfterSharing: { tracker.refreshCount += 1 },
      ),
      presentation: CloudSharingPresentationClient(
        presentFirstShare: { _ in
          Issue.record("First-share presentation was not expected")
          return CloudSharingResult(
            didStopSharing: false,
            hasNonOwnerParticipant: false,
            error: nil,
          )
        },
        presentExistingShare: { _ in
          tracker.existingPresentationCount += 1
          return CloudSharingResult(
            didStopSharing: false,
            hasNonOwnerParticipant: true,
            error: nil,
          )
        },
      ),
    )
    await manager.task()

    manager.manageSharingButtonTapped(spaceID: spaceID)
    let disclosure = try #require(manager.consumeSensitiveDataDisclosure())
    currentProjection = projection(
      hasMetadata: true,
      hasShare: true,
      participantPermission: .readOnly,
      participantCount: 2,
      hasNonOwnerParticipant: true,
    )

    await manager.sensitiveDataDisclosureConfirmed(disclosure)

    #expect(tracker.existingPresentationCount == 0)
    #expect(tracker.refreshCount == 0)
    #expect(manager.access(for: spaceID) == .viewer)
    #expect(manager.lastError == "Only the owner can manage participants and sharing permissions.")
  }

  @Test
  func `captured disclosure survives the alert primary dismissal order`() async throws {
    let spaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000132"))
    let record = SpaceRecord(from: Space(id: spaceID, name: "Team"))
    let share = CKShare(rootRecord: CKRecord(recordType: SpaceRecord.tableName))
    let tracker = WorkflowTracker()
    let manager = makeExistingShareManager(
      spaceID: spaceID,
      record: record,
      share: share,
      projection: projection(
        hasMetadata: true,
        ownerIsCurrentUser: true,
        hasShare: true,
        participantCount: 2,
        hasNonOwnerParticipant: true,
      ),
      tracker: tracker,
    )
    await manager.task()

    manager.manageSharingButtonTapped(spaceID: spaceID)
    let disclosure = try #require(manager.consumeSensitiveDataDisclosure())

    manager.sensitiveDataDisclosureCancelled()
    await manager.sensitiveDataDisclosureConfirmed(disclosure)

    #expect(tracker.existingPresentationCount == 1)
    #expect(manager.lastError == nil)
  }

  @Test
  func `owner stop sharing through the native panel retains the local hierarchy`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let space = Space(name: "Owner data", sortOrder: 1)
    persistence.saveSpace(space)
    persistence.saveBreakpointRules([BreakpointRule(name: "Keep me")], forSpace: space.id)
    let capture = CaptureRunRecord(spaceId: space.id, name: "Keep session")
    try persistence.captureStore.saveRun(capture)

    let record = SpaceRecord(from: space)
    let share = CKShare(rootRecord: CKRecord(recordType: SpaceRecord.tableName))
    var currentProjection = projection(
      hasLocalProvenance: true,
      hasMetadata: true,
      ownerIsCurrentUser: true,
      hasShare: true,
      participantCount: 2,
      hasNonOwnerParticipant: true,
    )
    let tracker = WorkflowTracker()
    let manager = SpaceSharingManager(
      client: SpaceSharingClient(
        spaceIDs: { [space.id] },
        context: { _ in SpaceSharingContext(record: record, projection: currentProjection) },
        prepareForSharing: {
        },
        createShare: { _ in share },
        existingShare: { _ in share },
        acceptShare: { _ in },
        stopSharing: { _ in
          Issue.record("The saved-share panel owns an explicit Stop Sharing action")
        },
        refreshAfterSharing: { tracker.refreshCount += 1 },
      ),
      presentation: CloudSharingPresentationClient(
        presentFirstShare: { _ in
          Issue.record("First-share presentation was not expected")
          return CloudSharingResult(didStopSharing: false, hasNonOwnerParticipant: false, error: nil)
        },
        presentExistingShare: { _ in
          tracker.existingPresentationCount += 1
          currentProjection = projection(
            hasLocalProvenance: true,
            hasMetadata: true,
            ownerIsCurrentUser: true,
          )
          return CloudSharingResult(didStopSharing: true, hasNonOwnerParticipant: false, error: nil)
        },
      ),
    )

    await manager.task()
    manager.manageSharingButtonTapped(spaceID: space.id)
    let disclosure = try #require(manager.consumeSensitiveDataDisclosure())
    await manager.sensitiveDataDisclosureConfirmed(disclosure)

    #expect(manager.access(for: space.id) == .personal)
    expectNoDifference(tracker.snapshot, WorkflowSnapshot(existingPresentationCount: 1, refreshCount: 1))
    #expect(persistence.loadSpaces().contains { $0.id == space.id })
    expectNoDifference(persistence.loadBreakpointRules(forSpace: space.id).map(\.name), ["Keep me"])
    try expectNoDifference(persistence.captureStore.loadRuns(forSpace: space.id).map(\.id), [capture.id])
  }

  @Test
  func `native cloud sharing options never allow public access`() {
    let options = CloudSharingPresenter.allowedOptions

    #expect(options.contains(.allowPrivate))
    #expect(options.contains(.allowReadOnly))
    #expect(options.contains(.allowReadWrite))
    #expect(!options.contains(.allowPublic))
  }

  private func projection(
    isDefault: Bool = false,
    hasLocalProvenance: Bool = false,
    hasMetadata: Bool = false,
    ownerIsCurrentUser: Bool = false,
    hasShare: Bool = false,
    isPrivateShare: Bool = true,
    participantPermission: SpaceAccessProjection.ParticipantPermission = .unavailable,
    participantCount: Int = 0,
    hasNonOwnerParticipant: Bool = false,
    syncIsAvailable: Bool = true,
  ) -> SpaceAccessProjection {
    SpaceAccessProjection(
      isDefault: isDefault,
      hasLocalProvenance: hasLocalProvenance,
      hasMetadata: hasMetadata,
      ownerIsCurrentUser: ownerIsCurrentUser,
      hasShare: hasShare,
      isPrivateShare: isPrivateShare,
      participantPermission: participantPermission,
      participantCount: participantCount,
      hasNonOwnerParticipant: hasNonOwnerParticipant,
      syncIsAvailable: syncIsAvailable,
    )
  }

  private func makeExistingShareManager(
    spaceID: UUID,
    record: SpaceRecord,
    share: CKShare,
    projection: SpaceAccessProjection,
    tracker: WorkflowTracker,
  ) -> SpaceSharingManager {
    SpaceSharingManager(
      client: SpaceSharingClient(
        spaceIDs: { [spaceID] },
        context: { _ in SpaceSharingContext(record: record, projection: projection) },
        prepareForSharing: {
        },
        createShare: { _ in share },
        existingShare: { _ in share },
        acceptShare: { _ in },
        stopSharing: { _ in },
        refreshAfterSharing: { tracker.refreshCount += 1 },
      ),
      presentation: CloudSharingPresentationClient(
        presentFirstShare: { _ in
          Issue.record("First-share presentation was not expected")
          return CloudSharingResult(
            didStopSharing: false,
            hasNonOwnerParticipant: false,
            error: nil,
          )
        },
        presentExistingShare: { _ in
          tracker.existingPresentationCount += 1
          return CloudSharingResult(
            didStopSharing: false,
            hasNonOwnerParticipant: true,
            error: nil,
          )
        },
      ),
    )
  }
}

@MainActor
private final class WorkflowTracker {
  var prepareCount = 0
  var createCount = 0
  var existingPresentationCount = 0
  var stopCount = 0
  var refreshCount = 0

  var snapshot: WorkflowSnapshot {
    WorkflowSnapshot(
      prepareCount: prepareCount,
      createCount: createCount,
      existingPresentationCount: existingPresentationCount,
      stopCount: stopCount,
      refreshCount: refreshCount,
    )
  }
}

private struct WorkflowSnapshot: Equatable {
  var prepareCount = 0
  var createCount = 0
  var existingPresentationCount = 0
  var stopCount = 0
  var refreshCount = 0
}
