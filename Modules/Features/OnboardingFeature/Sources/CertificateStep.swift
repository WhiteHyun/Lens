import ComposableArchitecture
import SetupClient

@Reducer
public struct CertificateStep {
  @ObservableState
  public struct State: Equatable {
    public var fingerprint: String?
    public var trust: CertificateTrust = .init()
    public var isInstalling = false
    public var loadError: String?
    public var installError: String?
    public var showsProblem = false

    public init() {
    }

    public var isTrusted: Bool {
      trust.status == .installed
    }
  }

  public enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case installButtonTapped
    case installFinished(error: String?)
    case prepared(CertificatePreparation)
    case task
    case trustChanged(CertificateTrust)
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

      case .installButtonTapped:
        guard state.fingerprint != nil, !state.isInstalling else { return .none }
        state.isInstalling = true
        state.installError = nil
        return .run { [setup] send in
          await send(.installFinished(error: setup.trustCertificate()))
        }

      case let .installFinished(error):
        state.isInstalling = false
        guard let error else { return .none }
        state.installError = error
        state.showsProblem = true
        return .none

      case let .prepared(.failed(message)):
        state.loadError = message
        state.showsProblem = true
        return .none

      case let .prepared(.ready(fingerprint)):
        state.fingerprint = fingerprint
        return .none

      case .task:
        return .merge(
          .run { [setup] send in
            for await trust in await setup.certificateTrusts() {
              await send(.trustChanged(trust))
            }
          },
          .run { [setup] send in
            await send(.prepared(setup.prepareCertificate()))
          },
        )

      case let .trustChanged(trust):
        state.trust = trust
        return .none
      }
    }
  }
}
