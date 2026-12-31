import ComposableArchitecture
import CustomDump
import Foundation
import LensFoundation
import SpaceAccessClient
import SpacesFeature
import Testing
import ThemeUI

private struct SpaceFeatureTestError: LocalizedError {
  let message: String

  var errorDescription: String? {
    message
  }
}

@MainActor
struct SpaceFeatureTests {
  @Test
  func `creating a space uses controlled id date and next sort order`() async throws {
    let createdAt = Date(timeIntervalSinceReferenceDate: 101)
    let defaultSpace = makeDefaultSpace()
    let spaceID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000101"))
    let expectedSpace = Space(
      id: spaceID,
      name: "Research",
      colorHex: "#EF8C62",
      sortOrder: 1,
      createdAt: createdAt,
    )
    var registeredPersonalSpaceIDs = [UUID]()
    let savedSpaces = LockIsolated([Space]())
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace])) {
      SpaceFeature()
    } withDependencies: {
      $0.date.now = createdAt
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .unavailable },
        personalSpaceCreated: { registeredPersonalSpaceIDs.append($0) },
        requestRefresh: { _ in },
      )
      $0.spacePersistence.saveSpaceMetadata = {
        savedSpaces.append($0)
        return $0
      }
      $0.uuid = UUIDGenerator { spaceID }
    }

    await store.send(.createSpaceButtonTapped(name: "Research", colorHex: "#EF8C62")) {
      $0.spaces = [defaultSpace, expectedSpace]
    }
    #expect(savedSpaces.value == [expectedSpace])
    expectNoDifference(registeredPersonalSpaceIDs, [spaceID])
  }

  @Test
  func `account recovery barrier rejects create and reorder writes`() async throws {
    let defaultSpace = makeDefaultSpace()
    let space = try makeSpace(id: "00000000-0000-0000-0000-000000000102", name: "Existing")
    let createdSpaces = LockIsolated([Space]())
    let reorders = LockIsolated([[UUID]]())
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace, space])) {
      SpaceFeature()
    } withDependencies: {
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .personal },
        workspaceMutationsAllowed: { false },
        requestRefresh: { _ in },
      )
      $0.spacePersistence.saveSpaceMetadata = {
        createdSpaces.append($0)
        return $0
      }
      $0.spacePersistence.reorderSpacePreferences = {
        reorders.append($0)
        return [defaultSpace, space]
      }
    }

    await store.send(.createSpaceButtonTapped(name: "Blocked", colorHex: "#EF8C62")) {
      $0.mutationNotice = .spaceUnavailable
    }
    await store.send(.spacesReordered([defaultSpace.id, space.id]))

    expectNoDifference(createdSpaces.value, [])
    expectNoDifference(reorders.value, [])
  }

  @Test
  func `created space event inserts the provided value without dependencies`() async throws {
    let defaultSpace = makeDefaultSpace()
    let createdSpace = try Space(
      id: #require(UUID(uuidString: "00000000-0000-0000-0000-000000000151")),
      name: "Bridge",
      colorHex: "#EF8C62",
      sortOrder: 3,
      createdAt: Date(timeIntervalSinceReferenceDate: 151),
      isShared: true,
    )
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace])) {
      SpaceFeature()
    }

    await store.send(.spaceCreated(createdSpace)) {
      $0.spaces = [defaultSpace, createdSpace]
    }
  }

  @Test
  func `switching to unknown or current space is a no-op`() async throws {
    let defaultSpace = makeDefaultSpace()
    let space = try makeSpace(id: "00000000-0000-0000-0000-000000000201", name: "Work")
    let unknown = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000202"))
    let savedActiveSpaceIds = LockIsolated([UUID]())
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace, space])) {
      SpaceFeature()
    } withDependencies: {
      $0.spacePersistence.saveActiveSpaceId = { savedActiveSpaceIds.append($0) }
    }

    await store.send(.spaceSelected(unknown))
    await store.send(.spaceSelected(Space.defaultID))
    #expect(savedActiveSpaceIds.value.isEmpty)
    await store.send(.spaceSelected(space.id)) {
      $0.activeSpaceId = space.id
    }
    #expect(savedActiveSpaceIds.value == [space.id])
  }

  @Test
  func `failed active space persistence keeps the current selection and reports the failure`() async throws {
    let defaultSpace = makeDefaultSpace()
    let space = try makeSpace(id: "00000000-0000-0000-0000-000000000203", name: "Work")
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace, space])) {
      SpaceFeature()
    } withDependencies: {
      $0.spacePersistence.reloadSpaces = { [defaultSpace, space] }
      $0.spacePersistence.saveActiveSpaceId = { _ in
        throw SpaceFeatureTestError(message: "Active Space write failed")
      }
    }

    await store.send(.spaceSelected(space.id)) {
      $0.mutationNotice = .persistenceFailed("Active Space write failed")
    }

    #expect(store.state.activeSpaceId == Space.defaultID)
  }

  @Test
  func `updating a space replaces the matching value`() async throws {
    let defaultSpace = makeDefaultSpace()
    var space = try makeSpace(id: "00000000-0000-0000-0000-000000000301", name: "Before")
    var committedSpaceIDs = [UUID]()
    let savedSpaces = LockIsolated([Space]())
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace, space])) {
      SpaceFeature()
    } withDependencies: {
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .owner },
        requestRefresh: { _ in },
        workspaceMutationCommitted: {
          committedSpaceIDs.append($0)
          return .owner
        },
      )
      $0.spacePersistence.saveSpaceMetadata = {
        savedSpaces.append($0)
        return $0
      }
    }

    space.name = "After"
    space.colorHex = "#EF6297"

    await store.send(.spaceUpdated(space)) {
      $0.spaces = [defaultSpace, space]
    }
    await store.receive(\.workspaceMutationSettled)
    #expect(savedSpaces.value == [space])
    expectNoDifference(committedSpaceIDs, [space.id])
  }

  @Test
  func `later successful sync clears an older pending space notice`() async throws {
    let defaultSpace = makeDefaultSpace()
    var space = try makeSpace(id: "00000000-0000-0000-0000-000000000302", name: "Before")
    var settlements: [WorkspaceMutationSettlement] = [
      .pending("The network is unavailable."),
      .synchronized(.owner),
    ]
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace, space])) {
      SpaceFeature()
    } withDependencies: {
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .owner },
        requestRefresh: { _ in },
        workspaceMutationSettlement: { _ in settlements.removeFirst() },
      )
      $0.spacePersistence.saveSpaceMetadata = { $0 }
    }

    space.name = "Saved while offline"
    await store.send(.spaceUpdated(space)) {
      $0.spaces = [defaultSpace, space]
    }
    await store.receive(\.workspaceMutationSettled) {
      $0.mutationNotice = .synchronizationPending(
        "The change was saved on this Mac but has not synchronized yet. The network is unavailable."
      )
    }

    space.name = "Saved and synchronized"
    await store.send(.spaceUpdated(space)) {
      $0.mutationNotice = nil
      $0.spaces = [defaultSpace, space]
    }
    await store.receive(\.workspaceMutationSettled)

    #expect(store.state.mutationNotice == nil)
  }

  @Test
  func `the active space is published to the shared key`() async throws {
    let defaultSpace = makeDefaultSpace()
    let space = try makeSpace(id: "00000000-0000-0000-0000-000000000402", name: "Published")
    let storage = InMemoryStorage()
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace, space])) {
      SpaceFeature()
    } withDependencies: {
      $0.defaultInMemoryStorage = storage
      $0.spacePersistence.saveActiveSpaceId = { _ in }
    }

    await store.send(.spaceSelected(space.id)) {
      $0.activeSpaceId = space.id
    }
    withDependencies {
      $0.defaultInMemoryStorage = storage
    } operation: {
      @Shared(.activeSpaceID) var activeSpaceID
      #expect(activeSpaceID == space.id)
    }
  }

  @Test
  func `deleting active space falls back to default and removes its theme`() async throws {
    let defaultSpace = makeDefaultSpace()
    let space = try makeSpace(id: "00000000-0000-0000-0000-000000000401", name: "Temp")
    let snapshot = makeSnapshot(hex: "#EF8C62")
    let deletedSpaceIds = LockIsolated([UUID]())
    let store = TestStore(
      initialState: SpaceFeature.State(
        activeSpaceId: space.id,
        spaces: [defaultSpace, space],
        spaceThemes: [space.id: snapshot],
      )
    ) {
      SpaceFeature()
    } withDependencies: {
      $0.spacePersistence.deletePersonalSpace = {
        deletedSpaceIds.append($0)
        return [defaultSpace]
      }
    }

    await store.send(.deleteSpaceButtonTapped(space.id)) {
      $0.activeSpaceId = Space.defaultID
      $0.spaces = [defaultSpace]
      $0.spaceThemes = [:]
    }
    #expect(deletedSpaceIds.value == [space.id])
  }

  @Test
  func `default space cannot be deleted`() async {
    let deletedSpaceIds = LockIsolated([UUID]())
    let store = TestStore(initialState: SpaceFeature.State(spaces: [makeDefaultSpace()])) {
      SpaceFeature()
    } withDependencies: {
      $0.spacePersistence.deletePersonalSpace = {
        deletedSpaceIds.append($0)
        return []
      }
    }

    await store.send(.deleteSpaceButtonTapped(Space.defaultID))
    #expect(deletedSpaceIds.value.isEmpty)
  }

  @Test
  func `stored theme updates snapshot map without rewriting identity color`() async throws {
    let defaultSpace = makeDefaultSpace()
    let space = try makeSpace(id: "00000000-0000-0000-0000-000000000501", name: "Theme")
    let snapshot = makeSnapshot(hex: "#F2D66D")
    let savedSpaces = LockIsolated([Space]())
    let savedThemeSnapshots = LockIsolated([ThemeManager.ThemeSnapshot]())
    let savedThemeSpaceIds = LockIsolated([UUID]())
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace, space])) {
      SpaceFeature()
    } withDependencies: {
      $0.spacePersistence.saveSpaceMetadata = {
        savedSpaces.append($0)
        return $0
      }
      $0.spacePersistence.saveSpaceTheme = { data, spaceId in
        savedThemeSpaceIds.append(spaceId)
        if let data, let snapshot = try? JSONDecoder().decode(ThemeManager.ThemeSnapshot.self, from: data) {
          savedThemeSnapshots.append(snapshot)
        }
        return data
      }
    }

    await store.send(.themeStored(snapshot: snapshot, spaceId: space.id)) {
      $0.spaceThemes = [space.id: snapshot]
    }
    #expect(savedSpaces.value.isEmpty)
    #expect(savedThemeSnapshots.value == [snapshot])
    #expect(savedThemeSpaceIds.value == [space.id])
  }

  @Test
  func `sync preparation ignores an already committed Viewer theme`() async throws {
    let defaultSpace = makeDefaultSpace()
    let shared = try makeSpace(id: "00000000-0000-0000-0000-000000000502", name: "Shared")
    let snapshot = makeSnapshot(hex: "#F2D66D")
    var refreshes = [UUID]()
    let writes = LockIsolated([UUID]())
    let store = TestStore(
      initialState: SpaceFeature.State(
        spaces: [defaultSpace, shared],
        spaceThemes: [shared.id: snapshot],
      )
    ) {
      SpaceFeature()
    } withDependencies: {
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .viewer },
        requestRefresh: { refreshes.append($0) },
      )
      $0.spacePersistence.saveSpaceTheme = { data, spaceId in
        writes.append(spaceId)
        return data
      }
    }

    await store.send(.themeStored(snapshot: snapshot, spaceId: shared.id))

    expectNoDifference(refreshes, [])
    expectNoDifference(writes.value, [])
    #expect(store.state.mutationNotice == nil)
  }

  @Test
  func `viewer metadata mutation reloads authoritative state and requests access refresh`() async throws {
    let defaultSpace = makeDefaultSpace()
    let authoritative = try makeSpace(id: "00000000-0000-0000-0000-000000000601", name: "Server")
    var proposed = authoritative
    proposed.name = "Local edit"
    var refreshes = [UUID]()
    let writes = LockIsolated([Space]())
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace, authoritative])) {
      SpaceFeature()
    } withDependencies: {
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .viewer },
        requestRefresh: { refreshes.append($0) },
      )
      $0.spacePersistence.reloadSpaces = { [defaultSpace, authoritative] }
      $0.spacePersistence.reloadSpaceThemes = { [:] }
      $0.spacePersistence.saveSpaceMetadata = {
        writes.append($0)
        return $0
      }
    }

    await store.send(.spaceUpdated(proposed)) {
      $0.mutationNotice = .accessChangedToViewer
    }

    expectNoDifference(writes.value, [])
    expectNoDifference(refreshes, [authoritative.id])
    expectNoDifference(store.state.spaces, [defaultSpace, authoritative])
  }

  @Test
  func `viewer reorder commits private preferences and publishes returned order`() async throws {
    let defaultSpace = makeDefaultSpace()
    let spaceB = try makeSpace(id: "00000000-0000-0000-0000-000000000701", name: "B")
    var spaceC = try makeSpace(id: "00000000-0000-0000-0000-000000000702", name: "C")
    spaceC.sortOrder = 2
    var committedB = spaceB
    committedB.sortOrder = 2
    var committedC = spaceC
    committedC.sortOrder = 1
    let committed = [defaultSpace, committedC, committedB]
    let reorders = LockIsolated([[UUID]]())
    let orderedIDs = committed.map(\.id)
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace, spaceB, spaceC])) {
      SpaceFeature()
    } withDependencies: {
      $0.spaceAccess = SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { _ in })
      $0.spacePersistence.reorderSpacePreferences = {
        reorders.append($0)
        return committed
      }
    }

    await store.send(.spacesReordered(orderedIDs)) {
      $0.spaces = committed
    }

    expectNoDifference(reorders.value, [orderedIDs])
  }

  @Test
  func `shared root delete is rejected before persistence`() async throws {
    let defaultSpace = makeDefaultSpace()
    let shared = try makeSpace(id: "00000000-0000-0000-0000-000000000801", name: "Shared")
    let deletes = LockIsolated([UUID]())
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace, shared])) {
      SpaceFeature()
    } withDependencies: {
      $0.spaceAccess = SpaceAccessClient(access: { _ in .owner }, requestRefresh: { _ in })
      $0.spacePersistence.deletePersonalSpace = {
        deletes.append($0)
        return [defaultSpace]
      }
      $0.spacePersistence.reloadSpaces = { [defaultSpace, shared] }
      $0.spacePersistence.reloadSpaceThemes = { [:] }
    }

    await store.send(.deleteSpaceButtonTapped(shared.id)) {
      $0.mutationNotice = .sharedSpaceCannotBeDeleted
    }

    expectNoDifference(deletes.value, [])
    expectNoDifference(store.state.spaces, [defaultSpace, shared])
  }

  @Test
  func `persistence rejects shared root delete when access projection is stale`() async throws {
    let defaultSpace = makeDefaultSpace()
    let shared = try makeSpace(id: "00000000-0000-0000-0000-000000000802", name: "Shared")
    var refreshes = [UUID]()
    let store = TestStore(initialState: SpaceFeature.State(spaces: [defaultSpace, shared])) {
      SpaceFeature()
    } withDependencies: {
      $0.spaceAccess = SpaceAccessClient(
        access: { _ in .personal },
        requestRefresh: { refreshes.append($0) },
      )
      $0.spacePersistence.deletePersonalSpace = { _ in
        throw SpacePersistenceError.sharedSpaceRequiresSharingWorkflow
      }
      $0.spacePersistence.reloadSpaces = { [defaultSpace, shared] }
      $0.spacePersistence.reloadSpaceThemes = { [:] }
    }

    await store.send(.deleteSpaceButtonTapped(shared.id)) {
      $0.mutationNotice = .sharedSpaceCannotBeDeleted
    }

    expectNoDifference(refreshes, [shared.id])
    expectNoDifference(store.state.spaces, [defaultSpace, shared])
  }

  private func makeDefaultSpace() -> Space {
    Space(
      id: Space.defaultID,
      name: "Default",
      colorHex: Space.defaultColorHex,
      sortOrder: 0,
      createdAt: Date(timeIntervalSinceReferenceDate: 0),
    )
  }

  private func makeSnapshot(hex: String) -> ThemeManager.ThemeSnapshot {
    ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: [
        ThemeManager.ThemeSnapshot.Dot(baseHex: hex, x: 0.1, y: -0.1, shade: 1)
      ],
      intensity: 0.5,
      noise: 0,
      activeDotIndex: 0,
    )
  }

  private func makeSpace(id: String, name: String) throws -> Space {
    try Space(
      id: #require(UUID(uuidString: id)),
      name: name,
      sortOrder: 1,
      createdAt: Date(timeIntervalSinceReferenceDate: 1),
    )
  }
}

extension LockIsolated {
  fileprivate func append<Element: Sendable>(_ element: Element) where Value == [Element] {
    withValue { $0.append(element) }
  }
}
