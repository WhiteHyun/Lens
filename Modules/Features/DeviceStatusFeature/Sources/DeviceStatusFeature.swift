import ComposableArchitecture
import DeviceStatusClient
import Foundation
import SetupClient

@Reducer
public struct DeviceStatusFeature {
  @ObservableState
  public struct State: Equatable {
    public var status: DeviceStatus?
    public var actionError: String?
    public var pendingRoute: Bool?
    public var routingError: String?

    public init() {
    }

    public var card: DeviceStatusCardState {
      var shown = status ?? DeviceStatus()
      if pendingRoute == true {
        shown.routesMacTraffic = false
      }
      return DeviceStatusCardState(shown)
    }

    public var routesMacTraffic: Bool {
      pendingRoute ?? status?.routesMacTraffic ?? false
    }
  }

  public enum Action: BindableAction, Equatable {
    case actionFailed(String)
    case appBecameActive
    case binding(BindingAction<State>)
    case pauseCaptureButtonTapped
    case resumeCaptureButtonTapped
    case routesMacTrafficToggled(Bool)
    case routingFinished(requested: Bool, previous: Bool, error: String?)
    case statusChanged(DeviceStatus)
    case stopRecordingButtonTapped
    case task
    case warningActionTapped(DeviceStatusCardState.Warning)
  }

  static let networkSettingsURL: URL? = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")

  @Dependency(\.deviceStatus) var deviceStatus
  @Dependency(\.openURL) var openURL

  public init() {
  }

  public var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case let .actionFailed(message):
        state.actionError = message
        return .none

      case .appBecameActive:
        return .run { [deviceStatus] _ in await deviceStatus.refreshHelper() }

      case .binding:
        return .none

      case .pauseCaptureButtonTapped:
        return .run { [deviceStatus] _ in await deviceStatus.pauseCapture() }

      case .resumeCaptureButtonTapped:
        return .run { [deviceStatus] _ in await deviceStatus.resumeCapture() }

      case let .routesMacTrafficToggled(routes):
        let previous = state.status?.routesMacTraffic ?? false
        guard state.pendingRoute == nil, routes != previous else { return .none }
        if state.status?.isProxyRunning == true {
          state.pendingRoute = routes
        } else {
          state.status?.routesMacTraffic = routes
        }
        return .run { [deviceStatus] send in
          let error = await deviceStatus.setRoutesMacTraffic(routes)
          await send(.routingFinished(requested: routes, previous: previous, error: error))
        }

      case let .routingFinished(requested, previous, error):
        state.pendingRoute = nil
        state.status?.routesMacTraffic = requested
        guard let error else { return .none }
        if requested, state.status?.helper != .installed {
          return .none
        }
        state.routingError = error
        guard requested else { return .none }
        state.status?.routesMacTraffic = previous
        return .run { [deviceStatus] _ in await deviceStatus.saveRoutesMacTraffic(previous) }

      case let .statusChanged(status):
        let previous = state.status
        state.status = status
        guard let previous else { return .none }
        if previous.isProxyRunning != status.isProxyRunning {
          return .run { [deviceStatus] _ in
            await deviceStatus.refreshCertificate()
            await deviceStatus.refreshSimulators()
          }
        }
        if previous.isHTTPSInspectionEnabled != status.isHTTPSInspectionEnabled {
          return .run { [deviceStatus] _ in await deviceStatus.refreshCertificate() }
        }
        return .none

      case .stopRecordingButtonTapped:
        return .run { [deviceStatus] _ in await deviceStatus.stopRecording() }

      case .task:
        return .merge(
          .run { [deviceStatus] _ in await deviceStatus.refreshHelper() },
          .run { [deviceStatus] _ in
            await deviceStatus.refreshCertificate()
            await deviceStatus.refreshSimulators()
          },
          .run { [deviceStatus] send in
            for await status in await deviceStatus.statuses() {
              await send(.statusChanged(status))
            }
          },
        )

      case let .warningActionTapped(warning):
        return perform(warning, state: state)
      }
    }
  }

  private func perform(_ warning: DeviceStatusCardState.Warning, state: State) -> Effect<Action> {
    switch warning {
    case .persistenceSafeMode, .persistenceRelaunchRequired:
      return .run { [deviceStatus] _ in await deviceStatus.recoverStorage() }

    case .networkDisconnected, .vpnDetected:
      return open(Self.networkSettingsURL)

    case .helperNotInstalled:
      return .run { [deviceStatus] send in
        do {
          _ = try await deviceStatus.prepareHelper()
        } catch {
          await send(.actionFailed(error.localizedDescription))
        }
      }

    case .helperRequiresApproval:
      return .run { [deviceStatus] _ in await deviceStatus.openLoginItems() }

    case .systemProxyRecoveryRequired:
      return retrySystemProxyCleanup(helper: state.status?.helper ?? .installed)

    case .systemProxyDisabled:
      guard state.status?.endpointAddress != nil else {
        return .send(.actionFailed(
          String(localized: "The proxy listener is unavailable. Restart the proxy and try again.")
        ))
      }
      return .run { [deviceStatus] _ in await deviceStatus.enableSystemProxy() }

    case .certificateError, .certificateRequired:
      return .run { [deviceStatus] _ in await deviceStatus.trustCertificate() }

    case .mitmDisabled:
      return .run { [deviceStatus] _ in await deviceStatus.openHTTPSSettings() }

    case .simulatorCertMissing, .simulatorCertError:
      return .run { [deviceStatus] _ in await deviceStatus.installSimulatorCertificate() }
    }
  }

  private func retrySystemProxyCleanup(helper: HelperState.Registration) -> Effect<Action> {
    switch helper {
    case .installed:
      .run { [deviceStatus] _ in await deviceStatus.disableSystemProxy() }

    case .requiresApproval:
      .run { [deviceStatus] _ in await deviceStatus.openLoginItems() }

    case .notInstalled:
      .run { [deviceStatus] send in
        do {
          switch try await deviceStatus.prepareHelper() {
          case .installed:
            await deviceStatus.disableSystemProxy()

          case .requiresApproval:
            await deviceStatus.openLoginItems()

          case .notInstalled:
            await send(.actionFailed(String(localized: "The privileged helper could not be installed.")))
          }
        } catch {
          await send(.actionFailed(error.localizedDescription))
        }
      }
    }
  }

  private func open(_ url: URL?) -> Effect<Action> {
    guard let url else { return .none }
    return .run { [openURL] _ in await openURL(url) }
  }
}
