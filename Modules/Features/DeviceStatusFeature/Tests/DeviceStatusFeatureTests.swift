import ComposableArchitecture
import DeviceStatusClient
import DeviceStatusFeature
import Foundation
import SetupClient
import Testing

@MainActor
struct DeviceStatusFeatureTests {
  private static let healthy: DeviceStatus = .init(
    isProxyRunning: true,
    helper: .installed,
    isSystemProxyEnabled: true,
    certificate: CertificateTrust(status: .installed),
    endpointAddress: "127.0.0.1:9090",
  )

  private static let devicesOnly: DeviceStatus = .init(
    isProxyRunning: true,
    helper: .installed,
    routesMacTraffic: false,
    certificate: CertificateTrust(status: .installed),
    endpointAddress: "127.0.0.1:9090",
  )

  @Test
  func `capturing only devices doesn't warn about this Mac's setup`() {
    var status = Self.healthy
    status.routesMacTraffic = false
    status.helper = .notInstalled
    status.isSystemProxyEnabled = false
    status.certificate.status = .notInstalled
    #expect(DeviceStatusCardState(status) == .healthy)

    status.certificate.status = .error("The keychain is locked.")
    #expect(DeviceStatusCardState(status) == .warning(.certificateError))
    status.certificate.status = .notInstalled
    status.isHTTPSInspectionEnabled = false
    #expect(DeviceStatusCardState(status) == .warning(.mitmDisabled))
    status.requiresSystemProxyRecovery = true
    #expect(DeviceStatusCardState(status) == .warning(.systemProxyRecoveryRequired))
  }

  @Test
  func `the most severe condition wins the card`() {
    #expect(DeviceStatusCardState(Self.healthy) == .healthy)
    #expect(DeviceStatusCardState(DeviceStatus()) == .stopped)

    var status = Self.healthy
    status.certificate.status = .notInstalled
    #expect(DeviceStatusCardState(status) == .warning(.certificateRequired))
    status.isSystemProxyEnabled = false
    #expect(DeviceStatusCardState(status) == .warning(.systemProxyDisabled))
    status.recording = DeviceStatus.Recording(requestCount: 3)
    #expect(DeviceStatusCardState(status) == .recording)
    status.isVPNActive = true
    #expect(DeviceStatusCardState(status) == .warning(.vpnDetected))
    status.isCapturePaused = true
    #expect(DeviceStatusCardState(status) == .paused)
    status.requiresSystemProxyRecovery = true
    #expect(DeviceStatusCardState(status) == .warning(.systemProxyRecoveryRequired))
    status.isStarting = true
    #expect(DeviceStatusCardState(status) == .starting)
  }

  @Test
  func `storage problems show while stopped and after everything else while running`() {
    var stopped = DeviceStatus(storage: .safeMode)
    #expect(DeviceStatusCardState(stopped) == .warning(.persistenceSafeMode))
    stopped.storage = .relaunchRequired
    #expect(DeviceStatusCardState(stopped) == .warning(.persistenceRelaunchRequired))

    var running = Self.healthy
    running.storage = .safeMode
    #expect(DeviceStatusCardState(running) == .warning(.persistenceSafeMode))
    running.isHTTPSInspectionEnabled = false
    #expect(DeviceStatusCardState(running) == .warning(.mitmDisabled))
  }

  @Test
  func `a simulator certificate only matters with Xcode`() {
    var status = Self.healthy
    status.simulatorCertificate = .notInstalled
    #expect(DeviceStatusCardState(status) == .healthy)
    status.isXcodeAvailable = true
    #expect(DeviceStatusCardState(status) == .warning(.simulatorCertMissing))
    status.simulatorCertificate = .error("simctl failed")
    #expect(DeviceStatusCardState(status) == .warning(.simulatorCertError))
  }

  @Test
  func `system proxy recovery warning is a retryable error`() {
    let warning = DeviceStatusCardState.Warning.systemProxyRecoveryRequired

    #expect(warning.isError)
    #expect(warning.title == "System Proxy Cleanup Required")
    #expect(warning.ctaTitle == "Retry Cleanup")
  }

  @Test
  func `starting or stopping the proxy checks the certificates again`() async {
    let refreshes = LockIsolated<[String]>([])
    var initial = DeviceStatusFeature.State()
    initial.status = DeviceStatus()
    let store = TestStore(initialState: initial) { DeviceStatusFeature() } withDependencies: {
      $0.deviceStatus.refreshCertificate = { refreshes.withValue { $0.append("certificate") } }
      $0.deviceStatus.refreshSimulators = { refreshes.withValue { $0.append("simulators") } }
    }

    await store.send(.statusChanged(Self.healthy)) { $0.status = Self.healthy }
    #expect(refreshes.value == ["certificate", "simulators"])
  }

