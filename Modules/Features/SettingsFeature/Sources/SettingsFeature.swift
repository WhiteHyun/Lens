import ComposableArchitecture
import CoreGraphics
import Foundation
import LensFoundation
import SettingsUI

@Reducer
public struct SettingsFeature {
  @ObservableState
  public struct State: Equatable {
    @Shared(.appStorage("settingsPage")) public var selectedTab: SettingsTab = .general
    public internal(set) var selectedDestination: SettingsDestination?
    public var searchText = ""
    public internal(set) var selectedResult: SettingsDestination?
    var pointer: RestingPointer = .init()
    var arrival: Arrival?
    @ObservationStateIgnored var offsets: [SettingsTab: CGFloat] = [:]
    var listTurn = 0

    public init() {
    }

    public var isSearching: Bool {
      !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var searchResults: [SettingsDestination] {
      SettingsDestination.matching(searchText)
    }

    var markedTab: SettingsTab? {
      isSearching ? nil : selectedTab
    }

    fileprivate mutating func show(_ tab: SettingsTab, destination: SettingsDestination? = nil) {
      if tab != selectedTab {
        $selectedTab.withLock { $0 = tab }
      }
      selectedDestination = destination
      endSearch()
      listTurn += 1
    }

    fileprivate mutating func open(_ tab: SettingsTab, at arrival: Arrival) {
      offsets[tab] = nil
      self.arrival = arrival
      if case let .setting(destination) = arrival {
        show(tab, destination: destination)
      } else {
        show(tab)
      }
    }

    fileprivate mutating func endSearch() {
      searchText = ""
      selectedResult = nil
    }
  }

  enum Arrival: Equatable {
    case top
    case setting(SettingsDestination)

    var setting: SettingsDestination? {
      if case let .setting(destination) = self {
        destination
      } else {
        nil
      }
    }
  }

  public enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case pageChosen(SettingsTab?)
    case pageListMoved(SelectionDirection)
    case pageArrived
    case pageLeft(SettingsTab, offset: CGFloat)
    case select(SettingsTab)
    case reveal(SettingsDestination)
    case selectProxyRecovery(httpsInspectionEnabled: Bool)
    case resultsMoved(SelectionDirection)
    case pointerMoved(CGPoint, over: SettingsDestination?)
    case resultsScrolled
    case resultPressed(SettingsDestination)
    case searchSubmitted
    case searchCancelled
    case windowClosed
  }

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
      .onChange(of: \.searchText) { _, _ in
        Reduce { state, _ in
          state.selectedResult = state.searchResults.first
          state.pointer.rest()
          return .none
        }
      }
    Reduce { state, action in
      switch action {
      case .binding:
        return .none

      case let .pageChosen(tab):
        guard let tab else { return .none }
        state.show(tab)
        return .none

      case let .pageListMoved(direction):
        guard let tab = direction.next(after: state.markedTab, in: SettingsTab.allCases), tab != state.markedTab else {
          return .none
        }
        state.show(tab)
        return .none

      case .pageArrived:
        state.arrival = nil
        return .none

      case let .pageLeft(tab, offset):
        state.offsets[tab] = offset
        return .none

      case let .select(tab):
        state.open(tab, at: .top)
        return .none

      case let .reveal(destination):
        state.open(destination.tab, at: .setting(destination))
        return .none

      case let .selectProxyRecovery(httpsInspectionEnabled):
        return .send(httpsInspectionEnabled ? .select(.capture) : .reveal(.httpsInspection))

      case let .resultsMoved(direction):
        state.pointer.rest()
        guard let next = direction.next(after: state.selectedResult, in: state.searchResults) else { return .none }
        state.selectedResult = next
        return .none

      case let .pointerMoved(location, result):
        guard state.pointer.move(to: location), let result, state.selectedResult != result else { return .none }
        state.selectedResult = result
        return .none

      case .resultsScrolled:
        state.pointer.rest()
        return .none

      case let .resultPressed(result):
        state.selectedResult = result
        return .none

      case .searchSubmitted:
        let results = state.searchResults
        guard let result = results.first(where: { $0 == state.selectedResult }) ?? results.first else { return .none }
        state.open(result.tab, at: .setting(result))
        return .none

      case .searchCancelled:
        if state.searchText.isEmpty {
          state.listTurn += 1
        } else {
          state.endSearch()
        }
        return .none

      case .windowClosed:
        state.endSearch()
        state.listTurn += 1
        return .none
      }
    }
  }
}
