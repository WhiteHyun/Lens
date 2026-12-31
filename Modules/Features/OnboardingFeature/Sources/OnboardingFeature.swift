import ComposableArchitecture
import DeviceSetupFeature
import Foundation
import LensFoundation
import OnboardingIntroUI
import ProxyConfigClient
import ProxyEngine
import SetupClient

@Reducer
public struct OnboardingFeature {
  @ObservableState
  public struct State: Equatable {
    public var step: OnboardingStep
    public var direction: SetupMotion.Direction = .forward
    public var selectedDevice: OnboardingDeviceKind = .iosPhysical
    public var certificate = CertificateStep.State()
    public var systemProxy = SystemProxyStep.State()
    public var guidePhase = 0
    public var deviceConfirmation = SetupReadiness.DeviceConfirmation()
    public var readinessInputs = SetupReadiness.Inputs()
    public var endpoint: ProxyEndpoint = .init(host: "127.0.0.1", port: 9090)
    public var isRecovering = false
    public var readinessError: String?
    public var firstCapture: FirstCapture.State?

    public init(step: OnboardingStep) {
      self.step = step
    }
  }

  public enum Action: BindableAction, Equatable {
    case backButtonTapped
    case binding(BindingAction<State>)
    case certificate(CertificateStep.Action)
    case deviceChosen(OnboardingDeviceKind)
    case endpointChanged(ProxyEndpoint)
    case firstCapture(FirstCapture.Action)
    case nextButtonTapped
    case readinessInputsChanged(SetupReadiness.Inputs)
    case recoveryButtonTapped
    case recoveryFinished(error: String?)
    case requiredStepChanged(OnboardingStep)
    case sceneBecameActive
    case skipButtonTapped
    case systemProxy(SystemProxyStep.Action)
    case ticketStepsTask
  }

  @Dependency(\.proxyConfig) var proxyConfig
  @Dependency(\.setup) var setup

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Scope(state: \.certificate, action: \.certificate) {
      CertificateStep()
    }
    Scope(state: \.systemProxy, action: \.systemProxy) {
      SystemProxyStep()
    }
    Reduce { state, action in
      switch action {
      case .binding, .certificate, .firstCapture, .systemProxy:
        return .none

      case .backButtonTapped:
        if state.guidePhase > 0 {
          state.guidePhase -= 1
          return syncFirstCapture(&state)
        }
        guard state.step > .certificate else { return .none }
        state.direction = .back
        return move(&state, to: state.step.previous)

      case let .deviceChosen(device):
        guard device != state.selectedDevice else { return .none }
        state.selectedDevice = device
        state.deviceConfirmation = .init()
        return .merge(syncFirstCapture(&state), refreshReadiness(state))

      case let .endpointChanged(endpoint):
        state.endpoint = endpoint
        return .none

      case .nextButtonTapped:
        if state.guidePhase < state.guidePhaseCount - 1 {
          guard state.isPrimaryEnabled else { return .none }
          confirmScene(&state)
          state.guidePhase += 1
          return syncFirstCapture(&state)
        }
        guard !state.step.isLast else { return .none }
        state.direction = .forward
        return move(&state, to: state.step.next)

      case let .readinessInputsChanged(inputs):
        state.readinessInputs = inputs
        return syncFirstCapture(&state)

      case .recoveryButtonTapped:
        guard let action = state.blockingRequirement?.recoveryAction else { return .none }
        state.isRecovering = true
        let refresh = refreshReadiness(state)
        return .concatenate(
          .run { [setup] send in
            await send(.recoveryFinished(error: setup.recover(action)))
          },
          refresh,
        )

      case let .recoveryFinished(error):
        state.isRecovering = false
        state.readinessError = error
        return .none

      case let .requiredStepChanged(step):
        return move(&state, to: step)

      case .sceneBecameActive:
        return refreshReadiness(state)

      case .skipButtonTapped:
        state.direction = .forward
        let keepsMacOut: Effect<Action> =
          state.step == .systemProxy
            ? .run { [setup] _ in _ = await setup.setRoutesMacTraffic(false) }
            : .none
        return .merge(keepsMacOut, move(&state, to: state.step == .devicesSelect ? .theme : state.step.next))

      case .ticketStepsTask:
        return .merge(
          refreshReadiness(state),
          .run { [setup] send in
            for await inputs in await setup.readinessInputs() {
              await send(.readinessInputsChanged(inputs))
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

  private func move(_ state: inout State, to step: OnboardingStep) -> Effect<Action> {
    guard step != state.step else { return .none }
    state.step = step
    state.guidePhase = 0
    return .merge(syncFirstCapture(&state), refreshReadiness(state))
  }

  private func confirmScene(_ state: inout State) {
    guard let readiness = state.readiness else { return }
    for kind in state.guideScenes[state.guidePhase] {
      state.deviceConfirmation.confirm(
        kind,
        endpoint: readiness.endpoint,
        certificateIdentity: readiness.certificateIdentity,
      )
    }
  }

  private func refreshReadiness(_ state: State) -> Effect<Action> {
    switch state.step {
    case .certificate, .systemProxy, .devicesGuide:
      .run { [setup] _ in await setup.refreshReadiness() }
    default:
      .none
    }
  }

  private func syncFirstCapture(_ state: inout State) -> Effect<Action> {
    guard state.isVerificationPhase, let readiness = state.readiness else {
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

extension OnboardingFeature.State {
  var guideScenes: [[SetupReadiness.Requirement.Kind]] {
    switch selectedDevice {
    case .iosPhysical:
      [[.deviceProxy], [.deviceCertificateDownload, .deviceProfile], [.deviceCertificateTrust]]
    case .androidEmulator, .androidPhysical:
      [[.deviceProxy], [.deviceCertificateDownload], [.deviceProfile], [.deviceCertificateTrust]]
    case .iosSimulator:
      [[]]
    }
  }

  public var guidePhaseCount: Int {
    step == .devicesGuide ? guideScenes.count + 1 : 1
  }

  public var isVerificationPhase: Bool {
    step == .devicesGuide && guidePhase == guidePhaseCount - 1
  }

  public var readiness: SetupReadiness? {
    switch step {
    case .certificate, .systemProxy:
      SetupReadiness.evaluate(target: .mac, inputs: readinessInputs, confirmation: .init())

    case .devicesGuide:
      SetupReadiness.evaluate(
        target: selectedDevice.setupReadinessTarget,
        inputs: readinessInputs,
        confirmation: deviceConfirmation,
      )

    default:
      nil
    }
  }

  public var blockingRequirement: SetupReadiness.Requirement? {
    guard let readiness else { return nil }
    switch step {
    case .certificate:
      return readiness.requirement(.certificate).flatMap { $0.isSatisfied ? nil : $0 }
    case .devicesGuide where selectedDevice != .iosSimulator && !isVerificationPhase:
      return readiness.blockingHostRequirement
    default:
      return readiness.blockingRequirement
    }
  }

  public var isPrimaryEnabled: Bool {
    guard let readiness else { return true }
    switch step {
    case .certificate:
      return readiness.isSatisfied(.certificate)

    case .devicesGuide:
      if isVerificationPhase {
        return firstCapture?.isSucceeded == true
      }
      return blockingRequirement == nil

    default:
      return readiness.isReady
    }
  }

  public var recoveryTitle: String? {
    guard step != .certificate else { return nil }
    return blockingRequirement?.recoveryAction?.title
  }
}
