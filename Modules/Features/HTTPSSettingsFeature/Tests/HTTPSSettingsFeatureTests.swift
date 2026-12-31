import ComposableArchitecture
import DeviceSetupFeature
import Foundation
import HTTPSSettingsFeature
import ProxyConfigClient
import ProxyEngine
import SettingsUI
import SetupClient
import Testing

@MainActor
struct HTTPSSettingsFeatureTests {
  @Test
  func `HTTPS follows certificates without subscribing to device addresses`() async {
    var saved = ProxyConfiguration()
    saved.mitmEnabled = false
    let trust = CertificateTrust(status: .installed)
    let simulator = SimulatorTrust(isXcodeAvailable: true, status: .noBootedDevice)
    let refreshes = LockIsolated(0)
    let store = TestStore(initialState: HTTPSSettingsFeature.State()) { HTTPSSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { saved }
      $0.setup.certificateTrusts = { AsyncStream { $0.yield(trust); $0.finish() } }
      $0.setup.simulatorTrusts = { AsyncStream { $0.yield(simulator); $0.finish() } }
      $0.setup.refreshCertificateTrust = { refreshes.withValue { $0 += 1 } }
      $0.setup.refreshSimulators = { refreshes.withValue { $0 += 1 } }
    }
    store.exhaustivity = .off

    await store.send(.task)
    await store.skipReceivedActions()
    #expect(!store.state.mitmEnabled)
    #expect(store.state.certificate == trust)
    #expect(store.state.simulator == simulator)
    #expect(store.state.endpoint == nil)
    #expect(refreshes.value == 2)
  }

  @Test
  func `device connections follow the advertised endpoint`() async {
    let endpoint = ProxyEndpoint(host: "192.168.0.2", port: 9090)
    let store = TestStore(initialState: HTTPSSettingsFeature.State()) { HTTPSSettingsFeature() } withDependencies: {
      $0.proxyConfig.advertisedEndpoints = { AsyncStream { $0.yield(endpoint); $0.finish() } }
    }
    await store.send(.devicesTask)
    await store.receive(\.endpointChanged) { $0.endpoint = endpoint }
  }

  @Test
  func `each device opens its own guide at the proxy step even when stopped`() async {
    let store = TestStore(initialState: HTTPSSettingsFeature.State()) { HTTPSSettingsFeature() }
    await store.send(.setUpDeviceButtonTapped(.androidEmulator)) {
      $0.deviceSetup = .init()
      $0.deviceSetup?.device = .androidEmulator
    }
    await store.send(.deviceSetup(.dismiss)) { $0.deviceSetup = nil }
    await store.send(.setUpDeviceButtonTapped(.androidPhone)) {
      $0.deviceSetup = .init()
      $0.deviceSetup?.device = .androidPhone
    }
    await store.send(.deviceSetup(.dismiss)) { $0.deviceSetup = nil }
    await store.send(.setUpDeviceButtonTapped(.iPhone)) { $0.deviceSetup = .init() }
  }

  @Test
  func `turning off inspection saves it and checks the trust again`() async {
    let saves = LockIsolated<[ProxyConfiguration]>([])
    let refreshes = LockIsolated(0)
    var saved = ProxyConfiguration()
    saved.port = 9091
    var initial = HTTPSSettingsFeature.State()
    initial.failure = .init("The keychain is locked.", in: .macCertificate)
    let store = TestStore(initialState: initial) { HTTPSSettingsFeature() } withDependencies: {
      $0.proxyConfig.load = { saved }
      $0.proxyConfig.save = { configuration in saves.withValue { $0.append(configuration) } }
      $0.setup.refreshCertificateTrust = { refreshes.withValue { $0 += 1 } }
    }

    await store.send(.binding(.set(\.mitmEnabled, false))) {
      $0.mitmEnabled = false
      $0.failure = nil
    }
    await store.finish()
    #expect(saves.value.map(\.mitmEnabled) == [false])
    #expect(saves.value.map(\.port) == [9091])
    #expect(refreshes.value == 1)
  }

  @Test
  func `loading the setting doesn't save it back`() async {
    let store = TestStore(initialState: HTTPSSettingsFeature.State()) { HTTPSSettingsFeature() }

    await store.send(.mitmEnabledLoaded(false)) { $0.mitmEnabled = false }
  }

  @Test
  func `a certificate action says why it failed where it was pressed`() async {
    let notRunning = "Proxy is not running. Start the proxy to manage certificates."
    let store = TestStore(initialState: HTTPSSettingsFeature.State()) { HTTPSSettingsFeature() } withDependencies: {
      $0.setup.trustCertificate = { notRunning }
      $0.setup.installSimulatorCertificate = { "No simulator is booted." }
    }

    await store.send(.trustCertificateButtonTapped)
    await store.receive(\.operationFailed) { $0.failure = .init(notRunning, in: .macCertificate) }
    await store.send(.installSimulatorCertificateButtonTapped) { $0.failure = nil }
    await store.receive(\.operationFailed) {
      $0.failure = .init("No simulator is booted.", in: .simulatorCertificate)
    }
  }

