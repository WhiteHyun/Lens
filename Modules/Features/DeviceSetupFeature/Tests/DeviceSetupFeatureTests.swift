import ComposableArchitecture
import DeviceSetupFeature
import Foundation
import LensFoundation
import ProxyEngine
import SetupClient
import Testing

@MainActor
struct DeviceSetupFeatureTests {
  private static let endpoint: ProxyEndpoint = .init(host: "192.168.0.20", port: 9090)

  private static let readyInputs = SetupReadiness.Inputs(
    isProxyRunning: true,
    isHTTPSInspectionEnabled: true,
    boundEndpoint: ProxyEndpoint(host: "0.0.0.0", port: 9090),
    effectiveEndpoint: endpoint,
    activeCertificateIdentity: "fingerprint",
    certificateState: .installed,
  )

  private static let deviceKinds: [SetupReadiness.Requirement.Kind] = [
    .deviceProxy,
    .deviceCertificateDownload,
    .deviceProfile,
    .deviceCertificateTrust,
  ]

  @Test
  func `next says that the step was done`() async {
    var initial = DeviceSetup.State()
    initial.inputs = Self.readyInputs
    let store = TestStore(initialState: initial) { DeviceSetup() }

    await store.send(.nextButtonTapped) {
      $0.step = .download
      $0.confirmation.confirm(.deviceProxy, endpoint: Self.endpoint, certificateIdentity: "fingerprint")
    }
    #expect(store.state.isDone(.proxy))
    #expect(!store.state.isDone(.download))

    await store.send(.backButtonTapped) { $0.step = .proxy }
    #expect(store.state.isDone(.proxy))
    #expect(!store.state.isDone(.download))

    await store.send(.nextButtonTapped) { $0.step = .download }
    #expect(store.state.isDone(.proxy))
  }

  @Test
  func `a step's name goes to it, and on to Verify in one press`() async {
    var initial = DeviceSetup.State()
    initial.inputs = Self.readyInputs
    let store = TestStore(initialState: initial) { DeviceSetup() }

    await store.send(.stepTapped(.verify)) {
      $0.step = .verify
      for kind in Self.deviceKinds {
        $0.confirmation.confirm(kind, endpoint: Self.endpoint, certificateIdentity: "fingerprint")
      }
      $0.firstCapture = FirstCapture.State(readiness: $0.readiness)
    }
    #expect(store.state.readiness.isReady)
    #expect(store.state.outdatedStep == nil)

    await store.send(.stepTapped(.install)) {
      $0.step = .install
      $0.firstCapture = nil
    }
  }

  @Test
  func `only what this Mac lacks keeps a step from going on`() async {
    var stopped = Self.readyInputs
    stopped.isProxyRunning = false
    var initial = DeviceSetup.State()
    initial.inputs = stopped
    initial.step = .download
    let store = TestStore(initialState: initial) { DeviceSetup() }
    #expect(store.state.blockingRequirement?.kind == .listener)

    await store.send(.nextButtonTapped)
    await store.send(.stepTapped(.verify))
    await store.send(.stepTapped(.proxy)) { $0.step = .proxy }

    await store.send(.inputsChanged(Self.readyInputs)) { $0.inputs = Self.readyInputs }
    #expect(store.state.canAdvance)
  }

  @Test
  func `a new address or certificate leads back to the step to do again`() async {
    var initial = DeviceSetup.State()
    initial.inputs = Self.readyInputs
    let store = TestStore(initialState: initial) { DeviceSetup() }
    store.exhaustivity = .off
    await store.send(.stepTapped(.verify))

    var moved = Self.readyInputs
    moved.effectiveEndpoint = ProxyEndpoint(host: "10.0.0.7", port: 9090)
    await store.send(.inputsChanged(moved)) { $0.firstCapture = nil }
    #expect(store.state.outdatedStep == .proxy)
    #expect(store.state.canAdvance)

    await store.send(.stepTapped(.proxy))
    await store.send(.stepTapped(.verify))
    #expect(store.state.outdatedStep == nil)
    #expect(store.state.firstCapture != nil)

    var rotated = moved
    rotated.activeCertificateIdentity = "new fingerprint"
    await store.send(.inputsChanged(rotated)) { $0.firstCapture = nil }
    #expect(store.state.outdatedStep == .download)
  }

