#if DEBUG
import Foundation
import LensFoundation
import ProxyEngine
import SwiftUI

@Observable
@MainActor
final class OnboardingVerificationFixture {
  static let active: OnboardingVerificationFixture? = {
    let environment = ProcessInfo.processInfo.environment
    guard
      Bundle.main.bundleIdentifier == "com.whitehyun.Lens.IntroQA",
      environment["LENS_TEST_ISOLATION"] == "1",
      environment["LENS_UI_TESTING"] == "1",
      ["fresh", "ready"].contains(environment["LENS_SETUP_FIXTURE"])
    else { return nil }
    if environment["LENS_SETUP_RESET_PROGRESS"] == "1" {
      for key in ["hasSeenWelcomeIntro", "hasCompletedOnboarding", "hasCompletedProxySetup"] {
        UserDefaults.standard.set(false, forKey: key)
      }
      UserDefaults.standard.set(OnboardingProgressMigration.currentVersion, forKey: "onboardingProgressMigrationVersion")
    }
    return OnboardingVerificationFixture(ready: environment["LENS_SETUP_FIXTURE"] == "ready")
  }()

  static let endpoint: ProxyEndpoint = .init(host: "192.0.2.10", port: 9090)
  var certificateTrusted: Bool
  var listenerRunning: Bool
  var proxyEnabled: Bool

  init(ready: Bool) {
    certificateTrusted = ready
    listenerRunning = ready
    proxyEnabled = ready
  }

  var inputs: SetupReadiness.Inputs {
    SetupReadiness.Inputs(
      isNetworkAvailable: true,
      isProxyRunning: listenerRunning,
      isHTTPSInspectionEnabled: listenerRunning,
      boundEndpoint: listenerRunning ? ProxyEndpoint(host: "0.0.0.0", port: Self.endpoint.port) : nil,
      effectiveEndpoint: listenerRunning ? Self.endpoint : nil,
      activeCertificateIdentity: "onboarding-ui-fixture",
      certificateState: certificateTrusted ? .installed : .notInstalled,
      helperState: .installed,
      systemProxyState: proxyEnabled ? .enabled(Self.endpoint) : .disabled,
      simulatorState: .certificateInstalled,
    )
  }

  func makeVerifier() -> FirstCaptureVerifier {
    weak var receiver: FirstCaptureVerifier?
    let verifier = FirstCaptureVerifier(launcher: FirstCaptureLauncher { probe, _ in
      guard ProcessInfo.processInfo.environment["LENS_SETUP_CAPTURE"] != "pending" else { return }
      try await Task.sleep(for: .milliseconds(500))
      for leg in [FirstCaptureProbe.Leg.http, .https] {
        let transaction = HttpTransaction(
          sequenceNumber: 1,
          startTime: Date(),
          method: "GET",
          url: probe.url(for: leg),
          host: FirstCaptureProbe.host,
          requestHeaders: [],
          requestBody: nil,
          requestSize: 0,
          isHTTPS: leg == .https,
          connectionState: .completed,
          clientAddress: "192.0.2.20",
        )
        transaction.statusCode = 204
        transaction.completionTime = Date()
        receiver?.observe(TrafficRow(transaction))
      }
    })
    receiver = verifier
    return verifier
  }
}
#endif