  @Test
  func `checking again takes an old failure away and is done when the check is`() async {
    var initial = HTTPSSettingsFeature.State()
    initial.failure = .init("No simulator is booted.", in: .simulatorCertificate)
    let checks = LockIsolated(0)
    let store = TestStore(initialState: initial) { HTTPSSettingsFeature() } withDependencies: {
      $0.setup.refreshCertificateTrust = { checks.withValue { $0 += 1 } }
      $0.setup.refreshSimulators = { checks.withValue { $0 += 1 } }
      $0.setup.simulatorTrusts = { AsyncStream { $0.finish() } }
    }

    await store.send(.checkStatusButtonTapped) { $0.failure = nil }.finish()
    #expect(checks.value == 1)
    await store.send(.refreshSimulatorsButtonTapped).finish()
    #expect(checks.value == 2)
  }

  @Test
  func `a failure is over once everything is looked up again`() async {
    var initial = HTTPSSettingsFeature.State()
    initial.failure = .init("The keychain is locked.", in: .macCertificate)

    for action in [HTTPSSettingsFeature.Action.task, .proxyStatusChanged] {
      let store = TestStore(initialState: initial) { HTTPSSettingsFeature() } withDependencies: {
        $0.proxyConfig.load = { ProxyConfiguration() }
        $0.setup.certificateTrusts = { AsyncStream { $0.finish() } }
        $0.setup.simulatorTrusts = { AsyncStream { $0.finish() } }
        $0.setup.refreshCertificateTrust = {
        }
        $0.setup.refreshSimulators = {
        }
      }
      store.exhaustivity = .off(showSkippedAssertions: false)
      await store.send(action) { $0.failure = nil }
      await store.finish()
    }
  }

  @Test
  func `Refresh is done when its result is known`() async {
    let failed = SimulatorTrust(isXcodeAvailable: true, status: .error("Failed to list simulators."))
    let current = LockIsolated(SimulatorTrust(isXcodeAvailable: true, status: .notInstalled))
    let store = TestStore(initialState: HTTPSSettingsFeature.State()) { HTTPSSettingsFeature() } withDependencies: {
      $0.setup.refreshSimulators = { current.setValue(failed) }
      $0.setup.simulatorTrusts = { AsyncStream { $0.yield(current.value) } }
    }

    await store.send(.refreshSimulatorsButtonTapped)
    await store.receive(\.simulatorTrustChanged) { $0.simulator = failed }
    await store.finish()
  }

  @Test
  func `a question about the certificate doesn't hold up the simulators`() async {
    let answer = AsyncStream.makeStream(of: Void.self)
    let simulators = AsyncStream.makeStream(of: Void.self)
    let store = TestStore(initialState: HTTPSSettingsFeature.State()) { HTTPSSettingsFeature() } withDependencies: {
      $0.setup.refreshCertificateTrust = {
        for await _ in answer.stream {
        }
      }
      $0.setup.refreshSimulators = { simulators.continuation.finish() }
    }

    await store.send(.proxyStatusChanged)
    for await _ in simulators.stream {
    }
    answer.continuation.finish()
    await store.finish()
  }

  @Test
  func `export hands over the certificate and confirms for a moment`() async {
    let clock = TestClock()
    let store = TestStore(initialState: HTTPSSettingsFeature.State()) { HTTPSSettingsFeature() } withDependencies: {
      $0.setup.certificatePEM = { "-----BEGIN CERTIFICATE-----" }
      $0.continuousClock = clock
    }

    await store.send(.exportButtonTapped)
    await store.receive(\.exportReady) { $0.exportedPEM = "-----BEGIN CERTIFICATE-----" }
    await store.send(.exportFinished(error: nil)) {
      $0.exportedPEM = nil
      $0.showsExportSuccess = true
    }
    await clock.advance(by: .seconds(3))
    await store.receive(\.exportSuccessExpired) { $0.showsExportSuccess = false }
  }

  @Test
  func `export without a certificate says why`() async {
    struct NotRunning: LocalizedError {
      var errorDescription: String? {
        "The proxy is not running."
      }
    }
    let store = TestStore(initialState: HTTPSSettingsFeature.State()) { HTTPSSettingsFeature() } withDependencies: {
      $0.setup.certificatePEM = { throw NotRunning() }
    }

    await store.send(.exportButtonTapped)
    await store.receive(\.operationFailed) {
      $0.failure = .init("Failed to export certificate: The proxy is not running.", in: .exportCertificate)
    }
  }

  @Test
  func `rotation asks first and reports a failure`() async {
    let done = AsyncStream<Void>.makeStream()
    let store = TestStore(initialState: HTTPSSettingsFeature.State()) { HTTPSSettingsFeature() } withDependencies: {
      $0.setup.rotateCertificateAuthority = {
        for await _ in done.stream {
        }
        return "The keychain is locked."
      }
    }

    await store.send(.rotateButtonTapped) { $0.confirmsRotation = true }
    await store.send(.rotationConfirmed) {
      $0.confirmsRotation = false
      $0.isRotating = true
    }
    await store.send(.rotateButtonTapped)
    done.continuation.finish()
    await store.receive(\.rotationFinished) {
      $0.isRotating = false
      $0.rotationError = "The keychain is locked."
    }
    await store.send(.rotationErrorDismissed) { $0.rotationError = nil }
  }
}
