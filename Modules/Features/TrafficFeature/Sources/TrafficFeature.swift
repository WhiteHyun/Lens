import AppShellClient
import BreakpointQueueFeature
import ComposableArchitecture
import DockUI
import Foundation
import LensFoundation
import ProxyControlClient
import ProxyEngine
import RequestSenderClient

public enum TrafficPreferenceKey {
  public static let showsUninspectedConnections = "trafficShowsUninspectedConnections"
  public static let detailSideBySide = "trafficDetailSideBySide"
  public static let dockHeight = "trafficDockHeightFraction"
}

@Reducer
public struct TrafficFeature {
  @ObservableState
  public struct State: Equatable {
    public var selectedTransactionId: UUID?
    public var pendingSelection: UUID?
    public var clearsFilterForPendingSelection = false
    public var hiddenSelection: TrafficSelection?
    public var landings = 0
    public var detailPresentation: DetailPresentation = .none
    public var selectedPair: RequestPair?
    public var comparison: RequestPair?
    @Shared(.appStorage(TrafficPreferenceKey.dockHeight)) public var dockHeightFraction: Double = DockGeometry.peekFraction
    public var filter: TrafficFilter = .init()
    public var restoredFilter: TrafficFilter?
    @Shared(.appStorage(TrafficPreferenceKey.showsUninspectedConnections)) public var showsUninspectedConnections = false
    public var queue: BreakpointQueueFeature.State = .init()
    public var sortColumn: TrafficTableColumnID = .time
    public var sortAscending = false
    public var repeatError: String?
    public var isRepeating = false
    public var awaitedRepeat: AwaitedRepeat?
    public var activeSpaceId: UUID = Space.defaultID
    public var access: SpaceAccess = .personal
    @SharedReader(.proxyStatus) public var proxyStatus

    public init() {
    }

    public var isDockOpen: Bool {
      detailPresentation == .dock
    }
  }

  public enum Action: BindableAction, Equatable {
    case activeSpaceChanged(UUID)
    case binding(BindingAction<State>)
    case clearFiltersButtonTapped
    case compareButtonTapped(RequestPair, from: UUID)
    case comparisonTimerFired
    case curlPasted(CurlCommandParser.Request)
    case delegate(Delegate)
    case detailDismissed
    case dockDraggedBack(UUID, comparing: RequestPair?)
    case dockResized(fraction: Double)
    case editAndRepeatButtonTapped(RepeatableRequest)
    case hiddenRepeatTimerFired(UUID)
    case listChanged(selected: TrafficSelection, hidden: TrafficSelection?)
    case pageShown(selected: TrafficSelection, hidden: TrafficSelection?)
    case pendingSelectionResolved(isListed: Bool)
    case recordButtonTapped(isRecording: Bool)
    case repeatButtonTapped(RepeatableRequest, from: RepeatOrigin)
    case repeatErrorDismissed
    case repeatFinished(error: String?, from: RepeatOrigin)
    case repeatHidden(UUID, isFinal: Bool)
    case repeatListed(UUID)
    case saveCaptureButtonTapped
    case saveRequestButtonTapped(RepeatableRequest)
    case newCollectionFromSelectionTapped([RepeatableRequest])
    case openKeyPressed
    case pairSelected(RequestPair?)
    case selectionChanged(UUID?)
    case selectedWithoutOpening(UUID)
    case severalRowsSelected
    case queue(BreakpointQueueFeature.Action)
    case placeRestored(TrafficFilter)
    case showRequested(UUID)
    case showFirstCallTapped(UUID)
    case showRepeatTapped(UUID)
    case sortChosen(TrafficTableColumnID, ascending: Bool)
    case uninspectedConnectionsButtonTapped
    case workspaceAccessChanged(SpaceAccess)

    @CasePathable
    public enum Delegate: Equatable {
      case curlPasted(CurlCommandParser.Request)
      case editAndRepeat(RepeatableRequest)
      case saveRequest(RepeatableRequest)
      case openInCollections(RepeatableRequest, space: UUID)
      case newCollectionFromSelection([RepeatableRequest])
    }
  }

