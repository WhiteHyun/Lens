import ComposableArchitecture
import Foundation
import ProxyApplyFeature
import ProxyConfigClient
import ProxyEngine
import SetupClient

@Reducer
public struct CaptureSettingsFeature {
  @ObservableState
  public struct State: Equatable {
    public var allowedDeviceCount = 0
    public var configuration: ProxyConfiguration = .init()
    public var portText = ""
    public var usedPort: Int?
    public var listeningPort: Int?
    public var maxBodySizeText = ""
    public var hostInput = ""
    public var hostInputProblem: HostInputProblem?
    public var showsAdvanced = false
    public var helper: HelperState = .init()
    public var routesMacTraffic = false
    public var routingError: String?
    public var apply = ProxyApply.State()
    public var helperError: String?

    public init() {
    }

    public var isPortValid: Bool {
      usedPort == nil || CaptureSettingsFeature.port(portText) != nil
    }

    public func portNote(isProxyRunning: Bool) -> PortNote {
      guard isPortValid else { return .invalid }
      if isProxyRunning, let listeningPort, listeningPort != configuration.port {
        return .stillListens(on: listeningPort, saved: configuration.port)
      }
      return .applies
    }
  }

  public enum PortNote: Equatable {
    case applies
    case invalid
    case stillListens(on: Int, saved: Int)
  }

  public enum HostInputProblem: Equatable {
    case alreadyInspected
    case notHosts([String])
  }

  public enum Action: BindableAction, Equatable {
    case advancedRevealed
    case allowedDeviceCountChanged(Int)
    case apply(ProxyApply.Action)
    case binding(BindingAction<State>)
    case configurationLoaded(ProxyConfiguration)
    case endpointChanged(ProxyEndpoint)
    case forgetDevicesButtonTapped
    case helperErrorDismissed
    case helperFinished(error: String?)
    case helperStateChanged(HelperState)
    case hostInputSubmitted
    case inspectedHostsChanged([String])
    case installHelperButtonTapped
    case refreshHelperButtonTapped
    case removeHostButtonTapped(String)
    case routeChanged(SystemProxyRoute)
    case routesMacTrafficToggled(Bool)
    case routingErrorDismissed
    case routingFinished(error: String?)
    case task
    case uninstallHelperButtonTapped
  }

