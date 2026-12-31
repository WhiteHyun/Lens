import ComposableArchitecture
import Foundation
import LensFoundation
import SpaceAccessClient
import SpaceManagementClient

@Reducer
public struct ManageSpaces {
  @ObservableState
  public struct State: Equatable {
    public var editing = SpaceEditing.State()
    public var summaries: SpaceSummaries = .init()

    public init() {
    }

    public func metaLine(for spaceId: UUID) -> String {
      let rules = summaries.ruleCounts[spaceId] ?? 0
      let sessions = summaries.sessionCounts[spaceId] ?? 0
      let ruleCount = rules == 1 ? String(localized: "\(rules) rule") : String(localized: "\(rules) rules")
      let sessionCount = sessions == 1
        ? String(localized: "\(sessions) session")
        : String(localized: "\(sessions) sessions")
      return "\(ruleCount) · \(sessionCount)"
    }
  }

  public enum Action: Equatable {
    case editing(SpaceEditing.Action)
    case spacePanelTapped(UUID)
    case summariesLoaded(SpaceSummaries)
    case task
  }

  @Dependency(\.spaceManagement) var spaceManagement

  public init() {
  }

  public var body: some Reducer<State, Action> {
    Scope(state: \.editing, action: \.editing) {
      SpaceEditing()
    }
    Reduce { state, action in
      switch action {
      case .editing(.delegate(.spaceDeleted)):
        return .run { [spaceManagement] send in
          await send(.summariesLoaded(spaceManagement.summaries()))
        }

      case .editing:
        return .none

      case let .spacePanelTapped(spaceId):
        return .run { [spaceManagement] _ in await spaceManagement.switchSpace(spaceId) }

      case let .summariesLoaded(summaries):
        state.summaries = summaries
        return .none

      case .task:
        state.editing.renamingSpaceId = nil
        state.editing.deletingSpace = nil
        return .merge(
          .run { [spaceManagement] send in
            await send(.summariesLoaded(spaceManagement.summaries()))
          },
          .send(.editing(.task)),
        )
      }
    }
  }
}
