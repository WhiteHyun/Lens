import Foundation
import ProxyEngine

public nonisolated struct FirstCaptureVerification: Equatable, Sendable {
  public nonisolated struct Context: Equatable, Sendable {
    public let target: SetupReadiness.Target
    public let endpoint: ProxyEndpoint
    public let certificateIdentity: String?
    public let proxyLifecycleGeneration: UInt

    public init(
      target: SetupReadiness.Target,
      endpoint: ProxyEndpoint,
      certificateIdentity: String? = nil,
      proxyLifecycleGeneration: UInt,
    ) {
      self.target = target
      self.endpoint = endpoint
      self.certificateIdentity = certificateIdentity
      self.proxyLifecycleGeneration = proxyLifecycleGeneration
    }
  }

  public nonisolated struct Environment: Equatable, Sendable {
    public let isNetworkAvailable: Bool
    public let isVPNActive: Bool
    public let isProxyRunning: Bool
    public let currentEndpoint: ProxyEndpoint?

    public init(
      isNetworkAvailable: Bool,
      isVPNActive: Bool,
      isProxyRunning: Bool,
      currentEndpoint: ProxyEndpoint? = nil,
    ) {
      self.isNetworkAvailable = isNetworkAvailable
      self.isVPNActive = isVPNActive
      self.isProxyRunning = isProxyRunning
      self.currentEndpoint = currentEndpoint
    }
  }

  public nonisolated struct CaptureEvent: Equatable, Sendable {
    public let url: URL
    public let isHTTPS: Bool
    public let startTime: Date
    public let statusCode: Int?
    public let completionTime: Date?
    public let connectionState: ConnectionState
    public let clientAddress: String?

    public init(
      url: URL,
      isHTTPS: Bool,
      startTime: Date,
      statusCode: Int? = nil,
      completionTime: Date? = nil,
      connectionState: ConnectionState,
      clientAddress: String? = nil,
    ) {
      self.url = url
      self.isHTTPS = isHTTPS
      self.startTime = startTime
      self.statusCode = statusCode
      self.completionTime = completionTime
      self.connectionState = connectionState
      self.clientAddress = clientAddress
    }
  }

  public nonisolated enum LegProgress: Equatable, Sendable {
    case pending
    case requestSeen
    case completed(statusCode: Int)
    case failed

    public var isCompleted: Bool {
      if case .completed = self {
        return true
      }
      return false
    }
  }

  public nonisolated struct Run: Equatable, Sendable {
    public let context: Context
    public let probe: FirstCaptureProbe
    public let startedAt: Date
    public var http: LegProgress = .pending
    public var https: LegProgress = .pending
  }

  public nonisolated struct Success: Equatable, Sendable {
    public let context: Context
    public let probe: FirstCaptureProbe
    public let statusCode: Int
    public let completedAt: Date
  }

  public nonisolated enum Failure: Equatable, Sendable {
    case launchFailed(String)
    case networkUnavailable
    case vpnBlocked
    case listenerStopped
    case endpointChanged
    case systemProxyNotApplied
    case httpResponseIncomplete
    case certificateUntrusted
    case httpsResponseIncomplete

    public var title: String {
      switch self {
      case .launchFailed: String(localized: "Could not launch the verification page")
      case .networkUnavailable: String(localized: "Network unavailable")
      case .vpnBlocked: String(localized: "VPN may be blocking the probe")
      case .listenerStopped: String(localized: "Proxy stopped")
      case .endpointChanged: String(localized: "Proxy endpoint changed")
      case .systemProxyNotApplied: String(localized: "Probe did not reach Lens")
      case .httpResponseIncomplete: String(localized: "HTTP response did not complete")
      case .certificateUntrusted: String(localized: "Lens CA is not trusted")
      case .httpsResponseIncomplete: String(localized: "HTTPS response did not complete")
      }
    }

    public var detail: String {
      switch self {
      case let .launchFailed(message):
        message
      case .networkUnavailable:
        String(localized: "Reconnect this Mac and the target device, then retry the verification.")
      case .vpnBlocked:
        String(localized: "Disconnect the VPN on this Mac and the target device before retrying.")
      case .listenerStopped:
        String(localized: "Start the proxy again, then verify.")
      case .endpointChanged:
        String(localized: "The listener moved after this attempt began. Apply the current endpoint on the target, then retry.")
      case .systemProxyNotApplied:
        String(localized: "Recheck the target's proxy host and port. HTTP traffic with this attempt's token never reached Lens.")
      case .httpResponseIncomplete:
        String(localized: "The HTTP probe reached Lens, but its response failed or did not finish. Check the network and retry.")
      case .certificateUntrusted:
        String(localized: "HTTP reached Lens, but the HTTPS probe did not. Reinstall the active Lens CA and enable full trust.")
      case .httpsResponseIncomplete:
        String(localized: "Lens decrypted the request, but no complete response arrived. Check the network and retry.")
      }
    }

    public var actionTitle: String {
      switch self {
      case .networkUnavailable, .vpnBlocked: String(localized: "Open Network Settings")
      case .listenerStopped: String(localized: "Start Proxy")
      case .endpointChanged: String(localized: "Open Proxy Settings")
      case .systemProxyNotApplied: String(localized: "Retry After Checking Proxy")
      case .httpResponseIncomplete: String(localized: "Retry HTTP Probe")
      case .certificateUntrusted: String(localized: "Retry After Trusting CA")
      case .httpsResponseIncomplete, .launchFailed: String(localized: "Retry Verification")
      }
    }

    public var recoveryAction: SetupReadiness.RecoveryAction? {
      switch self {
      case .networkUnavailable, .vpnBlocked: .openNetworkSettings
      case .listenerStopped: .startProxy
      case .endpointChanged: .openLensProxySettings
      case .certificateUntrusted: .installCertificate
      case .systemProxyNotApplied, .httpResponseIncomplete, .httpsResponseIncomplete, .launchFailed: nil
      }
    }
  }

  public nonisolated enum State: Equatable, Sendable {
    case idle
    case running(Run)
    case succeeded(Success)
    case failed(Run, Failure)
    case timedOut(Run, Failure)

    public var context: Context? {
      switch self {
      case .idle: nil
      case let .running(run), let .failed(run, _), let .timedOut(run, _): run.context
      case let .succeeded(success): success.context
      }
    }
  }

  public private(set) var state: State = .idle

  public init() {
  }

  public mutating func start(
    context: Context,
    probe: FirstCaptureProbe,
    at date: Date,
  ) {
    state = .running(Run(context: context, probe: probe, startedAt: date))
  }

  public mutating func observe(_ event: CaptureEvent) {
    guard case var .running(run) = state, event.startTime >= run.startedAt else { return }
    let leg = Self.matchingLeg(for: event, run: run)
    guard let leg else { return }

    let progress: LegProgress =
      if event.connectionState == .failed {
        .failed
      } else if
        event.connectionState == .completed,
        event.completionTime != nil,
        let statusCode = event.statusCode {
        .completed(statusCode: statusCode)
      } else {
        .requestSeen
      }

    switch leg {
    case .http:
      run.http = progress
    case .https:
      run.https = progress
    }

    if case let .completed(statusCode) = run.https {
      state = .succeeded(Success(
        context: run.context,
        probe: run.probe,
        statusCode: statusCode,
        completedAt: event.completionTime ?? Date(),
      ))
    } else {
      state = .running(run)
    }
  }

  public mutating func fail(_ failure: Failure) {
    guard case let .running(run) = state else { return }
    state = .failed(run, failure)
  }

  public mutating func timeOut(environment: Environment) {
    guard case let .running(run) = state else { return }
    state = .timedOut(run, Self.diagnosis(for: run, environment: environment))
  }

  public func isSuccessful(for context: Context) -> Bool {
    guard case let .succeeded(success) = state else { return false }
    return success.context == context
  }

  public func shouldObserve(_ event: CaptureEvent) -> Bool {
    guard case let .running(run) = state, event.startTime >= run.startedAt else { return false }
    return Self.matchingLeg(for: event, run: run) != nil
  }

  private static func diagnosis(
    for run: Run,
    environment: Environment,
  ) -> Failure {
    if !environment.isNetworkAvailable {
      return .networkUnavailable
    }
    if environment.isVPNActive {
      return .vpnBlocked
    }
    if !environment.isProxyRunning {
      return .listenerStopped
    }
    if environment.currentEndpoint != run.context.endpoint {
      return .endpointChanged
    }
    switch run.http {
    case .pending:
      return .systemProxyNotApplied
    case .requestSeen, .failed:
      return .httpResponseIncomplete
    case .completed:
      break
    }
    if run.https == .requestSeen || run.https == .failed {
      return .httpsResponseIncomplete
    }
    return .certificateUntrusted
  }

  private static func matchingLeg(
    for event: CaptureEvent,
    run: Run,
  ) -> FirstCaptureProbe.Leg? {
    guard isAllowedClient(event.clientAddress, for: run.context) else { return nil }
    if run.probe.matches(event.url, leg: .http), !event.isHTTPS {
      return .http
    }
    if run.probe.matches(event.url, leg: .https), event.isHTTPS {
      return .https
    }
    return nil
  }

  private static func isAllowedClient(
    _ clientAddress: String?,
    for context: Context,
  ) -> Bool {
    switch context.target {
    case .iOSPhysicalDevice, .androidPhysicalDevice:
      guard let clientAddress else { return false }
      return !TrafficOrigin.isLoopbackAddress(clientAddress)
        && normalizedAddress(clientAddress) != normalizedAddress(context.endpoint.host)

    case .mac, .iOSSimulator, .androidEmulator:
      return true
    }
  }

  private static func normalizedAddress(_ address: String) -> String {
    address.split(separator: "%", maxSplits: 1).first.map(String.init)?.lowercased() ?? address.lowercased()
  }
}
