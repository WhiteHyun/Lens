import Dependencies
import Foundation
import LensCoreKit
import LensFoundation
import Network
import Observation
import ProxyConfigClient
import ProxyEngine
import SetupClient
import Synchronization

extension AppState {
  func provideSetupDependencies(_ values: inout DependencyValues) {
    let owner = WeakAppState()
    owner.appState = self
    values.setup = .live(owner)
    values.proxyConfig = .live(owner)
  }
}

extension SetupClient {
  static func live(_ owner: WeakAppState) -> Self {
    SetupClient(
      helperStates: {
        await observedValues { owner.appState?.helperState ?? HelperState() }
      },
      installHelper: {
        do {
          try owner.appState?.systemProxyManager.installHelper()
          return nil
        } catch {
          return String(describing: error)
        }
      },
      uninstallHelper: {
        do {
          try await owner.appState?.uninstallSystemProxyHelper()
          return nil
        } catch {
          return error.localizedDescription
        }
      },
      refreshHelper: { await owner.appState?.systemProxyManager.refreshHelperStatusDetectingManualLoad() },
      certificateTrusts: {
        await observedValues { owner.appState?.certificateTrust ?? CertificateTrust() }
      },
      refreshCertificateTrust: { await owner.appState?.refreshCertificateStatus()?.value },
      trustCertificate: {
        if SetupFixture.trustCertificate() {
          return nil
        }
        guard let appState = owner.appState else { return nil }
        do {
          let certificate = try appState.certificateForSetup()
          await appState.certificateTrustManager.installCertificate(derData: certificate.der)
        } catch {
          return error.localizedDescription
        }
        if case let .error(message) = appState.certificateTrustManager.installStatus {
          return message
        }
        return nil
      },
      removeCertificateTrust: {
        guard let appState = owner.appState else { return nil }
        do {
          let fingerprint = try appState.runningCertificate().sha256Fingerprint
          await appState.certificateTrustManager.uninstallCertificate(sha256Fingerprint: fingerprint)
          return nil
        } catch {
          return error.localizedDescription
        }
      },
      certificatePEM: {
        guard let certificate = owner.appState?.core.proxyListener.certificate else {
          throw CertificateUnavailable()
        }
        return certificate.pem
      },
      rotateCertificateAuthority: {
        do {
          try await owner.appState?.rotateCA()
          return nil
        } catch {
          return error.localizedDescription
        }
      },
      simulatorTrusts: {
        await observedValues { owner.appState?.simulatorTrust ?? SimulatorTrust() }
      },
      refreshSimulators: {
        guard let manager = owner.appState?.simulatorCertManager else { return }
        await manager.checkXcodeAvailability()
        if manager.isXcodeAvailable {
          await manager.refreshBootedDevices()
        }
      },
      installSimulatorCertificate: {
        guard let appState = owner.appState else { return nil }
        do {
          let certificate = try appState.runningCertificate()
          await appState.simulatorCertManager.installCertificate(
            pemData: certificate.pem,
            certificateIdentity: certificate.sha256Fingerprint,
          )
          return nil
        } catch {
          return error.localizedDescription
        }
      },
      prepareCertificate: {
        if let fixture = SetupFixture.certificatePreparation {
          return fixture
        }
        guard let appState = owner.appState else { return .failed(String(localized: "Lens is closing.")) }
        return await appState.prepareCertificateForSetup()
      },
      systemProxyRoutes: {
        await observedValues { owner.appState?.systemProxyRoute ?? SystemProxyRoute() }
      },
      startListener: {
        if SetupFixture.startListener() {
          return nil
        }
        return await owner.appState?.startListenerForSetup()
      },
      setSystemProxy: { enabled in
        if SetupFixture.setSystemProxy(enabled) {
          return nil
        }
        guard let appState = owner.appState else { return nil }
        guard enabled else {
          appState.routesMacTraffic = false
          _ = await appState.disableSystemProxy()
          return nil
        }
        if let error = await appState.startListenerForSetup() {
          return error
        }
        appState.routesMacTraffic = true
        if appState.isProxyRunning {
          _ = await appState.enableSystemProxy()
        }
        return nil
      },
      setRoutesMacTraffic: { routes in
        await owner.appState?.setRoutesMacTraffic(routes)
      },
      readinessInputs: {
        await observedValues { owner.appState?.setupReadinessInputs ?? SetupReadiness.Inputs() }
      },
      refreshReadiness: { await owner.appState?.refreshSetupReadiness() },
      recover: { action in await owner.appState?.performSetupRecovery(action) },
      firstCaptureVerifications: {
        await observedValues { owner.appState?.firstCaptureVerifier.verification ?? FirstCaptureVerification() }
      },
      prepareFirstCapture: { readiness in
        guard let appState = owner.appState else { return nil }
        appState.prepareFirstCapture(for: readiness)
        return readiness.isReady ? appState.firstCaptureContext(for: readiness) : nil
      },
      retryFirstCapture: { readiness in
        guard let appState = owner.appState else { return }
        appState.updateFirstCaptureEnvironment(for: readiness)
        appState.firstCaptureVerifier.retry()
      },
    )
  }
}

extension AppState {
  var helperState: HelperState {
    HelperState(
      isAvailable: systemProxyManager.isHelperAvailable,
      registration: .init(systemProxyManager.helperStatus),
    )
  }

  var certificateTrust: CertificateTrust {
    SetupFixture.certificateTrust ?? CertificateTrust(certificateTrustManager)
  }

