import ComposableArchitecture
import DeviceSetupFeature
import Foundation
import ProxyApplyFeature
import ProxyConfigClient
import ProxyEngine
import SettingsUI
import SetupClient

@Reducer
public struct HTTPSSettingsFeature {
  public struct Failure: Equatable, Sendable {
    public var setting: SettingsDestination
    public var message: String

    public init(_ message: String, in setting: SettingsDestination) {
      self.setting = setting
      self.message = message
    }
  }

  @ObservableState
  public struct State: Equatable {
    public var mitmEnabled = true
    public var apply = ProxyApply.State()
    public var certificate: CertificateTrust = .init()
    public var simulator: SimulatorTrust = .init()
    public var endpoint: ProxyEndpoint?
    public var showsGuides = false
    public var showsIOSGuide = false
    public var showsAndroidGuide = false
    public var showsAdvanced = false
    @Presents public var deviceSetup: DeviceSetup.State?
    public var exportedPEM: String?
    public var showsExportSuccess = false
    public var confirmsRotation = false
    public var isRotating = false
    public var rotationError: String?
    public var failure: Failure?

    public init() {
    }
  }

  public enum Action: BindableAction, Equatable {
    case advancedRevealed
    case apply(ProxyApply.Action)
    case binding(BindingAction<State>)
    case certificateTrustChanged(CertificateTrust)
    case checkStatusButtonTapped
    case deviceSetup(PresentationAction<DeviceSetup.Action>)
    case endpointChanged(ProxyEndpoint)
    case exportButtonTapped
    case exportFinished(error: String?)
    case exportReady(String)
    case exportSuccessExpired
    case guidesRevealed
    case installSimulatorCertificateButtonTapped
    case mitmEnabledLoaded(Bool)
    case operationFailed(Failure)
    case proxyStatusChanged
    case refreshSimulatorsButtonTapped
    case removeTrustButtonTapped
    case rotateButtonTapped
    case rotationConfirmed
    case rotationErrorDismissed
    case rotationFinished(error: String?)
    case setUpDeviceButtonTapped(DeviceSetup.Device)
    case devicesTask
    case simulatorTrustChanged(SimulatorTrust)
    case task
    case trustCertificateButtonTapped
  }

  private enum CancelID {
    case exportSuccess
  }

  @Dependency(\.continuousClock) var clock
  @Dependency(\.proxyConfig) var proxyConfig
  @Dependency(\.setup) var setup

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
      .onChange(of: \.mitmEnabled) { _, mitmEnabled in
        Reduce { state, _ in
          state.failure = nil
          return .run { [proxyConfig, setup] _ in
            var configuration = await proxyConfig.load()
            configuration.mitmEnabled = mitmEnabled
            await proxyConfig.save(configuration)
            await setup.refreshCertificateTrust()
          }
        }
      }
    Scope(state: \.apply, action: \.apply) {
      ProxyApply()
    }
    Reduce { state, action in
      switch action {
      case .advancedRevealed:
        state.showsAdvanced = true
        return .none

      case .apply, .binding, .deviceSetup:
        return .none

      case let .certificateTrustChanged(certificate):
        state.certificate = certificate
        return .none

      case .checkStatusButtonTapped:
        state.failure = nil
        return .run { [setup] _ in await setup.refreshCertificateTrust() }

      case let .endpointChanged(endpoint):
        state.endpoint = endpoint
        return .none

      case .exportButtonTapped:
        state.showsExportSuccess = false
        state.failure = nil
        return .run { [setup] send in
          do {
            try await send(.exportReady(setup.certificatePEM()))
          } catch {
            let reason = String(localized: "Failed to export certificate: \(error.localizedDescription)")
            await send(.operationFailed(Failure(reason, in: .exportCertificate)))
          }
        }

      case let .exportFinished(error):
        state.exportedPEM = nil
        state.failure = error.map { Failure($0, in: .exportCertificate) }
        guard error == nil else { return .none }
        state.showsExportSuccess = true
        return .run { [clock] send in
          try await clock.sleep(for: .seconds(3))
          await send(.exportSuccessExpired)
        }
        .cancellable(id: CancelID.exportSuccess, cancelInFlight: true)

      case let .exportReady(pem):
        state.exportedPEM = pem
        return .none

      case .exportSuccessExpired:
        state.showsExportSuccess = false
        return .none

      case .guidesRevealed:
        state.showsGuides = true
        return .none

      case .installSimulatorCertificateButtonTapped:
        return operation(in: .simulatorCertificate, &state) { await $0.installSimulatorCertificate() }

      case let .mitmEnabledLoaded(mitmEnabled):
        state.mitmEnabled = mitmEnabled
        return .none

      case let .operationFailed(failure):
        state.failure = failure
        return .none

      case .proxyStatusChanged:
        return refresh(&state)

      case .refreshSimulatorsButtonTapped:
        state.failure = nil
        return .run { [setup] send in
          await setup.refreshSimulators()
          for await simulator in await setup.simulatorTrusts() {
            return await send(.simulatorTrustChanged(simulator))
          }
        }

      case .removeTrustButtonTapped:
        return operation(in: .macCertificate, &state) { await $0.removeCertificateTrust() }

      case .rotateButtonTapped:
        guard !state.isRotating else { return .none }
        state.confirmsRotation = true
        return .none

      case .rotationConfirmed:
        state.confirmsRotation = false
        state.isRotating = true
        return .run { [setup] send in
          await send(.rotationFinished(error: setup.rotateCertificateAuthority()))
        }

      case .rotationErrorDismissed:
        state.rotationError = nil
        return .none

      case let .rotationFinished(error):
        state.isRotating = false
        state.rotationError = error
        return .none

      case let .setUpDeviceButtonTapped(device):
        var setup = DeviceSetup.State()
        setup.device = device
        state.deviceSetup = setup
        return .none

      case let .simulatorTrustChanged(simulator):
        state.simulator = simulator
        return .none

      case .devicesTask:
        return .run { [proxyConfig] send in
          for await endpoint in await proxyConfig.advertisedEndpoints() {
            await send(.endpointChanged(endpoint))
          }
        }

      case .task:
        return .merge(
          .run { [proxyConfig] send in
            await send(.mitmEnabledLoaded(proxyConfig.load().mitmEnabled))
          },
          .run { [setup] send in
            for await certificate in await setup.certificateTrusts() {
              await send(.certificateTrustChanged(certificate))
            }
          },
          .run { [setup] send in
            for await simulator in await setup.simulatorTrusts() {
              await send(.simulatorTrustChanged(simulator))
            }
          },
          refresh(&state),
        )

      case .trustCertificateButtonTapped:
        return operation(in: .macCertificate, &state) { await $0.trustCertificate() }
      }
    }
    .ifLet(\.$deviceSetup, action: \.deviceSetup) {
      DeviceSetup()
    }
  }

  // macOS: a question about trusting the certificate holds up its check until it is answered.
  private func refresh(_ state: inout State) -> Effect<Action> {
    state.failure = nil
    return .merge(
      .run { [setup] _ in await setup.refreshCertificateTrust() },
      .run { [setup] _ in await setup.refreshSimulators() },
    )
  }

  private func operation(
    in setting: SettingsDestination,
    _ state: inout State,
    _ work: @escaping @Sendable (SetupClient) async -> String?,
  ) -> Effect<Action> {
    state.failure = nil
    return .run { [setup] send in
      if let message = await work(setup) {
        await send(.operationFailed(Failure(message, in: setting)))
      }
    }
  }
}