  @Dependency(\.appShell) var appShell
  @Dependency(\.continuousClock) var clock
  @Dependency(\.proxyControl) var proxyControl
  @Dependency(\.requestSender) var requestSender
  @Dependency(\.uuid) var uuid

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Scope(state: \.queue, action: \.queue) {
      BreakpointQueueFeature()
    }
    repeats
    comparisons
    Reduce { state, action in
      switch action {
      case let .activeSpaceChanged(spaceId):
        state.activeSpaceId = spaceId
        state.hiddenSelection = nil
        return .none

      case .binding, .delegate:
        return .none

      case let .curlPasted(curl):
        guard state.access != .unavailable else { return .none }
        return .send(.delegate(.curlPasted(curl)))

      case let .editAndRepeatButtonTapped(request):
        return .send(.delegate(.editAndRepeat(request)))

      case .hiddenRepeatTimerFired, .repeatButtonTapped, .repeatErrorDismissed, .repeatFinished, .repeatHidden,
           .repeatListed, .severalRowsSelected, .showRepeatTapped:
        return .none

      case .compareButtonTapped, .comparisonTimerFired, .dockDraggedBack, .pairSelected:
        return .none

      case let .recordButtonTapped(isRecording):
        return .run { [appShell] _ in
          if isRecording {
            await appShell.stopRecording()
          } else {
            await appShell.beginRecording()
          }
        }

      case .saveCaptureButtonTapped:
        return .run { [appShell] _ in await appShell.saveCapture() }

      case let .saveRequestButtonTapped(request):
        return .send(.delegate(.saveRequest(request)))

      case let .newCollectionFromSelectionTapped(requests):
        guard !requests.isEmpty else { return .none }
        return .send(.delegate(.newCollectionFromSelection(requests)))

      case let .sortChosen(column, ascending):
        state.sortColumn = column
        state.sortAscending = ascending
        return .none

      case .uninspectedConnectionsButtonTapped:
        state.$showsUninspectedConnections.withLock { $0.toggle() }
        return .none

      case let .workspaceAccessChanged(access):
        state.access = access
        return .none

      case .clearFiltersButtonTapped:
        clearFilter(&state)
        return .none

      case .detailDismissed:
        state.detailPresentation = .none
        return .none

      case let .dockResized(fraction):
        state.$dockHeightFraction.withLock { $0 = fraction }
        return .none

      case .openKeyPressed:
        guard state.selectedTransactionId != nil else { return .none }
        state.detailPresentation = state.isDockOpen ? .none : .dock
        return .none

      case let .pendingSelectionResolved(isListed):
        guard let id = state.pendingSelection else { return .none }
        let clearsFilter = state.clearsFilterForPendingSelection
        state.clearsFilterForPendingSelection = false
        if !isListed, clearsFilter, clearFilter(&state) {
          return .none
        }
        state.pendingSelection = nil
        guard isListed else { return .none }
        return select(id, &state)

      case .queue:
        return .none

      case let .listChanged(selected, hidden):
        if state.hiddenSelection != nil, selected.isOpen, !state.isDockOpen {
          state.landings += 1
        }
        return take(selected, hiding: hidden, &state)

      case let .pageShown(selected, hidden):
        state.landings += 1
        return take(selected, hiding: hidden, &state)

      case let .selectionChanged(id):
        return select(id, &state)

      case let .selectedWithoutOpening(id):
        state.selectedTransactionId = id
        return .none

      case let .placeRestored(filter):
        state.filter = filter
        state.restoredFilter = filter
        state.pendingSelection = nil
        return .none

      case let .showRequested(id):
        state.pendingSelection = id
        return .none

      case let .showFirstCallTapped(id):
        state.filter.setShowsOnlyDuplicates(false)
        state.pendingSelection = id
        return .none
      }
    }
  }

  @discardableResult
  private func clearFilter(_ state: inout State) -> Bool {
    let cleared = TrafficFilter(searchTarget: state.filter.searchTarget)
    guard state.filter != cleared else { return false }
    state.filter = cleared
    return true
  }

  func select(_ id: UUID?, _ state: inout State) -> Effect<Action> {
    state.selectedTransactionId = id
    state.detailPresentation = id == nil ? .none : .dock
    state.hiddenSelection = nil
    return leavePair(&state)
  }

  private func take(
    _ selected: TrafficSelection,
    hiding hidden: TrafficSelection?,
    _ state: inout State,
  ) -> Effect<Action> {
    if state.selectedTransactionId != selected.row || state.comparison != selected.comparison {
      state.awaitedRepeat?.takesSelection = false
    }
    state.selectedTransactionId = selected.row
    state.detailPresentation = selected.isOpen ? .dock : .none
    state.hiddenSelection = hidden
    return takePair(of: selected, &state)
  }
}
