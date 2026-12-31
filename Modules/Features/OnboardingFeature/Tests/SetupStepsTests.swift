import AppKit
import ComposableArchitecture
import DeviceSetupFeature
import Foundation
import LensFoundation
import OnboardingFeature
import ProxyConfigClient
import ProxyEngine
import SetupClient
import SwiftUI
import Testing

@MainActor
struct CertificateStepTests {
  @Test
  func `the step prepares the certificate and follows its trust`() async {
    let store = TestStore(initialState: CertificateStep.State()) { CertificateStep() } withDependencies: {
      $0.setup.prepareCertificate = { .ready(fingerprint: "4A7F2C9EB10D6C33F28E51C3") }
      $0.setup.certificateTrusts = { AsyncStream { $0.yield(CertificateTrust(status: .notInstalled)); $0.finish() } }
    }
    store.exhaustivity = .off

    await store.send(.task)
    await store.skipReceivedActions()
    #expect(store.state.fingerprint == "4A7F2C9EB10D6C33F28E51C3")
    #expect(store.state.trust.status == .notInstalled)
    #expect(!store.state.isTrusted)
  }

  @Test
  func `a certificate that won't load explains how to recover`() async {
    let store = TestStore(initialState: CertificateStep.State()) { CertificateStep() }

    await store.send(.prepared(.failed("The stored CA is corrupt. Remove it and reopen setup."))) {
      $0.loadError = "The stored CA is corrupt. Remove it and reopen setup."
      $0.showsProblem = true
    }
  }

  @Test
  func `installing waits for the certificate and shows a refused trust`() async {
    let store = TestStore(initialState: CertificateStep.State()) { CertificateStep() } withDependencies: {
      $0.setup.trustCertificate = { "The user canceled the trust change." }
    }

    await store.send(.installButtonTapped)
    await store.send(.prepared(.ready(fingerprint: "4A7F2C9EB10D6C33F28E51C3"))) {
      $0.fingerprint = "4A7F2C9EB10D6C33F28E51C3"
    }
    await store.send(.installButtonTapped) { $0.isInstalling = true }
    await store.receive(\.installFinished) {
      $0.isInstalling = false
      $0.installError = "The user canceled the trust change."
      $0.showsProblem = true
    }
    await store.send(.binding(.set(\.showsProblem, false))) { $0.showsProblem = false }
  }
}

@MainActor
struct SystemProxyStepTests {
  @Test
  func `the step starts the listener, then checks the trust`() async {
    let refreshes = LockIsolated(0)
    let store = TestStore(initialState: SystemProxyStep.State()) { SystemProxyStep() } withDependencies: {
      $0.setup.startListener = { nil }
      $0.setup.refreshCertificateTrust = { refreshes.withValue { $0 += 1 } }
      $0.setup.systemProxyRoutes = {
        AsyncStream { $0.yield(SystemProxyRoute(isListening: true, network: .wifi)); $0.finish() }
      }
      $0.setup.certificateTrusts = { AsyncStream { $0.yield(CertificateTrust(status: .installed)); $0.finish() } }
      $0.proxyConfig.advertisedEndpoints = {
        AsyncStream { $0.yield(ProxyEndpoint(host: "192.168.0.2", port: 9090)); $0.finish() }
      }
    }
    store.exhaustivity = .off

    await store.send(.task) { $0.isBusy = true }
    await store.skipReceivedActions()
    await store.finish()
    #expect(!store.state.isBusy)
    #expect(store.state.route == SystemProxyRoute(isListening: true, network: .wifi))
    #expect(store.state.isCertificateTrusted)
    #expect(store.state.endpoint == ProxyEndpoint(host: "192.168.0.2", port: 9090))
    #expect(refreshes.value == 1)
  }

  @Test
  func `a listener that won't start keeps its error for the window`() async {
    let store = TestStore(initialState: SystemProxyStep.State()) { SystemProxyStep() } withDependencies: {
      $0.setup.refreshCertificateTrust = {
      }
    }

    await store.send(.listenerStarted(error: "Port 9090 is in use.")) { $0.startError = "Port 9090 is in use." }
    await store.send(.binding(.set(\.startError, nil))) { $0.startError = nil }
  }

  @Test
  func `the switch flips the system proxy, but not while busy`() async {
    let requests = LockIsolated<[Bool]>([])
    var busy = SystemProxyStep.State()
    busy.isBusy = true
    let store = TestStore(initialState: busy) { SystemProxyStep() } withDependencies: {
      $0.setup.setSystemProxy = { enabled in
        requests.withValue { $0.append(enabled) }
        return nil
      }
      $0.setup.refreshCertificateTrust = {
      }
    }

    await store.send(.toggleTapped)
    await store.send(.listenerStarted(error: nil)) { $0.isBusy = false }
    await store.send(.toggleTapped) { $0.isBusy = true }
    await store.receive(\.systemProxyFinished) { $0.isBusy = false }
    await store.send(.routeChanged(SystemProxyRoute(isListening: true, isSystemProxyEnabled: true))) {
      $0.route = SystemProxyRoute(isListening: true, isSystemProxyEnabled: true)
    }
    await store.send(.toggleTapped) { $0.isBusy = true }
    await store.receive(\.systemProxyFinished) { $0.isBusy = false }
    #expect(requests.value == [true, false])
  }
}