  @Test
  func `a failed helper install explains itself`() async {
    struct RegistrationFailed: LocalizedError {
      var errorDescription: String? {
        "Lens couldn't register the helper."
      }
    }
    let store = TestStore(initialState: DeviceStatusFeature.State()) { DeviceStatusFeature() } withDependencies: {
      $0.deviceStatus.prepareHelper = { throw RegistrationFailed() }
    }

    await store.send(.warningActionTapped(.helperNotInstalled))
    await store.receive(\.actionFailed) { $0.actionError = "Lens couldn't register the helper." }
  }

  @Test
  func `the card's pause pauses the capture`() async {
    let paused = LockIsolated(0)
    let store = TestStore(initialState: DeviceStatusFeature.State()) { DeviceStatusFeature() } withDependencies: {
      $0.deviceStatus.pauseCapture = { paused.withValue { $0 += 1 } }
    }

    await store.send(.pauseCaptureButtonTapped)
    #expect(paused.value == 1)
  }

  @Test
  func `cleanup installs a missing helper before turning the system proxy off`() async {
    let disabled = LockIsolated(false)
    var initial = DeviceStatusFeature.State()
    initial.status = DeviceStatus(requiresSystemProxyRecovery: true, helper: .notInstalled)
    let store = TestStore(initialState: initial) { DeviceStatusFeature() } withDependencies: {
      $0.deviceStatus.prepareHelper = { .installed }
      $0.deviceStatus.disableSystemProxy = { disabled.setValue(true) }
    }

    await store.send(.warningActionTapped(.systemProxyRecoveryRequired))
    await store.finish()
    #expect(disabled.value)
  }

  @Test
  func `approving the helper opens Login Items, also from cleanup`() async {
    let opened = LockIsolated(0)
    var initial = DeviceStatusFeature.State()
    initial.status = DeviceStatus(requiresSystemProxyRecovery: true, helper: .requiresApproval)
    let store = TestStore(initialState: initial) { DeviceStatusFeature() } withDependencies: {
      $0.deviceStatus.openLoginItems = { opened.withValue { $0 += 1 } }
    }

    await store.send(.warningActionTapped(.helperRequiresApproval))
    await store.send(.warningActionTapped(.systemProxyRecoveryRequired))
    await store.finish()
    #expect(opened.value == 2)
  }

  @Test
  func `the system proxy needs a listener first`() async {
    var initial = DeviceStatusFeature.State()
    initial.status = DeviceStatus(isProxyRunning: true)
    let store = TestStore(initialState: initial) { DeviceStatusFeature() }

    await store.send(.warningActionTapped(.systemProxyDisabled))
    await store.receive(\.actionFailed) {
      $0.actionError = "The proxy listener is unavailable. Restart the proxy and try again."
    }
  }

  @Test
  func `the switch shows the saved choice, and the one being applied`() {
    var state = DeviceStatusFeature.State()
    #expect(!state.routesMacTraffic)
    state.status = Self.healthy
    #expect(state.routesMacTraffic)
    state.pendingRoute = false
    #expect(!state.routesMacTraffic)
  }

  @Test
  func `turning the switch on routes this Mac and shows progress meanwhile`() async {
    let applied = LockIsolated<[Bool]>([])
    var initial = DeviceStatusFeature.State()
    initial.status = Self.devicesOnly
    let store = TestStore(initialState: initial) { DeviceStatusFeature() } withDependencies: {
      $0.deviceStatus.setRoutesMacTraffic = { routes in
        applied.withValue { $0.append(routes) }
        return nil
      }
    }

    await store.send(.routesMacTrafficToggled(true)) { $0.pendingRoute = true }
    await store.receive(\.routingFinished) {
      $0.pendingRoute = nil
      $0.status?.routesMacTraffic = true
    }
    #expect(applied.value == [true])
  }

  @Test
  func `turning the switch on doesn't warn that the system proxy is off meanwhile`() {
    var applying = Self.devicesOnly
    applying.routesMacTraffic = true
    var state = DeviceStatusFeature.State()
    state.status = applying
    #expect(state.card == .warning(.systemProxyDisabled))

    state.pendingRoute = true
    #expect(state.card == .healthy)

    state.status?.requiresSystemProxyRecovery = true
    #expect(state.card == .warning(.systemProxyRecoveryRequired))
  }

