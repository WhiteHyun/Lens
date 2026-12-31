import AppFeature
import AppKit
import ComposableArchitecture
import LensCoreKit
import LensFoundation
import ProxyEngine
import ServiceManagement
import SettingsFeature

extension AppState {
  func refreshSetupReadiness() async {
    #if DEBUG
    if OnboardingVerificationFixture.active != nil {
      return
    }
    #endif
    await systemProxyManager.refreshHelperStatusDetectingManualLoad()
    await systemProxyManager.refreshEnabledConfiguration()

    let certificate = core.proxyListener.certificate ?? (try? ProxyCertificate(CertificateAuthority()))
    let fingerprint = certificate?.sha256Fingerprint
    simulatorCertManager.setActiveCertificateIdentity(fingerprint)
    if let fingerprint {
      await certificateTrustManager.checkInstallStatus(sha256Fingerprint: fingerprint)
    } else {
      certificateTrustManager.resetStatus()
    }

    await simulatorCertManager.checkXcodeAvailability()
    if simulatorCertManager.isXcodeAvailable {
      await simulatorCertManager.refreshBootedDevices()
    }
  }

  func firstCaptureContext(
    for readiness: SetupReadiness
  ) -> FirstCaptureVerification.Context? {
    guard let endpoint = readiness.endpoint else { return nil }
    return FirstCaptureVerification.Context(
      target: readiness.target,
      endpoint: endpoint,
      certificateIdentity: readiness.certificateIdentity,
      proxyLifecycleGeneration: core.proxyListener.generation,
    )
  }

  func prepareFirstCapture(for readiness: SetupReadiness) {
    guard readiness.isReady, let context = firstCaptureContext(for: readiness) else {
      firstCaptureVerifier.reset()
      return
    }
    firstCaptureVerifier.prepare(
      context: context,
      environment: firstCaptureEnvironment(for: readiness),
    )
  }

  func updateFirstCaptureEnvironment(for readiness: SetupReadiness) {
    firstCaptureVerifier.updateEnvironment(firstCaptureEnvironment(for: readiness))
  }

  func performSetupRecovery(_ action: SetupReadiness.RecoveryAction) async -> String? {
    #if DEBUG
    if let fixture = OnboardingVerificationFixture.active {
      switch action {
      case .startProxy: fixture.listenerRunning = true

      case .installCertificate: fixture.certificateTrusted = true

      case .enableSystemProxy:
        fixture.listenerRunning = true
        fixture.proxyEnabled = true

      default: return "This recovery action is unavailable in the isolated UI fixture."
      }
      return nil
    }
    #endif
    switch action {
    case .openNetworkSettings:
      openSystemSettings("x-apple.systempreferences:com.apple.Network-Settings.extension")
      return nil

    case .openLensProxySettings:
      appStore.send(.settings(.selectProxyRecovery(httpsInspectionEnabled: proxyConfiguration.mitmEnabled)))
      NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
      return nil

    case .startProxy:
      do {
        _ = try await startProxy(performPostStartSideEffects: true)
        return nil
      } catch {
        return ProxyStartError(from: error, port: proxyConfiguration.port).message
      }

    case .installCertificate:
      guard let certificate = core.proxyListener.certificate else {
        return String(localized: "Start the proxy before installing its active certificate.")
      }
      await certificateTrustManager.installCertificate(derData: certificate.der)
      if case let .error(message) = certificateTrustManager.installStatus {
        return message
      }
      return nil

    case .openLoginItemsSettings:
      SMAppService.openSystemSettingsLoginItems()
      return nil

    case .enableSystemProxy:
      routesMacTraffic = true
      if !isProxyRunning {
        do {
          _ = try await startProxy(performPostStartSideEffects: true)
        } catch {
          return ProxyStartError(from: error, port: proxyConfiguration.port).message
        }
      }
      switch await enableSystemProxy() {
      case .success:
        return nil
      case let .failure(failure):
        return failure.localizedDescription
      }

    case .openSimulator:
      guard
        let simulatorURL = NSWorkspace.shared.urlForApplication(
          withBundleIdentifier: "com.apple.iphonesimulator"
        )
      else {
        return String(localized: "Simulator.app could not be found. Open it from Xcode.")
      }
      let configuration = NSWorkspace.OpenConfiguration()
      do {
        _ = try await NSWorkspace.shared.openApplication(
          at: simulatorURL,
          configuration: configuration,
        )
        return nil
      } catch {
        return error.localizedDescription
      }

    case .openXcodeDownload:
      guard let url = URL(string: "macappstore://itunes.apple.com/app/id497799835") else { return nil }
      NSWorkspace.shared.open(url)
      return nil

    case .installSimulatorCertificate:
      await simulatorCertManager.checkXcodeAvailability()
      guard simulatorCertManager.isXcodeAvailable else {
        return String(localized: "Xcode command-line tools are unavailable.")
      }
      await simulatorCertManager.refreshBootedDevices()
      guard !simulatorCertManager.bootedDevices.isEmpty else {
        return String(localized: "Boot an iOS Simulator before installing the certificate.")
      }
      await installSimulatorCertificate()
      if case let .error(message) = simulatorCertManager.installStatus {
        return message
      }
      return nil
    }
  }

