import ProxyEngine
import Testing
@testable import LensFoundation

@MainActor
struct SetupReadinessTests {
  @Test
  func `Mac readiness follows network certificate and effective system proxy endpoint`() {
    let endpoint = ProxyEndpoint(host: "127.0.0.1", port: 9090)
    var inputs = readyInputs(endpoint: endpoint)

    #expect(SetupReadiness.evaluate(target: .mac, inputs: inputs).isReady)

    inputs.isNetworkAvailable = false
    let offline = SetupReadiness.evaluate(target: .mac, inputs: inputs)
    #expect(offline.isReady == false)
    #expect(offline.blockingRequirement?.kind == .network)
    #expect(offline.blockingRequirement?.recoveryAction == .openNetworkSettings)

    inputs.isNetworkAvailable = true
    inputs.certificateState = .notInstalled
    let untrusted = SetupReadiness.evaluate(target: .mac, inputs: inputs)
    #expect(untrusted.blockingRequirement?.kind == .certificate)

    inputs.certificateState = .installed
    inputs.systemProxyState = .enabled(ProxyEndpoint(host: "127.0.0.1", port: 9091))
    let staleRoute = SetupReadiness.evaluate(target: .mac, inputs: inputs)
    #expect(staleRoute.blockingRequirement?.kind == .systemProxy)
    #expect(staleRoute.blockingRequirement?.recoveryAction == .enableSystemProxy)
  }

  @Test
  func `Simulator readiness updates as device and certificate state change`() {
    let endpoint = ProxyEndpoint(host: "127.0.0.1", port: 9090)
    var inputs = readyInputs(endpoint: endpoint)
    inputs.simulatorState = .noBootedDevice

    let noDevice = SetupReadiness.evaluate(target: .iOSSimulator, inputs: inputs)
    #expect(noDevice.isReady == false)
    #expect(noDevice.blockingRequirement?.kind == .simulator)
    #expect(noDevice.blockingRequirement?.recoveryAction == .openSimulator)

    inputs.simulatorState = .xcodeUnavailable
    let noXcode = SetupReadiness.evaluate(target: .iOSSimulator, inputs: inputs)
    #expect(noXcode.blockingRequirement?.kind == .simulator)
    #expect(noXcode.blockingRequirement?.recoveryAction == .openXcodeDownload)

    inputs.simulatorState = .certificateNotInstalled
    let untrusted = SetupReadiness.evaluate(target: .iOSSimulator, inputs: inputs)
    #expect(untrusted.blockingRequirement?.kind == .simulatorCertificate)
    #expect(untrusted.blockingRequirement?.recoveryAction == .installSimulatorCertificate)

    inputs.simulatorState = .certificateInstalled
    let ready = SetupReadiness.evaluate(target: .iOSSimulator, inputs: inputs)
    #expect(ready.isReady)
  }

  @Test
  func `Physical device requires a reachable endpoint and explicit setup milestones`() {
    var inputs = readyInputs(endpoint: ProxyEndpoint(host: "127.0.0.1", port: 9090))
    inputs.systemProxyState = .disabled
    inputs.helperState = .notInstalled

    let localOnly = SetupReadiness.evaluate(target: .iOSPhysicalDevice, inputs: inputs)
    #expect(localOnly.blockingRequirement?.kind == .effectiveEndpoint)
    #expect(localOnly.blockingRequirement?.recoveryAction == .openLensProxySettings)

    inputs.effectiveEndpoint = ProxyEndpoint(host: "192.168.1.42", port: 9090)
    var confirmation = SetupReadiness.DeviceConfirmation()
    for kind in Self.deviceMilestones {
      let readiness = SetupReadiness.evaluate(target: .iOSPhysicalDevice, inputs: inputs, confirmation: confirmation)
      #expect(readiness.blockingRequirement?.kind == kind)
      confirmation.confirm(
        kind,
        endpoint: inputs.effectiveEndpoint,
        certificateIdentity: inputs.activeCertificateIdentity,
      )
    }
    #expect(SetupReadiness.evaluate(target: .iOSPhysicalDevice, inputs: inputs, confirmation: confirmation).isReady)
  }

  @Test
  func `What was done on a device counts for the address and the certificate it was done with`() {
    var inputs = readyInputs(endpoint: ProxyEndpoint(host: "192.168.1.42", port: 9090))
    inputs.systemProxyState = .disabled
    inputs.helperState = .notInstalled
    var confirmation = SetupReadiness.DeviceConfirmation()
    for kind in Self.deviceMilestones + Self.deviceMilestones {
      confirmation.confirm(
        kind,
        endpoint: inputs.effectiveEndpoint,
        certificateIdentity: inputs.activeCertificateIdentity,
      )
    }
    func readiness() -> SetupReadiness {
      SetupReadiness.evaluate(target: .iOSPhysicalDevice, inputs: inputs, confirmation: confirmation)
    }
    #expect(readiness().isReady)

    inputs.effectiveEndpoint = ProxyEndpoint(host: "10.0.0.7", port: 9090)
    #expect(!readiness().isSatisfied(.deviceProxy))
    #expect(readiness().isSatisfied(.deviceCertificateTrust))
    #expect(readiness().blockingHostRequirement == nil)

    inputs.activeCertificateIdentity = "another certificate"
    #expect(!readiness().isSatisfied(.deviceCertificateDownload))
    confirmation.confirm(
      .deviceCertificateDownload,
      endpoint: inputs.effectiveEndpoint,
      certificateIdentity: inputs.activeCertificateIdentity,
    )
    #expect(readiness().isSatisfied(.deviceCertificateDownload))
    #expect(!readiness().isSatisfied(.deviceCertificateTrust))
  }