  @Test
  func `the switch ignores a second flip while one is applied, and a flip to what it is`() async {
    var initial = DeviceStatusFeature.State()
    initial.status = Self.devicesOnly
    initial.pendingRoute = true
    let store = TestStore(initialState: initial) { DeviceStatusFeature() }

    await store.send(.routesMacTrafficToggled(false))
    await store.send(.routingFinished(requested: true, previous: false, error: nil)) {
      $0.pendingRoute = nil
      $0.status?.routesMacTraffic = true
    }
    await store.send(.routesMacTrafficToggled(true))
  }

  @Test
  func `turning it on that fails goes back to off and says why`() async {
    let saved = LockIsolated<[Bool]>([])
    var initial = DeviceStatusFeature.State()
    initial.status = Self.devicesOnly
    let store = TestStore(initialState: initial) { DeviceStatusFeature() } withDependencies: {
      $0.deviceStatus.setRoutesMacTraffic = { _ in "The helper didn't answer." }
      $0.deviceStatus.saveRoutesMacTraffic = { routes in saved.withValue { $0.append(routes) } }
    }

    await store.send(.routesMacTrafficToggled(true)) { $0.pendingRoute = true }
    await store.receive(\.routingFinished) {
      $0.pendingRoute = nil
      $0.routingError = "The helper didn't answer."
    }
    #expect(saved.value == [false])
  }

  @Test
  func `a change that fails puts the switch back before the saved choice follows`() async {
    let saved = LockIsolated<[Bool]>([])
    var applying = Self.devicesOnly
    applying.routesMacTraffic = true
    var initial = DeviceStatusFeature.State()
    initial.status = applying
    initial.pendingRoute = true
    let store = TestStore(initialState: initial) { DeviceStatusFeature() } withDependencies: {
      $0.deviceStatus.saveRoutesMacTraffic = { routes in saved.withValue { $0.append(routes) } }
    }

    await store.send(.routingFinished(requested: true, previous: false, error: "The helper didn't answer.")) {
      $0.pendingRoute = nil
      $0.routingError = "The helper didn't answer."
      $0.status?.routesMacTraffic = false
    }
    await store.finish()
    #expect(saved.value == [false])
    #expect(store.state.card == .healthy)
  }

  @Test(arguments: [HelperState.Registration.notInstalled, .requiresApproval])
  func `turning it on without the helper keeps the choice, so the card asks for the helper`(
    helper: HelperState.Registration
  ) async {
    var status = Self.devicesOnly
    status.helper = helper
    var initial = DeviceStatusFeature.State()
    initial.status = status
    let store = TestStore(initialState: initial) { DeviceStatusFeature() } withDependencies: {
      $0.deviceStatus.setRoutesMacTraffic = { _ in "The helper isn't installed." }
    }

    await store.send(.routesMacTrafficToggled(true)) { $0.pendingRoute = true }
    await store.receive(\.routingFinished) {
      $0.pendingRoute = nil
      $0.status?.routesMacTraffic = true
    }

    status.routesMacTraffic = true
    #expect(store.state.card == DeviceStatusCardState(status))
    #expect(
      DeviceStatusCardState(status)
        == .warning(helper == .notInstalled ? .helperNotInstalled : .helperRequiresApproval)
    )
  }

  @Test
  func `turning it off that fails stays off and says why`() async {
    var initial = DeviceStatusFeature.State()
    initial.status = Self.healthy
    let store = TestStore(initialState: initial) { DeviceStatusFeature() } withDependencies: {
      $0.deviceStatus.setRoutesMacTraffic = { _ in "The helper didn't answer." }
    }

    await store.send(.routesMacTrafficToggled(false)) { $0.pendingRoute = false }
    await store.receive(\.routingFinished) {
      $0.pendingRoute = nil
      $0.status?.routesMacTraffic = false
      $0.routingError = "The helper didn't answer."
    }
  }

  @Test
  func `while stopped a flip only saves the choice, with nothing in progress to show`() async {
    let applied = LockIsolated<[Bool]>([])
    var status = Self.healthy
    status.isProxyRunning = false
    status.isSystemProxyEnabled = false
    var initial = DeviceStatusFeature.State()
    initial.status = status
    let store = TestStore(initialState: initial) { DeviceStatusFeature() } withDependencies: {
      $0.deviceStatus.setRoutesMacTraffic = { routes in
        applied.withValue { $0.append(routes) }
        return nil
      }
    }

    await store.send(.routesMacTrafficToggled(false)) { $0.status?.routesMacTraffic = false }
    await store.receive(\.routingFinished)
    #expect(applied.value == [false])
  }
}
