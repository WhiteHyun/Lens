import ComposableArchitecture
import ProxyConfigClient
import ProxyEngine
import SetupClient

@Reducer
public struct SystemProxyStep {
  @ObservableState
  public struct State: Equatable {
    public var route: SystemProxyRoute = .init()
    public var isCertificateTrusted = false
    public var endpoint: ProxyEndpoint?
    public var isBusy = false
    public var startError: String?

    public init() {
    }
  }

  public enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case certificateTrustChanged(CertificateTrust)
    case endpointChanged(ProxyEndpoint)
    case listenerStarted(error: String?)
    case routeChanged(SystemProxyRoute)
    case systemProxyFinished(error: String?)
    case task
    case toggleTapped
  }

  @Dependency(\.proxyConfig) var proxyConfig
  @Dependency(\.setup) var setup

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding:
        return .none

      case let .certificateTrustChanged(trust):
        state.isCertificateTrusted = trust.status == .installed
        return .none

      case let .endpointChanged(endpoint):
        state.endpoint = endpoint
        return .none

      case let .listenerStarted(error):
        state.isBusy = false
        if let error {
          state.startError = error
        }
        return .run { [setup] _ in await setup.refreshCertificateTrust() }

      case let .routeChanged(route):
        state.route = route
        return .none

      case let .systemProxyFinished(error):
        state.isBusy = false
        if let error {
          state.startError = error
        }
        return .none

      case .task:
        state.isBusy = true
        return .merge(
          .run { [setup] send in
            await send(.listenerStarted(error: setup.startListener()))
          },
          .run { [setup] send in
            for await route in await setup.systemProxyRoutes() {
              await send(.routeChanged(route))
            }
          },
          .run { [setup] send in
            for await trust in await setup.certificateTrusts() {
              await send(.certificateTrustChanged(trust))
            }
          },
          .run { [proxyConfig] send in
            for await endpoint in await proxyConfig.advertisedEndpoints() {
              await send(.endpointChanged(endpoint))
            }
          },
        )

      case .toggleTapped:
        guard !state.isBusy else { return .none }
        state.isBusy = true
        let enabled = !state.route.isSystemProxyEnabled
        return .run { [setup] send in
          await send(.systemProxyFinished(error: setup.setSystemProxy(enabled)))
        }
      }
    }
  }
}
