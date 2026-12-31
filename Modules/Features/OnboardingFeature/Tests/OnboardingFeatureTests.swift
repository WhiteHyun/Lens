import ComposableArchitecture
import DeviceSetupFeature
import LensFoundation
import OnboardingFeature
import OnboardingIntroUI
import ProxyEngine
import SetupClient
import Testing

@MainActor
struct OnboardingFeatureTests {
  private static let endpoint: ProxyEndpoint = .init(host: "192.168.0.12", port: 8080)

  private static let readyInputs = SetupReadiness.Inputs(
    isProxyRunning: true,
    isHTTPSInspectionEnabled: true,
    boundEndpoint: ProxyEndpoint(host: "0.0.0.0", port: 8080),
    effectiveEndpoint: endpoint,
    activeCertificateIdentity: "lens-ca",
  )

  @Test
  func `Next moves forward through the ticket steps and stops at Welcome`() async {
    var initial = OnboardingFeature.State(step: .certificate)
    initial.readinessInputs = Self.readyInputs
    let store = TestStore(initialState: initial) { OnboardingFeature() } withDependencies: {
      $0.setup.refreshReadiness = {
      }
    }
    func confirm(_ kinds: SetupReadiness.Requirement.Kind..., in state: inout OnboardingFeature.State) {
      for kind in kinds {
        state.deviceConfirmation.confirm(kind, endpoint: Self.endpoint, certificateIdentity: "lens-ca")
      }
    }

    await store.send(.nextButtonTapped) { $0.step = .systemProxy }
    await store.send(.nextButtonTapped) { $0.step = .devicesSelect }
    await store.send(.nextButtonTapped) { $0.step = .devicesGuide }
    await store.send(.nextButtonTapped) {
      $0.guidePhase = 1
      confirm(.deviceProxy, in: &$0)
    }
    await store.send(.nextButtonTapped) {
      $0.guidePhase = 2
      confirm(.deviceCertificateDownload, .deviceProfile, in: &$0)
    }
    await store.send(.nextButtonTapped) {
      $0.guidePhase = 3
      confirm(.deviceCertificateTrust, in: &$0)
      $0.firstCapture = FirstCapture.State(readiness: $0.readiness!)
    }
    #expect(store.state.readiness?.isReady == true)
    #expect(!store.state.isPrimaryEnabled)
    await store.send(.nextButtonTapped) {
      $0.step = .theme
      $0.guidePhase = 0
      $0.firstCapture = nil
    }
    await store.send(.nextButtonTapped) { $0.step = .welcome }
    await store.send(.nextButtonTapped)
  }

  @Test(arguments: [OnboardingDeviceKind.androidEmulator, .androidPhysical])
  func `the Android guide pages through the setup sheet's four steps, then checks the first capture`(
    device: OnboardingDeviceKind
  ) async {
    var initial = OnboardingFeature.State(step: .devicesGuide)
    initial.selectedDevice = device
    initial.readinessInputs = Self.readyInputs
    let deviceEndpoint = device == .androidEmulator ? ProxyEndpoint(host: "10.0.2.2", port: 8080) : Self.endpoint
    #expect(initial.readiness?.endpoint == deviceEndpoint)
    let store = TestStore(initialState: initial) { OnboardingFeature() } withDependencies: {
      $0.setup.refreshReadiness = {
      }
    }

    let scenes: [SetupReadiness.Requirement.Kind] = [
      .deviceProxy,
      .deviceCertificateDownload,
      .deviceProfile,
      .deviceCertificateTrust,
    ]
    for (scene, kind) in scenes.enumerated() {
      #expect(store.state.isPrimaryEnabled)
      await store.send(.nextButtonTapped) {
        $0.guidePhase = scene + 1
        $0.deviceConfirmation.confirm(kind, endpoint: deviceEndpoint, certificateIdentity: "lens-ca")
        if kind == scenes.last {
          $0.firstCapture = FirstCapture.State(readiness: $0.readiness!)
        }
      }
    }
    #expect(store.state.readiness?.isReady == true)
    await store.send(.nextButtonTapped) {
      $0.step = .theme
      $0.guidePhase = 0
      $0.firstCapture = nil
    }
  }

  @Test
  func `only this Mac keeps the guide from going on`() async {
    var stopped = Self.readyInputs
    stopped.isProxyRunning = false
    var initial = OnboardingFeature.State(step: .devicesGuide)
    initial.readinessInputs = stopped
    let store = TestStore(initialState: initial) { OnboardingFeature() } withDependencies: {
      $0.setup.refreshReadiness = {
      }
    }
    #expect(store.state.blockingRequirement?.kind == .listener)
    #expect(!store.state.isPrimaryEnabled)
    await store.send(.nextButtonTapped)

    await store.send(.readinessInputsChanged(Self.readyInputs)) { $0.readinessInputs = Self.readyInputs }
    #expect(store.state.blockingRequirement == nil)
    #expect(store.state.isPrimaryEnabled)
  }