  @Test
  func `choosing another device starts its setup over`() async {
    var initial = DeviceSetup.State()
    initial.inputs = Self.readyInputs
    initial.endpoint = Self.endpoint
    initial.step = .download
    initial.confirmation.confirm(.deviceProxy, endpoint: Self.endpoint, certificateIdentity: "fingerprint")
    let store = TestStore(initialState: initial) { DeviceSetup() }

    await store.send(.deviceSelected(.androidEmulator)) {
      $0.device = .androidEmulator
      $0.step = .proxy
      $0.confirmation = SetupReadiness.DeviceConfirmation()
    }
    #expect(store.state.deviceEndpoint == ProxyEndpoint(host: "10.0.2.2", port: 9090))
    #expect(!store.state.isDone(.proxy))

    await store.send(.deviceSelected(.androidEmulator))
    await store.send(.deviceSelected(.androidPhone)) { $0.device = .androidPhone }
    #expect(store.state.deviceEndpoint == Self.endpoint)
    #expect(store.state.readiness.target == .androidPhysicalDevice)
  }

  @Test
  func `the last step checks the first capture once setup is ready`() async {
    var initial = DeviceSetup.State()
    initial.inputs = Self.readyInputs
    initial.step = .trust
    for kind in Self.deviceKinds {
      initial.confirmation.confirm(kind, endpoint: Self.endpoint, certificateIdentity: "fingerprint")
    }
    #expect(initial.readiness.isReady)
    let store = TestStore(initialState: initial) { DeviceSetup() }

    await store.send(.nextButtonTapped) {
      $0.step = .verify
      $0.firstCapture = FirstCapture.State(readiness: initial.readiness)
    }

    var stopped = Self.readyInputs
    stopped.isProxyRunning = false
    await store.send(.inputsChanged(stopped)) {
      $0.inputs = stopped
      $0.firstCapture = nil
    }
    #expect(store.state.blockingRequirement != nil)
  }

  @Test
  func `a failed recovery step explains itself`() async {
    let refreshes = LockIsolated(0)
    let store = TestStore(initialState: DeviceSetup.State()) { DeviceSetup() } withDependencies: {
      $0.setup.recover = { _ in "Port 9090 is in use." }
      $0.setup.refreshReadiness = { refreshes.withValue { $0 += 1 } }
    }

    await store.send(.recoveryButtonTapped(.startProxy)) { $0.isRecovering = true }
    await store.receive(\.recoveryFinished) {
      $0.isRecovering = false
      $0.readinessError = "Port 9090 is in use."
    }
    #expect(refreshes.value == 1)
  }

  @Test
  func `the first capture check follows the verifier`() async {
    let readiness = SetupReadiness.evaluate(
      target: .mac,
      inputs: Self.readyInputs,
      confirmation: .init(),
    )
    let context = FirstCaptureVerification.Context(
      target: .mac,
      endpoint: Self.endpoint,
      proxyLifecycleGeneration: 1,
    )
    let store = TestStore(initialState: FirstCapture.State(readiness: readiness)) { FirstCapture() } withDependencies: {
      $0.setup.prepareFirstCapture = { _ in context }
      $0.setup.firstCaptureVerifications = { AsyncStream { $0.finish() } }
    }

    await store.send(.task)
    await store.receive(\.contextPrepared) { $0.context = context }
    #expect(store.state.display == .preparing)
  }

  @Test
  func `an untrusted certificate is fixed where Lens can fix it`() {
    let mac = FirstCapture.State(
      readiness: SetupReadiness.evaluate(target: .mac, inputs: Self.readyInputs, confirmation: .init())
    )
    let phone = FirstCapture.State(
      readiness: SetupReadiness.evaluate(target: .iOSPhysicalDevice, inputs: Self.readyInputs, confirmation: .init())
    )
    #expect(mac.recoveryAction(for: .certificateUntrusted) == .installCertificate)
    #expect(phone.recoveryAction(for: .certificateUntrusted) == nil)
  }
}
