import ComposableArchitecture
import Foundation
import ProxyEngine

public struct RequestPair: Equatable, Sendable {
  public let older: UUID
  public let newer: UUID

  public var ids: Set<UUID> {
    [older, newer]
  }

  public init(older: UUID, newer: UUID) {
    self.older = older
    self.newer = newer
  }

  @MainActor
  init?(_ one: HttpTransaction, _ other: HttpTransaction) {
    let areFinished = [one, other].allSatisfy {
      !$0.isUninspectedTunnel && ($0.connectionState == .completed || $0.connectionState == .failed)
    }
    guard areFinished else { return nil }
    let isInOrder = (one.startTime, one.sequenceNumber) < (other.startTime, other.sequenceNumber)
    self = isInOrder ? Self(older: one.id, newer: other.id) : Self(older: other.id, newer: one.id)
  }
}

extension TrafficFeature {
  private enum CancelID {
    case comparison
  }

  static let comparisonDelay: Duration = .milliseconds(150)

  var comparisons: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case let .pairSelected(pair):
        guard pair != state.selectedPair else { return .none }
        let left = leavePair(&state)
        guard let pair else { return left }
        state.selectedPair = pair
        return .run { [clock] send in
          try await clock.sleep(for: Self.comparisonDelay)
          await send(.comparisonTimerFired)
        }
        .cancellable(id: CancelID.comparison, cancelInFlight: true)

      case .comparisonTimerFired:
        state.comparison = state.selectedPair
        return .none

      case let .compareButtonTapped(pair, row):
        if !state.isDockOpen {
          state.selectedTransactionId = row
          state.detailPresentation = .dock
        }
        return compare(pair, &state)

      case let .dockDraggedBack(row, pair):
        guard !state.isDockOpen else { return .none }
        state.selectedTransactionId = row
        state.detailPresentation = .dock
        state.selectedPair = pair
        state.comparison = pair
        return .none

      case .detailDismissed, .openKeyPressed, .selectedWithoutOpening:
        return leavePair(&state)

      default:
        return .none
      }
    }
  }

  private func compare(_ pair: RequestPair, _ state: inout State) -> Effect<Action> {
    state.selectedPair = pair
    state.comparison = pair
    return .cancel(id: CancelID.comparison)
  }

  func takePair(of selected: TrafficSelection, _ state: inout State) -> Effect<Action> {
    if let pair = selected.comparison {
      return compare(pair, &state)
    }
    guard selected.isOpen, let rows = selected.rows, rows.ids == state.selectedPair?.ids else {
      return leavePair(&state)
    }
    return .none
  }

  func leavePair(_ state: inout State) -> Effect<Action> {
    guard state.selectedPair != nil else { return .none }
    state.selectedPair = nil
    state.comparison = nil
    return .cancel(id: CancelID.comparison)
  }
}