  @Dependency(\.proxyConfig) var proxyConfig
  @Dependency(\.setup) var setup

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
      .onChange(of: \.portText) { _, text in
        Reduce { state, _ in
          guard let port = Self.port(text) ?? state.usedPort, port != state.configuration.port else { return .none }
          state.configuration.port = port
          return save { $0.port = port }
        }
      }
      .onChange(of: \.maxBodySizeText) { _, text in
        Reduce { state, _ in
          guard let size = Int(text), size > 0 else { return .none }
          state.configuration.maxBodyCaptureSize = size
          return save { $0.maxBodyCaptureSize = size }
        }
      }
      .onChange(of: \.hostInput) { _, _ in
        Reduce { state, _ in
          state.hostInputProblem = nil
          return .none
        }
      }
      .onChange(of: \.configuration.bindAddress) { _, bindAddress in
        Reduce { _, _ in save { $0.bindAddress = bindAddress } }
      }
    Scope(state: \.apply, action: \.apply) {
      ProxyApply()
    }
    Reduce { state, action in
      switch action {
      case .advancedRevealed:
        state.showsAdvanced = true
        return .none

      case let .allowedDeviceCountChanged(count):
        state.allowedDeviceCount = count
        return .none

      case .apply(.finished(error: nil)):
        state.usedPort = state.configuration.port
        return .none

      case .apply:
        return .none

      case .binding:
        return .none

      case let .configurationLoaded(configuration):
        state.configuration = configuration
        state.portText = "\(configuration.port)"
        state.usedPort = configuration.port
        state.maxBodySizeText = "\(configuration.maxBodyCaptureSize)"
        return .none

      case let .endpointChanged(endpoint):
        state.listeningPort = endpoint.port
        return .none

      case .forgetDevicesButtonTapped:
        return .run { [proxyConfig] _ in await proxyConfig.forgetDevices() }

      case .helperErrorDismissed:
        state.helperError = nil
        return .none

      case let .helperFinished(error):
        state.helperError = error
        return .none

      case let .helperStateChanged(helper):
        state.helper = helper
        return .none

      case .hostInputSubmitted:
        state.hostInputProblem = nil
        let pieces = state.hostInput.split { $0.isWhitespace || $0 == "," || $0 == ";" }.map(String.init)
        guard !pieces.isEmpty else { return .none }
        var entries = [String]()
        var refused = [String]()
        var seen = Set<String>()
        for piece in pieces {
          if let host = InspectedHosts.normalized(piece), InspectedHosts.isHostPattern(host) {
            entries.append(host)
          } else if seen.insert(piece).inserted {
            refused.append(piece)
          }
        }
        guard refused.isEmpty else {
          state.hostInputProblem = .notHosts(refused)
          return .none
        }
        let added = state.configuration.inspect(entries)
        guard !added.isEmpty else {
          state.hostInputProblem = .alreadyInspected
          return .none
        }
        state.hostInput = ""
        return save { [added] configuration in configuration.inspect(added) }

      case let .inspectedHostsChanged(hosts):
        state.configuration.inspectedHosts = hosts
        if state.hostInputProblem == .alreadyInspected {
          state.hostInputProblem = nil
        }
        return .none

      case .installHelperButtonTapped:
        return .run { [setup] send in
          if let error = await setup.installHelper() {
            await send(.helperFinished(error: error))
          }
        }

      case .refreshHelperButtonTapped:
        return .run { [setup] _ in await setup.refreshHelper() }

      case let .removeHostButtonTapped(host):
        if state.hostInputProblem == .alreadyInspected {
          state.hostInputProblem = nil
        }
        state.configuration.inspectedHosts.removeAll { InspectedHosts.normalized($0) == host }
        return save { $0.inspectedHosts.removeAll { InspectedHosts.normalized($0) == host } }

      case let .routeChanged(route):
        state.routesMacTraffic = route.routesMacTraffic
        return .none

      case let .routesMacTrafficToggled(routes):
        state.routesMacTraffic = routes
        return .run { [setup] send in
          if let error = await setup.setRoutesMacTraffic(routes) {
            await send(.routingFinished(error: error))
          }
        }

      case .routingErrorDismissed:
        state.routingError = nil
        return .none

      case let .routingFinished(error):
        state.routingError = error
        return .none

      case .task:
        return .merge(
          .run { [proxyConfig] send in
            await send(.configurationLoaded(proxyConfig.load()))
          },
          .run { [proxyConfig] send in
            for await hosts in await proxyConfig.inspectedHosts() {
              await send(.inspectedHostsChanged(hosts))
            }
          },
          .run { [proxyConfig] send in
            for await endpoint in await proxyConfig.advertisedEndpoints() {
              await send(.endpointChanged(endpoint))
            }
          },
          .run { [proxyConfig] send in
            for await count in await proxyConfig.allowedDeviceCounts() {
              await send(.allowedDeviceCountChanged(count))
            }
          },
          .run { [setup] send in
            for await helper in await setup.helperStates() {
              await send(.helperStateChanged(helper))
            }
          },
          .run { [setup] send in
            for await route in await setup.systemProxyRoutes() {
              await send(.routeChanged(route))
            }
          },
        )

      case .uninstallHelperButtonTapped:
        return .run { [setup] send in
          if let error = await setup.uninstallHelper() {
            await send(.helperFinished(error: error))
          }
        }
      }
    }
  }

  private static func port(_ text: String) -> Int? {
    Int(text).flatMap { (1 ... 65535).contains($0) ? $0 : nil }
  }

  private func save(_ edit: @escaping @Sendable (inout ProxyConfiguration) -> Void) -> Effect<Action> {
    .run { [proxyConfig] _ in
      await MainActor.run {
        var configuration = proxyConfig.load()
        edit(&configuration)
        proxyConfig.save(configuration)
      }
    }
  }
}
