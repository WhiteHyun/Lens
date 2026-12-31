import ComposableArchitecture
import Foundation
import LensFoundation
import SpaceAccessClient
import SpaceManagementClient

@Reducer
public struct SpaceEditing {
  @ObservableState
  public struct State: Equatable {
    public var deletingContents: SpaceContents?
    public var deletingSpace: Space?
    public var isSharingWorking = false
    public var nameDraft = ""
    public var renamingSpaceId: UUID?
    public var sharing: [UUID: SpaceSharingStatus] = [:]

    public init() {
    }

    public func sharingStatus(for spaceId: UUID) -> SpaceSharingStatus {
      sharing[spaceId]
        ?? SpaceSharingStatus(access: spaceId == Space.defaultID ? .personal : .unavailable, participantCount: 0)
    }

    public func role(for spaceId: UUID) -> SpaceRolePresentation {
      SpaceRolePresentation(access: sharingStatus(for: spaceId).access)
    }
  }

  public enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case delegate(Delegate)
    case deleteButtonTapped(Space)
    case deleteCancelButtonTapped
    case deleteConfirmationButtonTapped
    case renameButtonTapped(Space)
    case renameCancelled
    case renameCommitted(Space)
    case sharingActionButtonTapped(spaceId: UUID, action: SpaceRolePresentation.SharingAction)
    case sharingChanged(SpaceSharingSnapshot)
    case spaceContentsLoaded(Space, SpaceContents?)
    case task

    @CasePathable
    public enum Delegate: Equatable {
      case spaceDeleted(UUID)
    }
  }

  @Dependency(\.spaceManagement) var spaceManagement

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding, .delegate:
        return .none

      case let .deleteButtonTapped(space):
        guard !space.isDefault, state.role(for: space.id).canDelete else { return .none }
        return .run { [spaceManagement] send in
          await send(.spaceContentsLoaded(space, spaceManagement.contents(space.id)))
        }

      case .deleteCancelButtonTapped:
        state.deletingSpace = nil
        return .none

      case .deleteConfirmationButtonTapped:
        guard let space = state.deletingSpace else { return .none }
        state.deletingSpace = nil
        guard state.role(for: space.id).canDelete else { return .none }
        return .run { [spaceManagement] send in
          await spaceManagement.deleteSpace(space.id)
          await send(.delegate(.spaceDeleted(space.id)))
        }

      case let .renameButtonTapped(space):
        guard state.role(for: space.id).canEditIdentity else { return .none }
        state.nameDraft = space.name
        state.renamingSpaceId = space.id
        return .none

      case .renameCancelled:
        state.renamingSpaceId = nil
        return .none

      case let .renameCommitted(space):
        guard state.renamingSpaceId == space.id else { return .none }
        state.renamingSpaceId = nil
        guard state.role(for: space.id).canEditIdentity else { return .none }
        let trimmed = state.nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != space.name else { return .none }
        var updated = space
        updated.name = trimmed
        return .run { [spaceManagement, updated] _ in await spaceManagement.updateSpace(updated) }

      case let .sharingActionButtonTapped(spaceId, action):
        guard spaceId != Space.defaultID, state.role(for: spaceId).sharingAction == action else { return .none }
        return .run { [spaceManagement] _ in
          switch action {
          case .share, .retry:
            await spaceManagement.shareSpace(spaceId)
          case .manage:
            await spaceManagement.manageSharing(spaceId)
          case .details:
            await spaceManagement.showSharedSpaceDetails(spaceId)
          }
        }

      case let .sharingChanged(snapshot):
        state.sharing = snapshot.statuses
        state.isSharingWorking = snapshot.isWorking
        if let renamingSpaceId = state.renamingSpaceId, !state.role(for: renamingSpaceId).canEditIdentity {
          state.renamingSpaceId = nil
        }
        if let deletingSpace = state.deletingSpace, !state.role(for: deletingSpace.id).canDelete {
          state.deletingSpace = nil
        }
        return .none

      case let .spaceContentsLoaded(space, contents):
        guard state.role(for: space.id).canDelete else { return .none }
        state.deletingContents = contents
        state.deletingSpace = space
        return .none

      case .task:
        return .run { [spaceManagement] send in
          for await snapshot in await spaceManagement.sharing() {
            await send(.sharingChanged(snapshot))
          }
        }
      }
    }
  }
}
