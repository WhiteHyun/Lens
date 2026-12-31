#if os(macOS)
import AppKit
import Darwin
import Dependencies
import LensCoreKit
import LensFoundation
import LensPersistence
import OnboardingFeature
import SwiftUI
import ThemeUI
import XCTest
@testable import Lens
@testable import ProxyEngine

final class FigmaOnboardingCaptureTests: XCTestCase {
  override func setUp() {
    super.setUp()
    guard ProcessInfo.processInfo.environment["LENS_FIGMA_CAPTURE"] == "1" else { return }
    prepareDependencies {
      $0.uuid = UUIDGenerator { UUID() }
    }
  }

  @MainActor
  func testCaptureProductionOnboarding() async throws {
    guard ProcessInfo.processInfo.environment["LENS_FIGMA_CAPTURE"] == "1" else {
      throw XCTSkip("Set LENS_FIGMA_CAPTURE=1 to export the production onboarding views.")
    }

    let artifactRoot = ProcessInfo.processInfo.environment["LENS_FIGMA_ARTIFACT_DIR"] ?? "/tmp/lens-figma-actual"
    let directory = URL(fileURLWithPath: artifactRoot, isDirectory: true)
      .appendingPathComponent("onboarding", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let environmentKeys = [
      "LENS_ONBOARDING_STEP",
      "LENS_DEVICE_DEMO",
      "LENS_GUIDE_PHASE",
      "LENS_PROXY_DEMO",
      "LENS_CERT_DEMO",
      "LENS_THEME_DEMO",
      "LENS_AUTO_ADVANCE",
      "LENS_AUTO_BACK",
      "LENS_CARD_EXPORT",
      "LENS_CARD_SHUFFLE",
      "LENS_CARD_EMBLEM",
    ]
    let previousEnvironment = environmentKeys.map { ($0, ProcessInfo.processInfo.environment[$0]) }
    defer {
      for (key, value) in previousEnvironment {
        if let value {
          setenv(key, value, 1)
        } else {
          unsetenv(key)
        }
      }
    }
    for key in environmentKeys {
      unsetenv(key)
    }
    setenv("LENS_PROXY_DEMO", "on", 1)

    let authorityDirectory = FileManager.default.temporaryDirectory
      .appendingPathComponent("lens-figma-ca-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: authorityDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: authorityDirectory) }
    let authority = try CertificateAuthority(storageDirectory: authorityDirectory)
    let server = OnboardingCaptureServer(authority: authority)
    let coordinator = ProxyCoordinator(
      advertisedHostProvider: { _ in "192.168.1.8" },
      proxyServerFactory: { _, _, _, _, _ in server },
    )
    try await coordinator.startProxy()
    _ = try XCTUnwrap(
      coordinator.proxyListener.certificate,
      "The capture must not reach the person's Lens root CA.",
    )
    let account = AccountStore(client: .preview)
    let auth = withDependencies {
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSince1970: 1_790_000_000)
      $0.authAPIClient = .unavailable
      $0.googleSignInClient = .unavailable
      $0.authCredentialStore = AuthCredentialStoreClient(load: { nil }, save: { _ in }, delete: {
      })
      $0.authAccountCache = .noop
    } operation: {
      AuthSessionStore()
    }
    await auth.restore()
    var manifest = [[String: Any]]()

    for fixture in Self.fixtures {
      setenv("LENS_ONBOARDING_STEP", fixture.step, 1)
      setenv("LENS_DEVICE_DEMO", fixture.device, 1)
      setenv("LENS_GUIDE_PHASE", String(fixture.phase), 1)
      setenv("LENS_THEME_DEMO", fixture.theme, 1)
      let trusted = fixture.certificateTrusted
      let appState = AppState(
        persistence: .inMemory(),
        accountStore: account,
        canStartProxy: { false },
        coordinator: coordinator,
        systemProxyManager: SystemProxyManager(
          clientFactory: { throw AuthAPIError.configuration },
          ownershipStore: OnboardingCaptureOwnershipStore(),
          initialHelperStatus: .notInstalled,
          manualHelperPlistExists: { false },
        ),
        certificateTrustManager: CertificateTrustManager(statusChecker: { _ in trusted ? .installed : .notInstalled }),
      )
      let theme = ThemeManager()
      let stepNames: [String: OnboardingStep] = [
        "intro": .intro,
        "certificate": .certificate,
        "systemProxy": .systemProxy,
        "devicesSelect": .devicesSelect,
        "devicesGuide": .devicesGuide,
        "theme": .theme,
        "welcome": .welcome,
      ]
      let step = try XCTUnwrap(stepNames[fixture.step])
      let view = OnboardingFlow(appState: appState, route: OnboardingRoute(requiredStep: step), onComplete: {
      })
      .environment(appState)
      .environment(auth)
      .environment(account)
      .environment(theme)
      .environment(\.lensThemePalette, theme.palette)
      .environment(\.colorScheme, .light)
      .tint(theme.accentColor)
      let pixels = try await capture(
        view,
        named: fixture.name,
        in: directory,
        settlingFor: fixture.settle,
      )
      manifest.append([
        "file": fixture.name + ".png",
        "source": "OnboardingFlow",
        "step": fixture.step,
        "device": fixture.device,
        "guidePhase": fixture.phase,
        "certificateTrust": fixture.certificateTrusted ? "trusted" : "notInstalled",
        "width": 1040,
        "height": 660,
        "pixelWidth": pixels.width,
        "pixelHeight": pixels.height,
        "appearance": "light",
        "reduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
        "data": "isolated sample state",
        "state": fixture.name,
      ])
    }
    try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
      .write(to: directory.appendingPathComponent("manifest.json"))
    try await coordinator.stopProxy()
  }

  @MainActor
  private func capture(
    _ view: some View,
    named name: String,
    in directory: URL,
    settlingFor delay: Duration,
  ) async throws -> NSSize {
    let size = NSSize(width: 1040, height: 660)
    let hostingView = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    let window = FigmaOnboardingCaptureWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .aqua)
    window.backgroundColor = .clear
    window.isOpaque = false
    hostingView.appearance = window.appearance
    hostingView.frame = NSRect(origin: .zero, size: size)
    window.contentView = hostingView
    window.center()
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    try await Task.sleep(for: delay)
    hostingView.layoutSubtreeIfNeeded()
    XCTAssertEqual(hostingView.bounds.size, size)
    let destination = directory.appendingPathComponent(name + ".png")
    let pixelSize = try await FigmaWindowCapture.capture(window: window, to: destination)
    let data = try Data(contentsOf: destination)
    XCTAssertGreaterThan(data.count, 10000, "Expected a rendered production screen: \(name)")
    return pixelSize
  }

