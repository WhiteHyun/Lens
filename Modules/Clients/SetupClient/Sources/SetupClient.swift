import Dependencies
import DependenciesMacros
import Foundation
import LensFoundation

public struct HelperState: Equatable, Sendable {
  public enum Registration: Equatable, Sendable {
    case notInstalled
    case requiresApproval
    case installed
  }

  public var isAvailable: Bool
  public var registration: Registration

  public init(isAvailable: Bool = false, registration: Registration = .notInstalled) {
    self.isAvailable = isAvailable
    self.registration = registration
  }
}

public struct CertificateTrust: Equatable, Sendable {
  public enum Status: Equatable, Sendable {
    case unknown
    case notInstalled
    case installed
    case mismatch
    case error(String)
  }

  public var status: Status
  public var isBusy: Bool
  public var isChecking: Bool

  public init(status: Status = .unknown, isBusy: Bool = false, isChecking: Bool = false) {
    self.status = status
    self.isBusy = isBusy
    self.isChecking = isChecking
  }
}

public struct SimulatorTrust: Equatable, Sendable {
  public enum Status: Equatable, Sendable {
    case unknown
    case noBootedDevice
    case notInstalled
    case installed
    case error(String)
  }

  public struct Device: Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var runtime: String

    public init(id: String, name: String, runtime: String) {
      self.id = id
      self.name = name
      self.runtime = runtime
    }
  }

  public var isXcodeAvailable: Bool
  public var status: Status
  public var isBusy: Bool
  public var devices: [Device]

  public init(
    isXcodeAvailable: Bool = false,
    status: Status = .unknown,
    isBusy: Bool = false,
    devices: [Device] = [],
  ) {
    self.isXcodeAvailable = isXcodeAvailable
    self.status = status
    self.isBusy = isBusy
    self.devices = devices
  }
}

public enum CertificatePreparation: Equatable, Sendable {
  case ready(fingerprint: String)
  case failed(String)
}

public struct SystemProxyRoute: Equatable, Sendable {
  public enum Network: Equatable, Sendable {
    case wifi
    case ethernet
    case cellular
    case other
  }

  public var isListening: Bool
  public var isSystemProxyEnabled: Bool
  public var routesMacTraffic: Bool
  public var network: Network

  public init(
    isListening: Bool = false,
    isSystemProxyEnabled: Bool = false,
    routesMacTraffic: Bool = false,
    network: Network = .other,
  ) {
    self.isListening = isListening
    self.isSystemProxyEnabled = isSystemProxyEnabled
    self.routesMacTraffic = routesMacTraffic
    self.network = network
  }
}

@DependencyClient
public struct SetupClient: Sendable {
  public var helperStates: @Sendable () async -> AsyncStream<HelperState> = { .finished }
  public var installHelper: @MainActor @Sendable () -> String?
  public var uninstallHelper: @MainActor @Sendable () async -> String?
  public var refreshHelper: @MainActor @Sendable () async -> Void

  public var certificateTrusts: @Sendable () async -> AsyncStream<CertificateTrust> = { .finished }
  public var refreshCertificateTrust: @MainActor @Sendable () async -> Void
  public var trustCertificate: @MainActor @Sendable () async -> String?
  public var removeCertificateTrust: @MainActor @Sendable () async -> String?
  public var certificatePEM: @MainActor @Sendable () async throws -> String
  public var rotateCertificateAuthority: @MainActor @Sendable () async -> String?

  public var simulatorTrusts: @Sendable () async -> AsyncStream<SimulatorTrust> = { .finished }
  public var refreshSimulators: @MainActor @Sendable () async -> Void
  public var installSimulatorCertificate: @MainActor @Sendable () async -> String?

  public var prepareCertificate: @MainActor @Sendable () async -> CertificatePreparation = { .failed("") }
  public var systemProxyRoutes: @Sendable () async -> AsyncStream<SystemProxyRoute> = { .finished }
  public var startListener: @MainActor @Sendable () async -> String?
  public var setSystemProxy: @MainActor @Sendable (_ enabled: Bool) async -> String?
  public var setRoutesMacTraffic: @MainActor @Sendable (_ routes: Bool) async -> String?

  public var readinessInputs: @Sendable () async -> AsyncStream<SetupReadiness.Inputs> = { .finished }
  public var refreshReadiness: @MainActor @Sendable () async -> Void
  public var recover: @MainActor @Sendable (_ action: SetupReadiness.RecoveryAction) async -> String?

  public var firstCaptureVerifications: @Sendable () async -> AsyncStream<FirstCaptureVerification> = { .finished }
  public var prepareFirstCapture: @MainActor @Sendable (_ readiness: SetupReadiness) -> FirstCaptureVerification.Context?
  public var retryFirstCapture: @MainActor @Sendable (_ readiness: SetupReadiness) -> Void
}

extension AsyncStream {
  fileprivate static var finished: Self {
    AsyncStream { $0.finish() }
  }
}

extension SetupClient: TestDependencyKey {
  public static let testValue: SetupClient = .init()
}

extension DependencyValues {
  public var setup: SetupClient {
    get { self[SetupClient.self] }
    set { self[SetupClient.self] = newValue }
  }
}
