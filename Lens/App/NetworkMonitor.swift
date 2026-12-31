import Network
import Observation
import os.log

nonisolated enum NetworkPathAvailability: Equatable {
  case unknown
  case unavailable
  case available
}

nonisolated struct OfflineRestoreRetryCoordinator {
  private var hasRetriedDuringAvailablePath = false

  mutating func pathDidChange(
    to availability: NetworkPathAvailability,
    authState: AuthSessionState,
  ) -> Bool {
    guard availability == .available else {
      hasRetriedDuringAvailablePath = false
      return false
    }

    hasRetriedDuringAvailablePath = false
    return retryIfNeeded(authState: authState)
  }

  mutating func authStateDidChange(
    to authState: AuthSessionState,
    pathAvailability: NetworkPathAvailability,
  ) -> Bool {
    if authState.isAuthenticated {
      hasRetriedDuringAvailablePath = false
      return false
    }
    guard pathAvailability == .available else { return false }
    return retryIfNeeded(authState: authState)
  }

  private mutating func retryIfNeeded(authState: AuthSessionState) -> Bool {
    guard
      authState.canAutomaticallyRetryRestore,
      !hasRetriedDuringAvailablePath
    else { return false }

    hasRetriedDuringAvailablePath = true
    return true
  }
}

@Observable
@MainActor
final class NetworkMonitor {
  private(set) var isNetworkAvailable = true
  private(set) var hasReceivedInitialPath = false
  private(set) var isVPNActive = false
  private(set) var vpnInterfaceName: String?
  private(set) var activeInterfaces: [String] = []
  private(set) var primaryInterfaceType: NWInterface.InterfaceType?

  private let monitor: NWPathMonitor = .init()
  private let queue: DispatchQueue = .init(label: "com.whitehyun.Lens.NetworkMonitor")
  private var isRunning = false
  @ObservationIgnored var pathDidChange: (() -> Void)?
  private static let logger: Logger = .init(
    subsystem: "com.whitehyun.Lens",
    category: "NetworkMonitor",
  )

  var pathAvailability: NetworkPathAvailability {
    guard hasReceivedInitialPath else { return .unknown }
    return isNetworkAvailable ? .available : .unavailable
  }

  func start() {
    guard !isRunning else { return }
    isRunning = true

    monitor.pathUpdateHandler = { [weak self] path in
      Task { @MainActor in
        guard let self else { return }
        let wasVPN = self.isVPNActive
        self.isNetworkAvailable = (path.status == .satisfied)
        self.hasReceivedInitialPath = true

        let interfaces = Self.dedupePreservingOrder(path.availableInterfaces.map(\.name))
        self.activeInterfaces = interfaces
        self.primaryInterfaceType = path.availableInterfaces.first?.type

        let result = Self.detectVPN(interfaceNames: interfaces)
        self.isVPNActive = result.isActive
        self.vpnInterfaceName = result.name
        self.pathDidChange?()

        if result.isActive, !wasVPN {
          Self.logger.info("VPN detected: \(result.name ?? "unknown", privacy: .public)")
        } else if !result.isActive, wasVPN {
          Self.logger.info("VPN disconnected")
        }
      }
    }
    monitor.start(queue: queue)
  }

  func stop() {
    monitor.cancel()
  }

  static func dedupePreservingOrder(_ names: [String]) -> [String] {
    var seen = Set<String>()
    return names.filter { seen.insert($0).inserted }
  }

  private static let vpnPrefixes = ["ipsec", "ppp", "tun"]

  static func detectVPN(interfaceNames: [String]) -> (isActive: Bool, name: String?) {
    let vpnInterface = interfaceNames.first { name in
      vpnPrefixes.contains(where: { name.hasPrefix($0) })
    }
    return (vpnInterface != nil, vpnInterface)
  }
}
