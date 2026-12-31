import ComposableArchitecture
import Foundation
import LensFoundation
import ManageSpacesFeature
import SpaceAccessClient
import SpaceManagementClient
import Testing

@MainActor
struct SpaceEditingTests {
  private let work: Space = .init(id: UUID(1), name: "Work", sortOrder: 1)

  @Test
  func `renaming saves the trimmed name`() async {
    let updated = LockIsolated<[Space]>([])
    var initial = SpaceEditing.State()
    initial.sharing = [work.id: .init(access: .personal, participantCount: 0)]
    let store = TestStore(initialState: initial) { SpaceEditing() } withDependencies: {
      $0.spaceManagement.updateSpace = { space in updated.withValue { $0.append(space) } }
    }

    await store.send(.renameButtonTapped(work)) {
      $0.nameDraft = "Work"
      $0.renamingSpaceId = work.id
    }
    await store.send(.binding(.set(\.nameDraft, "  Research  "))) { $0.nameDraft = "  Research  " }
    await store.send(.renameCommitted(work)) { $0.renamingSpaceId = nil }
    await store.finish()

    var expected = work
    expected.name = "Research"
    #expect(updated.value == [expected])
  }

  @Test
  func `an unchanged or empty name saves nothing`() async {
    var initial = SpaceEditing.State()
    initial.sharing = [work.id: .init(access: .personal, participantCount: 0)]
    initial.renamingSpaceId = work.id
    initial.nameDraft = "   "
    let store = TestStore(initialState: initial) { SpaceEditing() }

    await store.send(.renameCommitted(work)) { $0.renamingSpaceId = nil }
  }

  @Test
  func `losing edit access closes the rename and the delete confirmation`() async {
    var initial = SpaceEditing.State()
    initial.sharing = [work.id: .init(access: .personal, participantCount: 0)]
    initial.renamingSpaceId = work.id
    initial.deletingSpace = work
    let store = TestStore(initialState: initial) { SpaceEditing() }
    let viewer = SpaceSharingSnapshot(statuses: [work.id: .init(access: .viewer, participantCount: 2)])

    await store.send(.sharingChanged(viewer)) {
      $0.sharing = viewer.statuses
      $0.renamingSpaceId = nil
      $0.deletingSpace = nil
    }
  }

  @Test
  func `a delete asks with what goes, then removes the Space and tells the parent`() async {
    let deleted = LockIsolated<[UUID]>([])
    let contents = SpaceContents(savedSessions: 3, savedRequests: 12, rules: 2)
    var initial = SpaceEditing.State()
    initial.sharing = [work.id: .init(access: .personal, participantCount: 0)]
    let store = TestStore(initialState: initial) { SpaceEditing() } withDependencies: {
      $0.spaceManagement.contents = { [work] id in id == work.id ? contents : nil }
      $0.spaceManagement.deleteSpace = { id in deleted.withValue { $0.append(id) } }
    }

    await store.send(.deleteButtonTapped(work))
    await store.receive(\.spaceContentsLoaded) {
      $0.deletingContents = contents
      $0.deletingSpace = work
    }
    #expect(deleted.value.isEmpty)
    await store.send(.deleteConfirmationButtonTapped) { $0.deletingSpace = nil }
    await store.receive(\.delegate.spaceDeleted)
    #expect(deleted.value == [work.id])
  }

  @Test
  func `a Space that became read-only while its contents were counted isn't asked about`() async {
    var initial = SpaceEditing.State()
    initial.sharing = [work.id: .init(access: .viewer, participantCount: 2)]
    let store = TestStore(initialState: initial) { SpaceEditing() }

    await store.send(.spaceContentsLoaded(work, SpaceContents(rules: 2)))
  }

  @Test
  func `only a personal Space can be deleted`() async {
    var initial = SpaceEditing.State()
    initial.sharing = [work.id: .init(access: .owner, participantCount: 2)]
    let store = TestStore(initialState: initial) { SpaceEditing() }

    await store.send(.deleteButtonTapped(work))
    await store.send(.deleteButtonTapped(.makeDefault()))
  }

  @Test
  func `a stale sharing action does nothing`() async {
    var initial = SpaceEditing.State()
    initial.sharing = [work.id: .init(access: .owner, participantCount: 2)]
    let store = TestStore(initialState: initial) { SpaceEditing() }

    await store.send(.sharingActionButtonTapped(spaceId: work.id, action: .share))
  }
}
