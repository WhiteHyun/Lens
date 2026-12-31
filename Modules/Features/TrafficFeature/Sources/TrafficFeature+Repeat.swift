import AppShellClient
import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyControlClient
import ProxyEngine
import RequestSenderClient

extension HttpTransaction {
  public var canBeRepeated: Bool {
    !isWebSocket && !isUninspectedTunnel
  }
}

public struct RepeatItem: Equatable, Sendable {
  let isRepeating: Bool
  let proxyStatus: ProxyStatus

  public var title: LocalizedStringResource {
    proxyStatus == .running ? "Repeat Request" : "Start Proxy and Repeat"
  }

  public var isReady: Bool {
    !isRepeating && proxyStatus != .starting
  }
}

extension TrafficFeature.State {
  public var repeatItem: RepeatItem {
    RepeatItem(isRepeating: isRepeating, proxyStatus: proxyStatus)
  }
}

public enum RepeatOrigin: Equatable, Sendable {
  case command(openedRow: UUID?)
  case menu(openedRow: UUID?)
  case session
}

public struct AwaitedRepeat: Equatable, Sendable {
  public enum Stage: Equatable, Sendable {
    case sent
    case hidden
    case announced
  }

  public let id: UUID
  public var takesSelection: Bool
  public var stage: Stage = .sent

  public init(id: UUID, takesSelection: Bool, stage: Stage = .sent) {
    self.id = id
    self.takesSelection = takesSelection
    self.stage = stage
  }
}

extension TrafficFeature {
  private enum CancelID {
    case hiddenRepeat
  }

  static let hiddenRepeatDelay: Duration = .milliseconds(500)

  var repeats: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case let .repeatButtonTapped(request, origin):
        guard state.proxyStatus == .running || state.repeatItem.isReady else { return .none }
        let startsProxy = state.proxyStatus == .stopped
        let transactionID = uuid()
        state.isRepeating = true
        state.awaitedRepeat = awaited(transactionID, from: origin, in: state)
        return .merge(
          .cancel(id: CancelID.hiddenRepeat),
          .run { [proxyControl, requestSender] send in
            if startsProxy, let failure = await proxyControl.start() {
              await send(.repeatFinished(error: failure, from: origin))
              return
            }
            let error = await requestSender.send(request, true, transactionID)
            await send(.repeatFinished(error: error, from: origin))
          },
        )

      case let .repeatFinished(error, origin):
        state.isRepeating = false
        if case .menu = origin {
          state.repeatError = error
          return .none
        }
        return .run { [appShell] _ in
          if let error {
            await appShell.repeatFailed(error)
          }
        }

      case .repeatErrorDismissed:
        state.repeatError = nil
        return .none

      case let .repeatListed(id):
        guard let awaited = state.awaitedRepeat, awaited.id == id else { return .none }
        state.awaitedRepeat = nil
        state.isRepeating = false
        return .merge(
          .cancel(id: CancelID.hiddenRepeat),
          awaited.takesSelection ? select(id, &state) : .none,
        )

      case let .repeatHidden(id, isFinal: false):
        guard let awaited = state.awaitedRepeat, awaited.id == id, awaited.stage == .sent else { return .none }
        state.awaitedRepeat?.stage = .hidden
        state.isRepeating = false
        return .run { [clock] send in
          try await clock.sleep(for: Self.hiddenRepeatDelay)
          await send(.hiddenRepeatTimerFired(id))
        }
        .cancellable(id: CancelID.hiddenRepeat, cancelInFlight: true)

      case let .repeatHidden(id, isFinal: true):
        guard let awaited = state.awaitedRepeat, awaited.id == id else { return .none }
        state.awaitedRepeat = nil
        state.isRepeating = false
        return .merge(
          .cancel(id: CancelID.hiddenRepeat),
          awaited.stage == .announced ? .none : announce(id),
        )

      case let .hiddenRepeatTimerFired(id):
        guard state.awaitedRepeat?.id == id else { return .none }
        state.awaitedRepeat?.stage = .announced
        return announce(id)

      case let .showRepeatTapped(id):
        state.awaitedRepeat = nil
        state.hiddenSelection = nil
        state.pendingSelection = id
        state.clearsFilterForPendingSelection = true
        return .none

      case .compareButtonTapped, .detailDismissed, .openKeyPressed, .selectedWithoutOpening, .selectionChanged,
           .severalRowsSelected:
        state.awaitedRepeat?.takesSelection = false
        state.hiddenSelection = nil
        return .none

      case .placeRestored, .showFirstCallTapped, .showRequested:
        state.awaitedRepeat?.takesSelection = false
        state.clearsFilterForPendingSelection = !action.is(\.placeRestored)
        state.hiddenSelection = nil
        return .none

      default:
        return .none
      }
    }
  }

  private func awaited(_ id: UUID, from origin: RepeatOrigin, in state: State) -> AwaitedRepeat {
    switch origin {
    case let .command(openedRow), let .menu(openedRow):
      AwaitedRepeat(id: id, takesSelection: state.selectedTransactionId == openedRow)
    case .session:
      AwaitedRepeat(id: id, takesSelection: false)
    }
  }

  private func announce(_ id: UUID) -> Effect<Action> {
    .run { [appShell] _ in await appShell.repeatIsHidden(id) }
  }
}
