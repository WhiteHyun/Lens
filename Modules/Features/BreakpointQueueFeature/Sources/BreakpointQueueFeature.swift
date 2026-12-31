import BreakpointQueueClient
import ComposableArchitecture
import Foundation
import ProxyEngine

@Reducer
public struct BreakpointQueueFeature {
  @ObservableState
  public struct State: Equatable {
    public internal(set) var isPresented = false
    public internal(set) var selectedInterceptionId: UUID?
    public internal(set) var timesClosedByHand = 0
    public var searchText = ""

    public init() {
    }

    mutating func open(orderedIds: [UUID]) {
      guard !orderedIds.isEmpty else {
        close()
        return
      }
      isPresented = true
      if selectedInterceptionId.map(orderedIds.contains) != true {
        selectedInterceptionId = orderedIds.first
      }
    }

    mutating func close() {
      isPresented = false
      selectedInterceptionId = nil
    }

    mutating func select(_ id: UUID, visibleIds: [UUID]) {
      guard isPresented, visibleIds.contains(id) else { return }
      selectedInterceptionId = id
    }

    mutating func reconcile(activeIds: [UUID], visibleIds: [UUID]) {
      guard !activeIds.isEmpty else {
        close()
        return
      }
      guard isPresented else { return }
      if selectedInterceptionId.map(visibleIds.contains) != true {
        selectedInterceptionId = visibleIds.first
      }
    }
  }

  public enum Action: BindableAction, Equatable {
    case answered([BreakpointAnswer], activeIds: [UUID], visibleIds: [UUID])
    case binding(BindingAction<State>)
    case dismissed
    case interceptionsChanged(activeIds: [UUID], visibleIds: [UUID])
    case openRequested(orderedIds: [UUID])
    case rowSelected(UUID, visibleIds: [UUID])
    case showRequested(UUID, orderedIds: [UUID])
  }

  @Dependency(\.breakpointQueue) private var breakpointQueue

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case let .answered(answers, activeIds, visibleIds):
        guard let selected = state.selectedInterceptionId, answers.contains(where: { $0.id == selected }) else {
          return .none
        }
        let answeredIds = Set(answers.map(\.id))
        state.reconcile(
          activeIds: activeIds.filter { !answeredIds.contains($0) },
          visibleIds: visibleIds.filter { !answeredIds.contains($0) },
        )
        if !state.isPresented {
          state.timesClosedByHand += 1
        }
        return .run { [breakpointQueue] _ in await breakpointQueue.answer(answers) }

      case .binding:
        return .none

      case .dismissed:
        if state.isPresented {
          state.timesClosedByHand += 1
        }
        state.close()
        return .none

      case let .interceptionsChanged(activeIds, visibleIds):
        state.reconcile(activeIds: activeIds, visibleIds: visibleIds)
        return .none

      case let .openRequested(orderedIds):
        state.open(orderedIds: orderedIds)
        return .none

      case let .rowSelected(id, visibleIds):
        state.select(id, visibleIds: visibleIds)
        return .none

      case let .showRequested(id, orderedIds):
        state.searchText = ""
        state.open(orderedIds: orderedIds)
        state.select(id, visibleIds: orderedIds)
        return .none
      }
    }
  }
}

extension BreakpointQueueFeature.State {
  public func listed(_ interceptions: [BreakpointInterception]) -> [BreakpointInterception] {
    let ordered = interceptions.sorted { $0.createdAt < $1.createdAt }
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return ordered }
    return ordered.filter { interception in
      let phase = interception.phase == .request ? "request" : "response"
      return [
        interception.method,
        interception.url,
        interception.host,
        phase,
        interception.matchedRule.name,
      ].contains { $0.localizedCaseInsensitiveContains(query) }
    }
  }

  public func shown(among interceptions: [BreakpointInterception]) -> BreakpointInterception? {
    guard isPresented, let selectedInterceptionId else { return nil }
    return interceptions.first { $0.id == selectedInterceptionId } ?? listed(interceptions).first
  }
}