@MainActor
struct SetupActivatingClickTests {
  private static let endpoint: ProxyEndpoint = .init(host: "127.0.0.1", port: 9090)

  private static let inputs = SetupReadiness.Inputs(
    isProxyRunning: true,
    isHTTPSInspectionEnabled: true,
    boundEndpoint: endpoint,
    effectiveEndpoint: endpoint,
    activeCertificateIdentity: "fingerprint",
    certificateState: .installed,
    helperState: .installed,
  )

  @Test
  func `installing the certificate waits for a click of its own`() async throws {
    let page = try await SetupPage(OnboardingFeature.State(step: .certificate))
    try expectNoDifference(page.takesActivatingClick("Install & Trust"), [false])
  }

  @Test
  func `the system proxy waits, by its switch and by the button beside it`() async throws {
    var state = OnboardingFeature.State(step: .systemProxy)
    state.readinessInputs = Self.inputs
    let page = try await SetupPage(state)
    try expectNoDifference(page.takesActivatingClick("Enable System Proxy"), [false, false])
    try expectNoDifference(page.takesActivatingClick("Only capture my devices"), [false])
    try expectNoDifference(page.takesActivatingClick("Back"), [true])
  }

  @Test
  func `starting the proxy waits, under the guide and in the first capture`() async throws {
    var state = OnboardingFeature.State(step: .devicesGuide)
    state.guidePhase = state.guidePhaseCount - 1
    state.readinessInputs = Self.inputs
    state.readinessInputs.isProxyRunning = false
    let context = FirstCaptureVerification.Context(
      target: .iOSPhysicalDevice,
      endpoint: Self.endpoint,
      proxyLifecycleGeneration: 1,
    )
    var firstCapture = try FirstCapture.State(readiness: #require(state.readiness))
    firstCapture.context = context
    firstCapture.verification.start(context: context, probe: FirstCaptureProbe(), at: .now)
    firstCapture.verification.fail(.listenerStopped)
    state.firstCapture = firstCapture
    let page = try await SetupPage(state)
    try expectNoDifference(page.takesActivatingClick("Start Proxy"), [false, false])
  }
}

@MainActor
private final class SetupPage {
  private let window: NSWindow
  private let host: NSView

  init(_ state: OnboardingFeature.State) async throws {
    _ = NSApplication.shared
    let context = state.firstCapture?.context
    let store = Store(initialState: state) { OnboardingFeature() } withDependencies: {
      $0.proxyConfig.advertisedEndpoints = { AsyncStream { $0.finish() } }
      $0.setup.certificateTrusts = { AsyncStream { $0.finish() } }
      $0.setup.firstCaptureVerifications = { AsyncStream { $0.finish() } }
      $0.setup.prepareCertificate = { .ready(fingerprint: "4A7F2C9EB10D6C33F28E51C3") }
      $0.setup.prepareFirstCapture = { _ in context }
      $0.setup.readinessInputs = { AsyncStream { $0.finish() } }
      $0.setup.refreshCertificateTrust = {
      }
      $0.setup.refreshReadiness = {
      }
      $0.setup.startListener = { nil }
      $0.setup.systemProxyRoutes = { AsyncStream { $0.finish() } }
    }
    let size = CGSize(width: 1040, height: 660)
    host = NSHostingView(
      rootView: TicketStepsView(store: store) {
      } onComplete: {
      } theme: {
        EmptyView()
      }
      .frame(width: size.width, height: size.height)
    )
    window = NSWindow(
      contentRect: CGRect(origin: CGPoint(x: -20000, y: -30000), size: size),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    for step in 0 ..< 100 where step < 10 || store.systemProxy.isBusy {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  isolated deinit {
    window.close()
  }

  func takesActivatingClick(_ label: String) throws -> [Bool] {
    try buttons(label, in: host).map { button in
      let frame = try window.convertFromScreen(#require(button.accessibilityFrame?()))
      let place = CGPoint(x: frame.midX, y: frame.midY)
      let click = try #require(NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: place,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1,
      ))
      let hit = try #require(host.superview?.hitTest(place))
      return hit.acceptsFirstMouse(for: click)
    }
  }

  private func buttons(_ label: String, in element: AnyObject) -> [AnyObject] {
    let children = (element.accessibilityChildren?() ?? nil) ?? []
    let found = children.flatMap { buttons(label, in: $0 as AnyObject) }
    let isButton = element.accessibilityRole?() == .button && (element.accessibilityLabel?() ?? nil) == label
    return isButton ? [element] + found : found
  }
}