  var setupReadinessInputs: SetupReadiness.Inputs {
    #if DEBUG
    if let fixture = OnboardingVerificationFixture.active {
      return fixture.inputs
    }
    #endif
    return SetupReadiness.Inputs(
      isNetworkAvailable: networkMonitor.isNetworkAvailable,
      isVPNActive: networkMonitor.isVPNActive,
      isProxyRunning: isProxyRunning,
      isHTTPSInspectionEnabled: isProxyRunning && core.proxyListener.certificate != nil,
      boundEndpoint: core.proxyListener.bound,
      effectiveEndpoint: isProxyRunning ? core.proxyListener.advertised : nil,
      activeCertificateIdentity: setupCertificateIdentity,
      certificateState: certificateSetupState,
      helperState: helperSetupState,
      systemProxyState: systemProxySetupState,
      simulatorState: simulatorSetupState,
    )
  }

  private func firstCaptureEnvironment(
    for readiness: SetupReadiness
  ) -> FirstCaptureVerification.Environment {
    #if DEBUG
    if let fixture = OnboardingVerificationFixture.active {
      return .init(
        isNetworkAvailable: true,
        isVPNActive: false,
        isProxyRunning: fixture.listenerRunning,
        currentEndpoint: readiness.endpoint,
      )
    }
    #endif
    return FirstCaptureVerification.Environment(
      isNetworkAvailable: networkMonitor.isNetworkAvailable,
      isVPNActive: networkMonitor.isVPNActive,
      isProxyRunning: isProxyRunning,
      currentEndpoint: readiness.endpoint,
    )
  }

  private var setupCertificateIdentity: String? {
    core.proxyListener.certificate?.sha256Fingerprint
  }

  private var certificateSetupState: SetupReadiness.CertificateState {
    switch certificateTrustManager.installStatus {
    case .unknown: .unknown
    case .notInstalled: .notInstalled
    case .installed: .installed
    case .mismatch: .mismatch
    case let .error(message): .error(message)
    }
  }

  private var helperSetupState: SetupReadiness.HelperState {
    switch systemProxyManager.helperStatus {
    case .notInstalled: .notInstalled
    case .requiresApproval: .requiresApproval
    case .installed: .installed
    }
  }

  private var systemProxySetupState: SetupReadiness.SystemProxyState {
    switch systemProxyManager.operationState {
    case let .enabled(host, port) where systemProxyManager.isSystemProxyEnabled:
      .enabled(ProxyEndpoint(host: host, port: port))
    case .enabling, .disabling, .recovering:
      .changing
    case .recoveryRequired:
      .recoveryRequired(systemProxyManager.lastFailure?.localizedDescription)
    case .disabled, .enabled:
      .disabled
    }
  }

  private var simulatorSetupState: SetupReadiness.SimulatorState {
    guard simulatorCertManager.isXcodeAvailable else {
      return .xcodeUnavailable
    }
    switch simulatorCertManager.installStatus {
    case .unknown: return .unknown
    case .noBootedDevice: return .noBootedDevice
    case .notInstalled: return .certificateNotInstalled
    case .installed: return .certificateInstalled
    case let .error(message): return .error(message)
    }
  }

  private func openSystemSettings(_ urlString: String) {
    guard let url = URL(string: urlString) else { return }
    NSWorkspace.shared.open(url)
  }
}