  @Test
  func `Only this Mac blocks every device`() {
    var inputs = readyInputs(endpoint: ProxyEndpoint(host: "192.168.1.42", port: 9090))
    func blocker() -> SetupReadiness.Requirement.Kind? {
      SetupReadiness.evaluate(target: .iOSPhysicalDevice, inputs: inputs).blockingHostRequirement?.kind
    }
    #expect(blocker() == nil)

    inputs.effectiveEndpoint = ProxyEndpoint(host: "127.0.0.1", port: 9090)
    #expect(blocker() == .effectiveEndpoint)
    inputs.isHTTPSInspectionEnabled = false
    #expect(blocker() == .httpsInspection)
    inputs.isProxyRunning = false
    #expect(blocker() == .listener)
    inputs.isVPNActive = true
    #expect(blocker() == .vpn)
    inputs.isNetworkAvailable = false
    #expect(blocker() == .network)
  }

  @Test(arguments: [SetupReadiness.Target.androidEmulator, .androidPhysicalDevice])
  func `Android is ready once its four steps were done`(target: SetupReadiness.Target) {
    var inputs = readyInputs(endpoint: ProxyEndpoint(host: "192.168.1.42", port: 9090))
    inputs.boundEndpoint = ProxyEndpoint(host: "0.0.0.0", port: 9090)
    inputs.systemProxyState = .disabled
    inputs.helperState = .notInstalled
    var confirmation = SetupReadiness.DeviceConfirmation()

    for kind in Self.deviceMilestones {
      let readiness = SetupReadiness.evaluate(target: target, inputs: inputs, confirmation: confirmation)
      #expect(readiness.blockingRequirement?.kind == kind)
      confirmation.confirm(
        kind,
        endpoint: readiness.endpoint,
        certificateIdentity: inputs.activeCertificateIdentity,
      )
    }
    #expect(SetupReadiness.evaluate(target: target, inputs: inputs, confirmation: confirmation).isReady)
  }

  @Test
  func `VPN blocks every target without retaining a stale ready result`() {
    let endpoint = ProxyEndpoint(host: "127.0.0.1", port: 9090)
    var inputs = readyInputs(endpoint: endpoint)
    #expect(SetupReadiness.evaluate(target: .mac, inputs: inputs).isReady)

    inputs.isVPNActive = true
    let updated = SetupReadiness.evaluate(target: .mac, inputs: inputs)
    #expect(updated.isReady == false)
    #expect(updated.blockingRequirement?.kind == .vpn)
  }

  @Test
  func `HTTPS inspection must belong to the running listener`() {
    let endpoint = ProxyEndpoint(host: "127.0.0.1", port: 9090)
    var inputs = readyInputs(endpoint: endpoint)
    inputs.isHTTPSInspectionEnabled = false

    let readiness = SetupReadiness.evaluate(target: .mac, inputs: inputs)

    #expect(readiness.blockingRequirement?.kind == .httpsInspection)
    #expect(readiness.blockingRequirement?.recoveryAction == .openLensProxySettings)
  }

