import ComposableArchitecture
import Foundation
import LensFoundation
import ManageSpacesFeature
import SpaceAccessClient
import SpaceManagementClient
import Testing

@MainActor
struct ManageSpacesTests {
  @Test
  func `deleting a Space reloads the panel summaries`() async {
    let work = Space(id: UUID(1), name: "Work", sortOrder: 1)
    let summaries = SpaceSummaries(ruleCounts: [Space.defaultID: 3])
    var initial = ManageSpaces.State()
    initial.editing.sharing = [work.id: .init(access: .personal, participantCount: 0)]
    initial.editing.deletingSpace = work
    let store = TestStore(initialState: initial) { ManageSpaces() } withDependencies: {
      $0.spaceManagement.deleteSpace = { _ in }
      $0.spaceManagement.summaries = { summaries }
    }

    await store.send(.editing(.deleteConfirmationButtonTapped)) { $0.editing.deletingSpace = nil }
    await store.receive(\.editing.delegate.spaceDeleted)
    await store.receive(\.summariesLoaded) { $0.summaries = summaries }
  }

  @Test
  func `tapping a panel asks the app to switch`() async {
    let switched = LockIsolated<[UUID]>([])
    let store = TestStore(initialState: ManageSpaces.State()) { ManageSpaces() } withDependencies: {
      $0.spaceManagement.switchSpace = { id in switched.withValue { $0.append(id) } }
    }

    await store.send(.spacePanelTapped(UUID(2)))
    await store.finish()
    #expect(switched.value == [UUID(2)])
  }

  @Test
  func `opening the manager follows sharing and clears a leftover rename`() async {
    let work = Space(id: UUID(1), name: "Work", sortOrder: 1)
    let snapshot = SpaceSharingSnapshot(statuses: [work.id: .init(access: .owner, participantCount: 2)])
    var initial = ManageSpaces.State()
    initial.editing.renamingSpaceId = work.id
    let store = TestStore(initialState: initial) { ManageSpaces() } withDependencies: {
      $0.spaceManagement.summaries = { SpaceSummaries() }
      $0.spaceManagement.sharing = { AsyncStream { $0.yield(snapshot); $0.finish() } }
    }

    await store.send(.task) { $0.editing.renamingSpaceId = nil }
    await store.receive(\.editing.task)
    await store.receive(\.summariesLoaded)
    await store.receive(\.editing.sharingChanged) { $0.editing.sharing = snapshot.statuses }
  }
}
