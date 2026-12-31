import Foundation
import SetupClient

#if DEBUG
private let demoFreshCertificate = ProcessInfo.processInfo.environment["LENS_CERT_DEMO"] == "fresh"

private let demoProxyOn = ProcessInfo.processInfo.environment["LENS_PROXY_DEMO"] == "on"
#endif

@MainActor
enum SetupFixture {
  static var certificateTrust: CertificateTrust? {
    #if DEBUG
    if let fixture = OnboardingVerificationFixture.active {
      return CertificateTrust(status: fixture.certificateTrusted ? .installed : .notInstalled)
    }
    if demoProxyOn {
      return CertificateTrust(status: .installed)
    }
    if demoFreshCertificate {
      return CertificateTrust(status: .notInstalled)
    }
    #endif
    return nil
  }

  static var certificatePreparation: CertificatePreparation? {
    #if DEBUG
    if OnboardingVerificationFixture.active != nil {
      return .ready(fingerprint: "4A7F2C9EB10D6C33F28E51C3")
    }
    #endif
    return nil
  }

  static var route: SystemProxyRoute? {
    #if DEBUG
    if let fixture = OnboardingVerificationFixture.active {
      return SystemProxyRoute(
        isListening: fixture.listenerRunning,
        isSystemProxyEnabled: fixture.proxyEnabled,
        network: .wifi,
      )
    }
    if demoProxyOn {
      return SystemProxyRoute(isListening: true, isSystemProxyEnabled: true, network: .wifi)
    }
    #endif
    return nil
  }

  static func trustCertificate() -> Bool {
    #if DEBUG
    if let fixture = OnboardingVerificationFixture.active {
      fixture.certificateTrusted = true
      return true
    }
    #endif
    return false
  }

  static func startListener() -> Bool {
    #if DEBUG
    if let fixture = OnboardingVerificationFixture.active {
      fixture.listenerRunning = true
      return true
    }
    if demoProxyOn {
      return true
    }
    #endif
    return false
  }

  static func setSystemProxy(_ enabled: Bool) -> Bool {
    #if DEBUG
    if let fixture = OnboardingVerificationFixture.active {
      fixture.proxyEnabled = enabled
      return true
    }
    if demoProxyOn {
      return true
    }
    #endif
    return false
  }
}