  var simulatorTrust: SimulatorTrust {
    SimulatorTrust(
      isXcodeAvailable: simulatorCertManager.isXcodeAvailable || !simulatorCertManager.hasLookedForXcode,
      status: .init(simulatorCertManager.installStatus),
      isBusy: simulatorCertManager.isOperationInProgress,
      devices: simulatorCertManager.bootedDevices.map { .init(id: $0.udid, name: $0.name, runtime: $0.runtime) },
    )
  }

  var systemProxyRoute: SystemProxyRoute {
    SetupFixture.route ?? SystemProxyRoute(
      isListening: isProxyRunning,
      isSystemProxyEnabled: systemProxyManager.isSystemProxyEnabled,
      routesMacTraffic: routesMacTraffic,
      network: .init(networkMonitor.primaryInterfaceType),
    )
  }
}

extension AppState {
  fileprivate func prepareCertificateForSetup() async -> CertificatePreparation {
    let certificate: ProxyCertificate
    do {
      certificate = try core.proxyListener.certificate ?? preparedCertificate
        ?? ProxyCertificate(CertificateAuthority())
    } catch {
      return .failed(ProxyStartError(from: error, port: proxyConfiguration.port).message)
    }
    preparedCertificate = certificate
    let fingerprint = certificate.sha256Fingerprint
    await certificateTrustManager.checkInstallStatus(sha256Fingerprint: fingerprint)
    return .ready(fingerprint: fingerprint)
  }

  fileprivate func startListenerForSetup() async -> String? {
    guard !isProxyRunning else { return nil }
    do {
      try await startProxy(performPostStartSideEffects: true)
      return nil
    } catch is CancellationError {
      return nil
    } catch {
      return ProxyStartError(from: error, port: proxyConfiguration.port).message
    }
  }

  fileprivate func certificateForSetup() throws -> ProxyCertificate {
    guard let certificate = core.proxyListener.certificate ?? preparedCertificate else {
      throw CertificateUnavailable()
    }
    return certificate
  }
}

extension SystemProxyRoute.Network {
  init(_ type: NWInterface.InterfaceType?) {
    switch type {
    case .wifi: self = .wifi
    case .wiredEthernet: self = .ethernet
    case .cellular: self = .cellular
    default: self = .other
    }
  }
}

private struct CertificateUnavailable: LocalizedError {
  var errorDescription: String? {
    String(localized: "Proxy is not running. Start the proxy to manage certificates.")
  }
}

extension AppState {
  fileprivate func runningCertificate() throws -> ProxyCertificate {
    guard let certificate = core.proxyListener.certificate else { throw CertificateUnavailable() }
    return certificate
  }
}

extension CertificateTrust {
  init(_ manager: CertificateTrustManager) {
    self.init(
      status: Status(manager.installStatus),
      isBusy: manager.isOperationInProgress,
      isChecking: manager.isChecking,
    )
  }
}

extension CertificateTrust.Status {
  init(_ status: CertificateTrustManager.InstallStatus) {
    switch status {
    case .unknown: self = .unknown
    case .notInstalled: self = .notInstalled
    case .installed: self = .installed
    case .mismatch: self = .mismatch
    case let .error(message): self = .error(message)
    }
  }
}

extension SimulatorTrust.Status {
  init(_ status: SimulatorCertManager.InstallStatus) {
    switch status {
    case .unknown: self = .unknown
    case .noBootedDevice: self = .noBootedDevice
    case .notInstalled: self = .notInstalled
    case .installed: self = .installed
    case let .error(message): self = .error(message)
    }
  }
}

extension HelperState.Registration {
  init(_ status: SystemProxyManager.HelperStatus) {
    switch status {
    case .notInstalled: self = .notInstalled
    case .requiresApproval: self = .requiresApproval
    case .installed: self = .installed
    }
  }
}

extension ProxyConfigClient {
  static func live(_ owner: WeakAppState) -> Self {
    ProxyConfigClient(
      load: { owner.appState?.proxyConfiguration ?? ProxyConfiguration() },
      save: { owner.appState?.proxyConfiguration = $0 },
      inspectedHosts: {
        await observedValues { owner.appState?.proxyConfiguration.inspectedHosts ?? [] }
      },
      apply: {
        await owner.appState?.applyProxyConfiguration()
      },
      advertisedEndpoints: {
        await observedValues {
          owner.appState?.advertisedProxyEndpoint ?? ProxyEndpoint(host: "127.0.0.1", port: ProxyConfiguration().port)
        }
      },
      allowedDeviceCounts: {
        await observedValues { owner.appState?.proxyDevices.allowedCount ?? 0 }
      },
      forgetDevices: { owner.appState?.core.forgetProxyDevices() },
    )
  }
}

@MainActor
func observedValues<Value: Sendable & Equatable>(
  _ read: @escaping @MainActor () -> Value
) -> AsyncStream<Value> {
  AsyncStream { continuation in
    let stop = ObservationStop()
    follow(read, into: continuation, until: stop, last: nil)
    continuation.onTermination = { _ in stop.flag.store(true, ordering: .relaxed) }
  }
}

@MainActor
private func follow<Value: Sendable & Equatable>(
  _ read: @escaping @MainActor () -> Value,
  into continuation: AsyncStream<Value>.Continuation,
  until stop: ObservationStop,
  last: Value?,
) {
  guard !stop.flag.load(ordering: .relaxed) else { return }
  let value = withObservationTracking(read) {
    Task { @MainActor in follow(read, into: continuation, until: stop, last: nil) }
  }
  if value != last {
    continuation.yield(value)
  }
}

private final nonisolated class ObservationStop: Sendable {
  let flag: Atomic = .init(false)
}