  @Test
  func `the simulator's guide waits for what Lens does on this Mac`() {
    var state = OnboardingFeature.State(step: .devicesGuide)
    state.selectedDevice = .iosSimulator
    state.readinessInputs = Self.readyInputs
    #expect(state.guidePhaseCount == 2)
    #expect(state.blockingRequirement?.kind == .helper)
    #expect(!state.isPrimaryEnabled)
  }

  @Test
  func `Back pages back through the guide before leaving it`() async {
    var initial = OnboardingFeature.State(step: .devicesGuide)
    initial.guidePhase = 1
    let store = TestStore(initialState: initial) { OnboardingFeature() } withDependencies: {
      $0.setup.refreshReadiness = {
      }
    }

    await store.send(.backButtonTapped) { $0.guidePhase = 0 }
    await store.send(.backButtonTapped) {
      $0.step = .devicesSelect
      $0.direction = .back
    }
  }

  @Test
  func `choosing another device clears its confirmations`() async {
    var initial = OnboardingFeature.State(step: .devicesSelect)
    initial.deviceConfirmation.confirm(.deviceProfile, endpoint: nil, certificateIdentity: nil)
    let store = TestStore(initialState: initial) { OnboardingFeature() } withDependencies: {
      $0.setup.refreshReadiness = {
      }
    }

    await store.send(.deviceChosen(.androidEmulator)) {
      $0.selectedDevice = .androidEmulator
      $0.deviceConfirmation = .init()
    }
  }

  @Test
  func `a failed recovery step explains itself`() async {
    let store = TestStore(initialState: OnboardingFeature.State(step: .systemProxy)) { OnboardingFeature() } withDependencies: {
      $0.setup.refreshReadiness = {
      }
    }
    #expect(store.state.blockingRequirement?.recoveryAction != nil)
    store.dependencies.setup.recover = { _ in "Port 9090 is in use." }

    await store.send(.recoveryButtonTapped) { $0.isRecovering = true }
    await store.receive(\.recoveryFinished) {
      $0.isRecovering = false
      $0.readinessError = "Port 9090 is in use."
    }
  }

  @Test
  func `Back goes to the previous step but never back into the intro`() async {
    let store = TestStore(initialState: OnboardingFeature.State(step: .systemProxy)) { OnboardingFeature() } withDependencies: {
      $0.setup.refreshReadiness = {
      }
    }

    await store.send(.backButtonTapped) {
      $0.step = .certificate
      $0.direction = .back
    }
    await store.send(.backButtonTapped)
    await store.send(.nextButtonTapped) {
      $0.step = .systemProxy
      $0.direction = .forward
    }
  }

  @Test
  func `skipping the system proxy keeps this Mac's traffic out of Lens`() async {
    let routed = LockIsolated<[Bool]>([])
    let store = TestStore(initialState: OnboardingFeature.State(step: .systemProxy)) { OnboardingFeature() } withDependencies: {
      $0.setup.refreshReadiness = {
      }
      $0.setup.setRoutesMacTraffic = { routes in
        routed.withValue { $0.append(routes) }
        return nil
      }
    }

    await store.send(.skipButtonTapped) { $0.step = .devicesSelect }
    await store.finish()
    #expect(routed.value == [false])
  }

  @Test
  func `skipping the device picker skips the guide as well`() async {
    let store = TestStore(initialState: OnboardingFeature.State(step: .devicesSelect)) { OnboardingFeature() } withDependencies: {
      $0.setup.refreshReadiness = {
      }
    }

    await store.send(.skipButtonTapped) { $0.step = .theme }
    await store.send(.skipButtonTapped) { $0.step = .welcome }
  }

  @Test
  func `the guide follows the chosen device`() async {
    let store = TestStore(initialState: OnboardingFeature.State(step: .devicesSelect)) { OnboardingFeature() } withDependencies: {
      $0.setup.refreshReadiness = {
      }
    }

    await store.send(.deviceChosen(.androidEmulator)) { $0.selectedDevice = .androidEmulator }
    await store.send(.nextButtonTapped) { $0.step = .devicesGuide }
    #expect(store.state.selectedDevice.setupReadinessTarget == .androidEmulator)
  }

  @Test
  func `the app can move the flow to the step it requires`() async {
    let store = TestStore(initialState: OnboardingFeature.State(step: .intro)) { OnboardingFeature() } withDependencies: {
      $0.setup.refreshReadiness = {
      }
    }

    await store.send(.requiredStepChanged(.certificate)) { $0.step = .certificate }
  }
}