  @Test
  func `Physical confirmations expire when endpoint or certificate changes`() {
    let firstEndpoint = ProxyEndpoint(host: "192.168.1.42", port: 9090)
    var inputs = readyInputs(endpoint: firstEndpoint)
    var confirmation = SetupReadiness.DeviceConfirmation()
    confirmEveryMilestone(
      &confirmation,
      endpoint: firstEndpoint,
      certificateIdentity: inputs.activeCertificateIdentity,
    )

    #expect(SetupReadiness.evaluate(
      target: .iOSPhysicalDevice,
      inputs: inputs,
      confirmation: confirmation,
    ).isReady)

    inputs.effectiveEndpoint = ProxyEndpoint(host: "192.168.1.43", port: 9090)
    let newEndpoint = SetupReadiness.evaluate(
      target: .iOSPhysicalDevice,
      inputs: inputs,
      confirmation: confirmation,
    )
    #expect(newEndpoint.blockingRequirement?.kind == .deviceProxy)

    inputs.effectiveEndpoint = firstEndpoint
    inputs.activeCertificateIdentity = "fingerprint-b"
    let newCertificate = SetupReadiness.evaluate(
      target: .iOSPhysicalDevice,
      inputs: inputs,
      confirmation: confirmation,
    )
    #expect(newCertificate.blockingRequirement?.kind == .deviceCertificateDownload)
  }

  @Test
  func `Android Emulator accepts a loopback listener through its host alias`() {
    let endpoint = ProxyEndpoint(host: "127.0.0.1", port: 9090)
    let inputs = readyInputs(endpoint: endpoint)
    var confirmation = SetupReadiness.DeviceConfirmation()
    var readiness = SetupReadiness.evaluate(target: .androidEmulator, inputs: inputs)
    confirmEveryMilestone(
      &confirmation,
      endpoint: readiness.endpoint,
      certificateIdentity: inputs.activeCertificateIdentity,
    )

    readiness = SetupReadiness.evaluate(
      target: .androidEmulator,
      inputs: inputs,
      confirmation: confirmation,
    )
    #expect(readiness.isReady)
    #expect(readiness.endpoint == ProxyEndpoint(host: "10.0.2.2", port: 9090))
    #expect(readiness.requirement(.effectiveEndpoint)?.detail.contains("10.0.2.2") == true)
  }

  @Test
  func `Physical devices reject every local or unproven endpoint form`() {
    let localHosts = [
      "127.0.0.2",
      "[0:0:0:0:0:0:0:1]",
      "::ffff:127.0.0.1",
      "::ffff:0.0.0.0",
      "lens.localhost",
      "0.0.0.0",
    ]
    for host in localHosts {
      let readiness = SetupReadiness.evaluate(
        target: .androidPhysicalDevice,
        inputs: readyInputs(endpoint: ProxyEndpoint(host: host, port: 9090)),
      )
      #expect(readiness.blockingRequirement?.kind == .effectiveEndpoint)
    }
  }

  @Test
  func `Physical devices reject scoped IPv6 link-local endpoints`() {
    let targets: [SetupReadiness.Target] = [.iOSPhysicalDevice, .androidPhysicalDevice]
    let hosts = ["fe80::1%en0", "[febf::abcd%en7]"]

    for target in targets {
      for host in hosts {
        let readiness = SetupReadiness.evaluate(
          target: target,
          inputs: readyInputs(endpoint: ProxyEndpoint(host: host, port: 9090)),
        )
        #expect(readiness.blockingRequirement?.kind == .effectiveEndpoint)
        #expect(readiness.blockingRequirement?.recoveryAction == .openLensProxySettings)
      }
    }
  }

  @Test
  func `Android Emulator confirmations follow alias and reject LAN-only binding`() {
    var inputs = readyInputs(endpoint: ProxyEndpoint(host: "192.168.1.42", port: 9090))
    inputs.boundEndpoint = ProxyEndpoint(host: "0.0.0.0", port: 9090)
    var confirmation = SetupReadiness.DeviceConfirmation()
    let first = SetupReadiness.evaluate(target: .androidEmulator, inputs: inputs)
    confirmEveryMilestone(
      &confirmation,
      endpoint: first.endpoint,
      certificateIdentity: inputs.activeCertificateIdentity,
    )

    inputs.effectiveEndpoint = ProxyEndpoint(host: "192.168.1.43", port: 9090)
    #expect(SetupReadiness.evaluate(
      target: .androidEmulator,
      inputs: inputs,
      confirmation: confirmation,
    ).isReady)

    inputs.boundEndpoint = inputs.effectiveEndpoint
    let incompatible = SetupReadiness.evaluate(target: .androidEmulator, inputs: inputs)
    #expect(incompatible.blockingRequirement?.kind == .effectiveEndpoint)
    #expect(incompatible.blockingRequirement?.recoveryAction == .openLensProxySettings)
  }

  @Test
  func `Android Emulator rejects IPv6-only loopback bindings`() {
    let inputs = readyInputs(endpoint: ProxyEndpoint(host: "::1", port: 9090))
    let readiness = SetupReadiness.evaluate(target: .androidEmulator, inputs: inputs)

    #expect(readiness.blockingRequirement?.kind == .effectiveEndpoint)
    #expect(readiness.blockingRequirement?.recoveryAction == .openLensProxySettings)
  }

  private func confirmEveryMilestone(
    _ confirmation: inout SetupReadiness.DeviceConfirmation,
    endpoint: ProxyEndpoint?,
    certificateIdentity: String?,
  ) {
    for kind in Self.deviceMilestones {
      confirmation.confirm(kind, endpoint: endpoint, certificateIdentity: certificateIdentity)
    }
  }

  private static let deviceMilestones: [SetupReadiness.Requirement.Kind] = [
    .deviceProxy,
    .deviceCertificateDownload,
    .deviceProfile,
    .deviceCertificateTrust,
  ]

  private func readyInputs(endpoint: ProxyEndpoint) -> SetupReadiness.Inputs {
    SetupReadiness.Inputs(
      isNetworkAvailable: true,
      isVPNActive: false,
      isProxyRunning: true,
      isHTTPSInspectionEnabled: true,
      boundEndpoint: endpoint,
      effectiveEndpoint: endpoint,
      activeCertificateIdentity: "fingerprint-a",
      certificateState: .installed,
      helperState: .installed,
      systemProxyState: .enabled(endpoint),
      simulatorState: .certificateInstalled,
    )
  }
}
