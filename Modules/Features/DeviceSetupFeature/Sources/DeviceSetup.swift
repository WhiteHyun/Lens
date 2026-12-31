import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyConfigClient
import ProxyEngine
import SetupClient

@Reducer
public struct DeviceSetup {
  public enum Device: String, CaseIterable, Equatable, Sendable {
    case iPhone
    case androidPhone
    case androidEmulator

    public var title: String {
      switch self {
      case .iPhone: "iPhone"
      case .androidPhone: String(localized: "Android Phone")
      case .androidEmulator: String(localized: "Android Emulator")
      }
    }

    public var isAndroid: Bool {
      self != .iPhone
    }

    var target: SetupReadiness.Target {
      switch self {
      case .iPhone: .iOSPhysicalDevice
      case .androidPhone: .androidPhysicalDevice
      case .androidEmulator: .androidEmulator
      }
    }
  }

  public enum Step: Int, CaseIterable, Equatable {
    case proxy
    case download
    case install
    case trust
    case verify

    public func title(for device: Device) -> String {
      switch self {
      case .proxy: String(localized: "Proxy")
      case .download: String(localized: "Download")
      case .install: String(localized: "Install")
      case .trust: device.isAndroid ? String(localized: "Your App") : String(localized: "Trust")
      case .verify: String(localized: "Verify")
      }
    }

    var requirement: SetupReadiness.Requirement.Kind? {
      switch self {
      case .proxy: .deviceProxy
      case .download: .deviceCertificateDownload
      case .install: .deviceProfile
      case .trust: .deviceCertificateTrust
      case .verify: nil
      }
    }
  }

  @ObservableState
  public struct State: Equatable {
    public var device: Device = .iPhone
    public var step: Step = .proxy
    public var confirmation = SetupReadiness.DeviceConfirmation()
    public var inputs = SetupReadiness.Inputs()
    public var endpoint: ProxyEndpoint?
    public var isRecovering = false
    public var readinessError: String?
    public var firstCapture: FirstCapture.State?

    public init() {
    }

    public var readiness: SetupReadiness {
      SetupReadiness.evaluate(target: device.target, inputs: inputs, confirmation: confirmation)
    }

    public var deviceEndpoint: ProxyEndpoint? {
      device == .androidEmulator ? readiness.endpoint : endpoint
    }

    public var blockingRequirement: SetupReadiness.Requirement? {
      readiness.blockingHostRequirement
    }

    public var canAdvance: Bool {
      blockingRequirement == nil
    }

    public func isDone(_ step: Step) -> Bool {
      step.requirement.map(readiness.isSatisfied) ?? false
    }

    public var outdatedStep: Step? {
      guard step == .verify, canAdvance else { return nil }
      return Step.allCases.first { $0 != .verify && !isDone($0) }
    }

    public var isVerified: Bool {
      firstCapture?.isSucceeded == true
    }
  }

  public enum Action: BindableAction, Equatable {
    case backButtonTapped
    case binding(BindingAction<State>)
    case deviceSelected(Device)
    case endpointChanged(ProxyEndpoint)
    case firstCapture(FirstCapture.Action)
    case inputsChanged(SetupReadiness.Inputs)
    case nextButtonTapped
    case recoveryButtonTapped(SetupReadiness.RecoveryAction)
    case recoveryFinished(error: String?)
    case sceneBecameActive
    case stepTapped(Step)
    case task
  }

  @Dependency(\.proxyConfig) var proxyConfig
  @Dependency(\.setup) var setup

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .backButtonTapped:
        guard let previous = Step(rawValue: state.step.rawValue - 1) else { return .none }
        return go(to: previous, &state)

      case .binding, .firstCapture:
        return .none

      case let .deviceSelected(device):
        guard device != state.device else { return .none }
        state.device = device
        state.step = .proxy
        state.confirmation = SetupReadiness.DeviceConfirmation()
        return syncFirstCapture(&state)

      case let .endpointChanged(endpoint):
        state.endpoint = endpoint
        return .none

      case let .inputsChanged(inputs):
        state.inputs = inputs
        return syncFirstCapture(&state)

      case .nextButtonTapped:
        guard let next = Step(rawValue: state.step.rawValue + 1) else { return .none }
        return go(to: next, &state)

      case let .recoveryButtonTapped(action):
        state.isRecovering = true
        return .run { [setup] send in
          let error = await setup.recover(action)
          await setup.refreshReadiness()
          await send(.recoveryFinished(error: error))
        }

      case let .recoveryFinished(error):
        state.isRecovering = false
        state.readinessError = error
        return .none

      case .sceneBecameActive:
        return .run { [setup] _ in await setup.refreshReadiness() }

      case let .stepTapped(step):
        return go(to: step, &state)

      case .task:
        return .merge(
          .run { [setup] _ in await setup.refreshReadiness() },
          .run { [setup] send in
            for await inputs in await setup.readinessInputs() {
              await send(.inputsChanged(inputs))
            }
          },
          .run { [proxyConfig] send in
            for await endpoint in await proxyConfig.advertisedEndpoints() {
              await send(.endpointChanged(endpoint))
            }
          },
        )
      }
    }
    .ifLet(\.firstCapture, action: \.firstCapture) {
      FirstCapture()
    }
  }

  private func go(to step: Step, _ state: inout State) -> Effect<Action> {
    if step.rawValue > state.step.rawValue {
      guard state.canAdvance else { return .none }
      let readiness = state.readiness
      for passed in Step.allCases[state.step.rawValue ..< step.rawValue] {
        guard let kind = passed.requirement else { continue }
        state.confirmation.confirm(
          kind,
          endpoint: readiness.endpoint,
          certificateIdentity: readiness.certificateIdentity,
        )
      }
    }
    state.step = step
    return syncFirstCapture(&state)
  }

  private func syncFirstCapture(_ state: inout State) -> Effect<Action> {
    let readiness = state.readiness
    guard state.step == .verify, readiness.isReady else {
      state.firstCapture = nil
      return .none
    }
    guard state.firstCapture != nil else {
      state.firstCapture = FirstCapture.State(readiness: readiness)
      return .none
    }
    return .send(.firstCapture(.readinessChanged(readiness)))
  }
}
