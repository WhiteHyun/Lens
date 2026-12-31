import Dependencies
import DependenciesMacros
import Foundation
import SetupClient

public struct DeviceStatus: Equatable, Sendable {
  public struct Recording: Equatable, Sendable {
    public var startedAt: Date?
    public var requestCount: Int
    public var byteCount: Int

    public init(startedAt: Date? = nil, requestCount: Int = 0, byteCount: Int = 0) {
      self.startedAt = startedAt
      self.requestCount = requestCount
      self.byteCount = byteCount
    }
  }

  public enum Storage: Equatable, Sendable {
    case persistent
    case safeMode
    case relaunchRequired
  }

  public var isStarting: Bool
  public var isProxyRunning: Bool
  public var requiresSystemProxyRecovery: Bool
  public var isCapturePaused: Bool
  public var isNetworkAvailable: Bool
  public var isVPNActive: Bool
  public var recording: Recording?
  public var helper: HelperState.Registration
  public var isSystemProxyEnabled: Bool
  public var routesMacTraffic: Bool
  public var certificate: CertificateTrust
  public var isHTTPSInspectionEnabled: Bool
  public var isXcodeAvailable: Bool
  public var simulatorCertificate: SimulatorTrust.Status
  public var storage: Storage
  public var storageMessage: String
  public var endpointAddress: String?

  public init(
    isStarting: Bool = false,
    isProxyRunning: Bool = false,
    requiresSystemProxyRecovery: Bool = false,
    isCapturePaused: Bool = false,
    isNetworkAvailable: Bool = true,
    isVPNActive: Bool = false,
    recording: Recording? = nil,
    helper: HelperState.Registration = .installed,
    isSystemProxyEnabled: Bool = false,
    routesMacTraffic: Bool = true,
    certificate: CertificateTrust = .init(),
    isHTTPSInspectionEnabled: Bool = true,
    isXcodeAvailable: Bool = false,
    simulatorCertificate: SimulatorTrust.Status = .unknown,
    storage: Storage = .persistent,
    storageMessage: String = "",
    endpointAddress: String? = nil,
  ) {
    self.isStarting = isStarting
    self.isProxyRunning = isProxyRunning
    self.requiresSystemProxyRecovery = requiresSystemProxyRecovery
    self.isCapturePaused = isCapturePaused
    self.isNetworkAvailable = isNetworkAvailable
    self.isVPNActive = isVPNActive
    self.recording = recording
    self.helper = helper
    self.isSystemProxyEnabled = isSystemProxyEnabled
    self.routesMacTraffic = routesMacTraffic
    self.certificate = certificate
    self.isHTTPSInspectionEnabled = isHTTPSInspectionEnabled
    self.isXcodeAvailable = isXcodeAvailable
    self.simulatorCertificate = simulatorCertificate
    self.storage = storage
    self.storageMessage = storageMessage
    self.endpointAddress = endpointAddress
  }
}

@DependencyClient
public struct DeviceStatusClient: Sendable {
  public var statuses: @Sendable () async -> AsyncStream<DeviceStatus> = { AsyncStream { $0.finish() } }
  public var refreshHelper: @MainActor @Sendable () async -> Void
  public var refreshCertificate: @MainActor @Sendable () -> Void
  public var refreshSimulators: @MainActor @Sendable () async -> Void

  public var prepareHelper: @MainActor @Sendable () async throws -> HelperState.Registration
  public var enableSystemProxy: @MainActor @Sendable () async -> Void
  public var setRoutesMacTraffic: @MainActor @Sendable (_ routes: Bool) async -> String? = { _ in nil }
  public var saveRoutesMacTraffic: @MainActor @Sendable (_ routes: Bool) -> Void
  public var disableSystemProxy: @MainActor @Sendable () async -> Void
  public var trustCertificate: @MainActor @Sendable () -> Void
  public var installSimulatorCertificate: @MainActor @Sendable () async -> Void
  public var pauseCapture: @MainActor @Sendable () -> Void
  public var resumeCapture: @MainActor @Sendable () -> Void
  public var stopRecording: @MainActor @Sendable () async -> Void
  public var recoverStorage: @MainActor @Sendable () -> Void
  public var openHTTPSSettings: @MainActor @Sendable () -> Void
  public var openLoginItems: @MainActor @Sendable () -> Void
}

extension DeviceStatusClient: TestDependencyKey {
  public static let testValue: DeviceStatusClient = .init()
}

extension DependencyValues {
  public var deviceStatus: DeviceStatusClient {
    get { self[DeviceStatusClient.self] }
    set { self[DeviceStatusClient.self] = newValue }
  }
}
