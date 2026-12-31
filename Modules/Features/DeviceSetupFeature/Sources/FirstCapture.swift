import ComposableArchitecture
import Foundation
import LensFoundation
import SetupClient

@Reducer
public struct FirstCapture {
  @ObservableState
  public struct State: Equatable {
    public var readiness: SetupReadiness
    public var context: FirstCaptureVerification.Context?
    public var verification: FirstCaptureVerification = .init()
    public var isRecovering = false
    public var recoveryError: String?

    public init(readiness: SetupReadiness) {
      self.readiness = readiness
    }

    public var display: Display {
      guard let context else { return .preparing }
      switch verification.state {
      case let .running(run) where run.context == context:
        return .running(run)
      case let .succeeded(success) where success.context == context:
        return .succeeded
      case let .failed(run, failure) where run.context == context,
           let .timedOut(run, failure) where run.context == context:
        return .failed(run, failure)
      default:
        return .preparing
      }
    }

    public var isSucceeded: Bool {
      readiness.isReady && display == .succeeded
    }

    public var opensPageOnDevice: Bool {
      switch readiness.target {
      case .mac, .iOSSimulator: false
      case .iOSPhysicalDevice, .androidEmulator, .androidPhysicalDevice: true
      }
    }

    public func recoveryAction(for failure: FirstCaptureVerification.Failure) -> SetupReadiness.RecoveryAction? {
      guard failure == .certificateUntrusted else { return failure.recoveryAction }
      return switch readiness.target {
      case .mac: .installCertificate
      case .iOSSimulator: .installSimulatorCertificate
      case .iOSPhysicalDevice, .androidEmulator, .androidPhysicalDevice: nil
      }
    }
  }

  public enum Display: Equatable {
    case preparing
    case running(FirstCaptureVerification.Run)
    case succeeded
    case failed(FirstCaptureVerification.Run, FirstCaptureVerification.Failure)
  }

  public enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case contextPrepared(FirstCaptureVerification.Context?)
    case readinessChanged(SetupReadiness)
    case recoveryButtonTapped(FirstCaptureVerification.Failure)
    case recoveryFinished(error: String?)
    case task
    case verificationChanged(FirstCaptureVerification)
  }

  @Dependency(\.setup) var setup

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding:
        return .none

      case let .contextPrepared(context):
        state.context = context
        return .none

      case let .readinessChanged(readiness):
        guard readiness != state.readiness else { return .none }
        state.readiness = readiness
        return prepare(readiness)

      case let .recoveryButtonTapped(failure):
        state.isRecovering = true
        let action = state.recoveryAction(for: failure)
        let readiness = state.readiness
        return .run { [setup] send in
          var error: String?
          if let action {
            error = await setup.recover(action)
          }
          await setup.refreshReadiness()
          await setup.retryFirstCapture(readiness)
          await send(.recoveryFinished(error: error))
        }

      case let .recoveryFinished(error):
        state.isRecovering = false
        state.recoveryError = error
        return .none

      case .task:
        return .merge(
          prepare(state.readiness),
          .run { [setup] send in
            for await verification in await setup.firstCaptureVerifications() {
              await send(.verificationChanged(verification))
            }
          },
        )

      case let .verificationChanged(verification):
        state.verification = verification
        return .none
      }
    }
  }

  private func prepare(_ readiness: SetupReadiness) -> Effect<Action> {
    .run { [setup] send in
      await send(.contextPrepared(setup.prepareFirstCapture(readiness)))
    }
  }
}