  private struct Fixture {
    let name: String
    let step: String
    var device = "iosPhysical"
    var phase = 0
    var theme = "empty"
    var certificateTrusted = false

    var settle: Duration {
      if step == "intro" {
        return .seconds(18)
      }
      let playsAndroidReplica = step == "devicesGuide" && device.hasPrefix("android") && phase < 3
      return playsAndroidReplica ? .milliseconds(2250) : .milliseconds(900)
    }
  }

  private static let fixtures: [Fixture] = [
    Fixture(name: "01-intro-settled", step: "intro"),
    Fixture(name: "05-certificate", step: "certificate"),
    Fixture(name: "05b-certificate-trusted", step: "certificate", certificateTrusted: true),
    Fixture(name: "06-system-proxy", step: "systemProxy"),
    Fixture(name: "07-device-ios-simulator", step: "devicesSelect", device: "iosSimulator"),
    Fixture(name: "08-device-ios-physical", step: "devicesSelect"),
    Fixture(name: "09-device-android-emulator", step: "devicesSelect", device: "androidEmulator"),
    Fixture(name: "10-device-android-physical", step: "devicesSelect", device: "androidPhysical"),
    Fixture(name: "11-iphone-proxy", step: "devicesGuide"),
    Fixture(name: "12-iphone-profile", step: "devicesGuide", phase: 1),
    Fixture(name: "13-iphone-trust", step: "devicesGuide", phase: 2),
    Fixture(name: "14-verification-preparing", step: "devicesGuide", phase: 3),
    Fixture(name: "15-simulator-guide", step: "devicesGuide", device: "iosSimulator"),
    Fixture(name: "16-android-emulator-guide", step: "devicesGuide", device: "androidEmulator"),
    Fixture(name: "16b-android-emulator-download", step: "devicesGuide", device: "androidEmulator", phase: 1),
    Fixture(name: "16c-android-emulator-install", step: "devicesGuide", device: "androidEmulator", phase: 2),
    Fixture(name: "16d-android-emulator-app", step: "devicesGuide", device: "androidEmulator", phase: 3),
    Fixture(name: "17-android-physical-guide", step: "devicesGuide", device: "androidPhysical"),
    Fixture(name: "17b-android-physical-download", step: "devicesGuide", device: "androidPhysical", phase: 1),
    Fixture(name: "17c-android-physical-install", step: "devicesGuide", device: "androidPhysical", phase: 2),
    Fixture(name: "17d-android-physical-app", step: "devicesGuide", device: "androidPhysical", phase: 3),
    Fixture(name: "18-theme-default", step: "theme"),
    Fixture(name: "19-theme-three-colors", step: "theme", theme: "trio"),
    Fixture(name: "20-welcome-card", step: "welcome"),
  ]
}

@MainActor
private final class FigmaOnboardingCaptureWindow: NSWindow {
  override var canBecomeKey: Bool {
    true
  }

  override var canBecomeMain: Bool {
    true
  }
}

@MainActor
private final class OnboardingCaptureServer: ProxyServerControlling {
  let boundEndpoint: ProxyEndpoint? = ProxyEndpoint(host: "0.0.0.0", port: 9090)
  let certificateStore: CertificateStore? = nil
  let certificateAuthority: CertificateAuthority?
  let certificateExporter: CertificateExporter? = nil

  init(authority: CertificateAuthority) {
    certificateAuthority = authority
  }

  func start() async throws {
  }

  func stop() async throws {
  }
}

private nonisolated struct OnboardingCaptureOwnershipStore: SystemProxyOwnershipStoring {
  func load() throws -> SystemProxyOwnershipRecord? {
    nil
  }

  func save(_: SystemProxyOwnershipRecord) throws {
  }

  func clear() throws {
  }
}
#endif
