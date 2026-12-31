import Foundation
import Network
import ProxyEngine

public nonisolated struct SetupReadiness: Equatable, Sendable {
  public nonisolated enum Target: Equatable, Sendable {
    case mac
    case iOSSimulator
    case iOSPhysicalDevice
    case androidEmulator
    case androidPhysicalDevice
  }

  public nonisolated enum CertificateState: Equatable, Sendable {
    case unknown
    case notInstalled
    case installed
    case mismatch
    case error(String)
  }

  public nonisolated enum HelperState: Equatable, Sendable {
    case notInstalled
    case requiresApproval
    case installed
  }

  public nonisolated enum SystemProxyState: Equatable, Sendable {
    case disabled
    case changing
    case enabled(ProxyEndpoint)
    case recoveryRequired(String?)
  }

  public nonisolated enum SimulatorState: Equatable, Sendable {
    case unknown
    case xcodeUnavailable
    case noBootedDevice
    case certificateNotInstalled
    case certificateInstalled
    case error(String)
  }

  public nonisolated struct Inputs: Equatable, Sendable {
    public var isNetworkAvailable = true
    public var isVPNActive = false
    public var isProxyRunning = false
    public var isHTTPSInspectionEnabled = false
    public var boundEndpoint: ProxyEndpoint?
    public var effectiveEndpoint: ProxyEndpoint?
    public var activeCertificateIdentity: String?
    public var certificateState: CertificateState = .unknown
    public var helperState: HelperState = .notInstalled
    public var systemProxyState: SystemProxyState = .disabled
    public var simulatorState: SimulatorState = .unknown

    public init(
      isNetworkAvailable: Bool = true,
      isVPNActive: Bool = false,
      isProxyRunning: Bool = false,
      isHTTPSInspectionEnabled: Bool = false,
      boundEndpoint: ProxyEndpoint? = nil,
      effectiveEndpoint: ProxyEndpoint? = nil,
      activeCertificateIdentity: String? = nil,
      certificateState: CertificateState = .unknown,
      helperState: HelperState = .notInstalled,
      systemProxyState: SystemProxyState = .disabled,
      simulatorState: SimulatorState = .unknown,
    ) {
      self.isNetworkAvailable = isNetworkAvailable
      self.isVPNActive = isVPNActive
      self.isProxyRunning = isProxyRunning
      self.isHTTPSInspectionEnabled = isHTTPSInspectionEnabled
      self.boundEndpoint = boundEndpoint
      self.effectiveEndpoint = effectiveEndpoint
      self.activeCertificateIdentity = activeCertificateIdentity
      self.certificateState = certificateState
      self.helperState = helperState
      self.systemProxyState = systemProxyState
      self.simulatorState = simulatorState
    }
  }

  public nonisolated struct DeviceConfirmation: Equatable, Sendable {
    public var proxyConfigured = false
    public var certificateDownloaded = false
    public var profileInstalled = false
    public var certificateTrusted = false
    public private(set) var proxyEndpoint: ProxyEndpoint?
    public private(set) var certificateIdentity: String?

    public init() {
    }

    public mutating func confirm(
      _ kind: Requirement.Kind,
      endpoint: ProxyEndpoint?,
      certificateIdentity: String?,
    ) {
      switch kind {
      case .deviceProxy:
        proxyConfigured = true
        proxyEndpoint = endpoint

      case .deviceCertificateDownload:
        prepareCertificateConfirmation(for: certificateIdentity)
        certificateDownloaded = true

      case .deviceProfile:
        prepareCertificateConfirmation(for: certificateIdentity)
        profileInstalled = true

      case .deviceCertificateTrust:
        prepareCertificateConfirmation(for: certificateIdentity)
        certificateTrusted = true

      default:
        break
      }
    }

    public func isProxyConfirmed(for endpoint: ProxyEndpoint?) -> Bool {
      proxyConfigured && proxyEndpoint == endpoint
    }

    public func isCertificateMilestoneConfirmed(
      _ kind: Requirement.Kind,
      identity: String?,
    ) -> Bool {
      guard identity != nil, certificateIdentity == identity else { return false }
      return switch kind {
      case .deviceCertificateDownload: certificateDownloaded
      case .deviceProfile: profileInstalled
      case .deviceCertificateTrust: certificateTrusted
      default: false
      }
    }

    private mutating func prepareCertificateConfirmation(for identity: String?) {
      guard certificateIdentity != identity else { return }
      certificateIdentity = identity
      certificateDownloaded = false
      profileInstalled = false
      certificateTrusted = false
    }
  }

  public nonisolated struct Requirement: Equatable, Identifiable, Sendable {
    public nonisolated enum Kind: Equatable, Hashable, Sendable {
      case network
      case vpn
      case listener
      case httpsInspection
      case effectiveEndpoint
      case certificate
      case helper
      case systemProxy
      case simulator
      case simulatorCertificate
      case deviceProxy
      case deviceCertificateDownload
      case deviceProfile
      case deviceCertificateTrust
    }

    public nonisolated enum State: Equatable, Sendable {
      case satisfied
      case pending
      case blocked
    }

    public let kind: Kind
    public let title: String
    public let detail: String
    public let state: State
    public let recoveryAction: RecoveryAction?
    public var id: Kind {
      kind
    }

    public var isSatisfied: Bool {
      state == .satisfied
    }
  }

  public nonisolated enum RecoveryAction: Equatable, Sendable {
    case openNetworkSettings
    case openLensProxySettings
    case startProxy
    case installCertificate
    case openLoginItemsSettings
    case enableSystemProxy
    case openSimulator
    case openXcodeDownload
    case installSimulatorCertificate
    public var title: String {
      switch self {
      case .openNetworkSettings: String(localized: "Open Network Settings")
      case .openLensProxySettings: String(localized: "Open Lens Proxy Settings")
      case .startProxy: String(localized: "Start Proxy")
      case .installCertificate: String(localized: "Install & Trust")
      case .openLoginItemsSettings: String(localized: "Open Login Items")
      case .enableSystemProxy: String(localized: "Enable System Proxy")
      case .openSimulator: String(localized: "Open Simulator")
      case .openXcodeDownload: String(localized: "Get Xcode")
      case .installSimulatorCertificate: String(localized: "Install Simulator Certificate")
      }
    }
  }

  public let target: Target
  public let endpoint: ProxyEndpoint?
  public let certificateIdentity: String?
  public let requirements: [Requirement]
  public var isReady: Bool {
    requirements.allSatisfy(\.isSatisfied)
  }

  public var blockingRequirement: Requirement? {
    requirements.first { !$0.isSatisfied }
  }

  public var blockingHostRequirement: Requirement? {
    firstUnsatisfied(in: Self.physicalBaseKinds)
  }

  public func requirement(_ kind: Requirement.Kind) -> Requirement? {
    requirements.first { $0.kind == kind }
  }

  public func isSatisfied(_ kind: Requirement.Kind) -> Bool {
    requirement(kind)?.isSatisfied == true
  }

  public static func evaluate(
    target: Target,
    inputs: Inputs,
    confirmation: DeviceConfirmation = .init(),
  ) -> Self {
    let endpoint = setupEndpoint(target: target, inputs: inputs)
    var requirements = commonRequirements(inputs: inputs, target: target, endpoint: endpoint)

    switch target {
    case .mac:
      requirements.append(certificateRequirement(inputs.certificateState))
      requirements.append(helperRequirement(inputs.helperState))
      requirements.append(systemProxyRequirement(inputs.systemProxyState, endpoint: inputs.effectiveEndpoint))

    case .iOSSimulator:
      requirements.append(helperRequirement(inputs.helperState))
      requirements.append(systemProxyRequirement(inputs.systemProxyState, endpoint: inputs.effectiveEndpoint))
      requirements.append(contentsOf: simulatorRequirements(inputs.simulatorState))

    case .iOSPhysicalDevice, .androidEmulator, .androidPhysicalDevice:
      requirements.append(contentsOf: manualDeviceRequirements(
        confirmation,
        endpoint: endpoint,
        certificateIdentity: inputs.activeCertificateIdentity,
      ))
    }

    return Self(
      target: target,
      endpoint: endpoint,
      certificateIdentity: inputs.activeCertificateIdentity,
      requirements: requirements,
    )
  }

  private static func commonRequirements(
    inputs: Inputs,
    target: Target,
    endpoint: ProxyEndpoint?,
  ) -> [Requirement] {
    var requirements = [
      Requirement(
        kind: .network,
        title: inputs.isNetworkAvailable ? String(localized: "Network connected") : String(localized: "Network unavailable"),
        detail: inputs.isNetworkAvailable
          ? String(localized: "This Mac has an active network path.")
          : String(localized: "Connect this Mac to a network before configuring capture."),
        state: inputs.isNetworkAvailable ? .satisfied : .blocked,
        recoveryAction: inputs.isNetworkAvailable ? nil : .openNetworkSettings,
      ),
      Requirement(
        kind: .vpn,
        title: inputs.isVPNActive ? String(localized: "VPN detected") : String(localized: "No conflicting VPN"),
        detail: inputs.isVPNActive
          ? String(localized: "Disconnect the VPN so Lens can advertise and retain a stable route.")
          : String(localized: "No conflicting VPN interface is active."),
        state: inputs.isVPNActive ? .blocked : .satisfied,
        recoveryAction: inputs.isVPNActive ? .openNetworkSettings : nil,
      ),
      Requirement(
        kind: .listener,
        title: inputs.isProxyRunning ? String(localized: "Proxy listener running") : String(localized: "Proxy stopped"),
        detail: inputs.isProxyRunning
          ? String(localized: "Lens has started its local proxy listener.")
          : String(localized: "Setup needs the proxy running."),
        state: inputs.isProxyRunning ? .satisfied : .blocked,
        recoveryAction: inputs.isProxyRunning ? nil : .startProxy,
      ),
      Requirement(
        kind: .httpsInspection,
        title: inputs.isHTTPSInspectionEnabled
          ? String(localized: "HTTPS inspection active")
          : String(localized: "HTTPS inspection inactive"),
        detail: inputs.isHTTPSInspectionEnabled
          ? String(localized: "The running listener has an active Lens CA.")
          : String(localized: "Enable HTTPS inspection, then apply and restart the proxy."),
        state: inputs.isHTTPSInspectionEnabled ? .satisfied : .blocked,
        recoveryAction: inputs.isHTTPSInspectionEnabled ? nil : .openLensProxySettings,
      ),
    ]

    let endpointUsable = endpoint != nil && endpointIsUsable(target: target, inputs: inputs)
    let endpointRecovery: RecoveryAction? =
      if endpointUsable {
        nil
      } else if
        inputs.isProxyRunning,
        target == .iOSPhysicalDevice || target == .androidPhysicalDevice || target == .androidEmulator {
        .openLensProxySettings
      } else {
        .startProxy
      }
    requirements.append(Requirement(
      kind: .effectiveEndpoint,
      title: endpointUsable ? String(localized: "Runtime endpoint ready") : String(localized: "Runtime endpoint unavailable"),
      detail: endpointDetail(target: target, inputs: inputs, endpoint: endpoint, isUsable: endpointUsable),
      state: endpointUsable ? .satisfied : (inputs.isProxyRunning ? .pending : .blocked),
      recoveryAction: endpointRecovery,
    ))
    return requirements
  }

  private static func endpointDetail(
    target: Target,
    inputs: Inputs,
    endpoint: ProxyEndpoint?,
    isUsable: Bool,
  ) -> String {
    guard let endpoint else {
      return String(localized: "Lens has not published the endpoint that actually bound.")
    }
    if !isUsable {
      if target == .androidEmulator {
        let host = inputs.boundEndpoint?.host ?? inputs.effectiveEndpoint?.host ?? String(localized: "the current address")
        return String(
          localized: "Lens is bound to \(host). Bind to a loopback or all-interfaces address, then restart the proxy."
        )
      }
      return String(
        localized: "\(endpoint.displayAddress) is local-only; connect this Mac to a LAN before configuring another device."
      )
    }
    if target == .androidEmulator {
      return String(localized: "Android Emulator reaches the host listener at \(endpoint.displayAddress).")
    }
    return String(localized: "Lens will use the bound endpoint \(endpoint.displayAddress).")
  }

  private static func certificateRequirement(_ state: CertificateState) -> Requirement {
    switch state {
    case .installed:
      Requirement(
        kind: .certificate,
        title: String(localized: "Lens certificate trusted"),
        detail: String(localized: "The active Lens CA is trusted for SSL inspection on this Mac."),
        state: .satisfied,
        recoveryAction: nil,
      )

    case .unknown:
      Requirement(
        kind: .certificate,
        title: String(localized: "Checking certificate trust"),
        detail: String(localized: "Lens is checking the active CA against the user Keychain."),
        state: .pending,
        recoveryAction: nil,
      )

    case .notInstalled:
      untrustedCertificateRequirement(detail: String(localized: "Install and trust the active Lens CA before continuing."))

    case .mismatch:
      untrustedCertificateRequirement(
        detail: String(localized: "A stale Lens CA is trusted. Install the CA used by the running listener.")
      )

    case let .error(message):
      untrustedCertificateRequirement(detail: message)
    }
  }

  private static func untrustedCertificateRequirement(detail: String) -> Requirement {
    Requirement(
      kind: .certificate,
      title: String(localized: "Lens certificate not trusted"),
      detail: detail,
      state: .blocked,
      recoveryAction: .installCertificate,
    )
  }

  private static func helperRequirement(_ state: HelperState) -> Requirement {
    switch state {
    case .installed:
      Requirement(
        kind: .helper,
        title: String(localized: "System helper ready"),
        detail: String(localized: "The privileged helper can manage macOS proxy settings."),
        state: .satisfied,
        recoveryAction: nil,
      )

    case .notInstalled:
      Requirement(
        kind: .helper,
        title: String(localized: "System helper not installed"),
        detail: String(localized: "Enable the system proxy to install the Lens helper."),
        state: .blocked,
        recoveryAction: .enableSystemProxy,
      )

    case .requiresApproval:
      Requirement(
        kind: .helper,
        title: String(localized: "Helper approval required"),
        detail: String(localized: "Allow Lens in System Settings → General → Login Items."),
        state: .blocked,
        recoveryAction: .openLoginItemsSettings,
      )
    }
  }

  private static func systemProxyRequirement(
    _ state: SystemProxyState,
    endpoint: ProxyEndpoint?,
  ) -> Requirement {
    switch state {
    case let .enabled(proxyEndpoint) where proxyEndpoint == endpoint:
      Requirement(
        kind: .systemProxy,
        title: String(localized: "System proxy follows Lens"),
        detail: String(localized: "macOS is routed through \(proxyEndpoint.displayAddress)."),
        state: .satisfied,
        recoveryAction: nil,
      )

    case .enabled:
      Requirement(
        kind: .systemProxy,
        title: String(localized: "System proxy uses a stale endpoint"),
        detail: String(localized: "Refresh the system proxy so it follows the listener that actually bound."),
        state: .blocked,
        recoveryAction: .enableSystemProxy,
      )

    case .changing:
      Requirement(
        kind: .systemProxy,
        title: String(localized: "Updating system proxy"),
        detail: String(localized: "Wait for the current proxy transaction to finish."),
        state: .pending,
        recoveryAction: nil,
      )

    case let .recoveryRequired(message):
      Requirement(
        kind: .systemProxy,
        title: String(localized: "System proxy recovery required"),
        detail: message ?? String(localized: "Retry recovery before routing traffic through Lens."),
        state: .blocked,
        recoveryAction: .enableSystemProxy,
      )

    case .disabled:
      Requirement(
        kind: .systemProxy,
        title: String(localized: "System proxy disabled"),
        detail: String(localized: "Enable the macOS system proxy before continuing."),
        state: .blocked,
        recoveryAction: .enableSystemProxy,
      )
    }
  }

  private static func simulatorRequirements(_ state: SimulatorState) -> [Requirement] {
    let device: Requirement
    let certificate: Requirement
    switch state {
    case .certificateInstalled:
      device = simulatorRequirement(
        title: String(localized: "iOS Simulator booted"),
        detail: String(localized: "A booted Simulator is available."),
        state: .satisfied,
      )
      certificate = simulatorCertificateRequirement(
        title: String(localized: "Simulator certificate installed"),
        detail: String(localized: "The active Lens CA was installed on every booted iOS Simulator."),
        state: .satisfied,
        action: nil,
      )

    case .certificateNotInstalled:
      device = simulatorRequirement(
        title: String(localized: "iOS Simulator booted"),
        detail: String(localized: "A booted Simulator is available."),
        state: .satisfied,
      )
      certificate = simulatorCertificateRequirement(
        title: String(localized: "Simulator certificate not installed"),
        detail: String(localized: "Install the active Lens CA on every booted Simulator."),
        state: .blocked,
        action: .installSimulatorCertificate,
      )

    case .noBootedDevice:
      device = simulatorRequirement(
        title: String(localized: "No iOS Simulator booted"),
        detail: String(localized: "Boot an iOS Simulator before continuing."),
        state: .blocked,
        action: .openSimulator,
      )
      certificate = simulatorCertificateRequirement(
        title: String(localized: "Simulator certificate pending"),
        detail: String(localized: "Certificate installation starts after a Simulator boots."),
        state: .pending,
        action: nil,
      )

    case .xcodeUnavailable:
      device = simulatorRequirement(
        title: String(localized: "Xcode unavailable"),
        detail: String(localized: "Install or select Xcode so Lens can manage Simulator trust."),
        state: .blocked,
        action: .openXcodeDownload,
      )
      certificate = simulatorCertificateRequirement(
        title: String(localized: "Simulator certificate unavailable"),
        detail: String(localized: "Lens needs Xcode command-line tools to install the CA."),
        state: .blocked,
        action: nil,
      )

    case .unknown:
      device = simulatorRequirement(
        title: String(localized: "Checking iOS Simulator"),
        detail: String(localized: "Lens is discovering booted iOS Simulators."),
        state: .pending,
      )
      certificate = simulatorCertificateRequirement(
        title: String(localized: "Checking Simulator certificate"),
        detail: String(localized: "Trust status will update after discovery finishes."),
        state: .pending,
        action: nil,
      )

    case let .error(message):
      device = simulatorRequirement(
        title: String(localized: "Simulator setup failed"),
        detail: message,
        state: .blocked,
        action: .openSimulator,
      )
      certificate = simulatorCertificateRequirement(
        title: String(localized: "Simulator certificate unavailable"),
        detail: String(localized: "Resolve the Simulator error, then retry certificate installation."),
        state: .blocked,
        action: .installSimulatorCertificate,
      )
    }
    return [device, certificate]
  }

  private static func simulatorRequirement(
    title: String,
    detail: String,
    state: Requirement.State,
    action: RecoveryAction? = nil,
  ) -> Requirement {
    Requirement(kind: .simulator, title: title, detail: detail, state: state, recoveryAction: action)
  }

  private static func simulatorCertificateRequirement(
    title: String,
    detail: String,
    state: Requirement.State,
    action: RecoveryAction?,
  ) -> Requirement {
    Requirement(
      kind: .simulatorCertificate,
      title: title,
      detail: detail,
      state: state,
      recoveryAction: action,
    )
  }

  private static func manualDeviceRequirements(
    _ confirmation: DeviceConfirmation,
    endpoint: ProxyEndpoint?,
    certificateIdentity: String?,
  ) -> [Requirement] {
    [
      manualRequirement(
        kind: .deviceProxy,
        title: String(localized: "Device proxy configured"),
        detail: String(localized: "Confirm the target points its manual proxy at the runtime endpoint."),
        confirmed: confirmation.isProxyConfirmed(for: endpoint),
      ),
      manualRequirement(
        kind: .deviceCertificateDownload,
        title: String(localized: "Certificate downloaded"),
        detail: String(localized: "Confirm the active Lens CA profile was downloaded on the target."),
        confirmed: confirmation.isCertificateMilestoneConfirmed(
          .deviceCertificateDownload,
          identity: certificateIdentity,
        ),
      ),
      manualRequirement(
        kind: .deviceProfile,
        title: String(localized: "Certificate profile installed"),
        detail: String(localized: "Confirm the downloaded Lens CA profile was installed."),
        confirmed: confirmation.isCertificateMilestoneConfirmed(.deviceProfile, identity: certificateIdentity),
      ),
      manualRequirement(
        kind: .deviceCertificateTrust,
        title: String(localized: "Certificate trust enabled"),
        detail: String(localized: "Confirm full trust for the Lens CA on the target device."),
        confirmed: confirmation.isCertificateMilestoneConfirmed(
          .deviceCertificateTrust,
          identity: certificateIdentity,
        ),
      ),
    ]
  }

  private static func manualRequirement(
    kind: Requirement.Kind,
    title: String,
    detail: String,
    confirmed: Bool,
  ) -> Requirement {
    Requirement(
      kind: kind,
      title: title,
      detail: detail,
      state: confirmed ? .satisfied : .blocked,
      recoveryAction: nil,
    )
  }

  private func firstUnsatisfied(in kinds: [Requirement.Kind]) -> Requirement? {
    kinds.lazy.compactMap(requirement).first { !$0.isSatisfied }
  }

  private static let physicalBaseKinds: [Requirement.Kind] = [.network, .vpn, .listener, .httpsInspection, .effectiveEndpoint]

  public static let androidEmulatorHost = "10.0.2.2"

  private static func setupEndpoint(target: Target, inputs: Inputs) -> ProxyEndpoint? {
    guard let endpoint = inputs.effectiveEndpoint else { return nil }
    return target == .androidEmulator ? ProxyEndpoint(host: androidEmulatorHost, port: endpoint.port) : endpoint
  }

  private static func endpointIsUsable(target: Target, inputs: Inputs) -> Bool {
    guard let endpoint = inputs.effectiveEndpoint else { return false }
    if target == .androidEmulator {
      return hostScope(inputs.boundEndpoint?.host ?? endpoint.host) == .androidCompatibleLocal
    }
    let isPhysical = target == .iOSPhysicalDevice || target == .androidPhysicalDevice
    return !isPhysical || hostScope(endpoint.host) == .external
  }

  private enum HostScope {
    case androidCompatibleLocal
    case external
    case unknown
  }

  private static func hostScope(_ host: String) -> HostScope {
    let normalized = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    if normalized == "localhost" || normalized.hasSuffix(".localhost") {
      return .unknown
    }
    if let address = IPv4Address(normalized) {
      let bytes = [UInt8](address.rawValue)
      return bytes[0] == 127 || bytes.allSatisfy { $0 == 0 } ? .androidCompatibleLocal : .external
    }
    let unscoped = normalized.split(separator: "%", maxSplits: 1).first.map(String.init) ?? normalized
    if let address = IPv6Address(unscoped) {
      let bytes = [UInt8](address.rawValue)
      let loopback = bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1
      let mappedLoopback = bytes.prefix(10).allSatisfy { $0 == 0 }
        && bytes[10] == 0xFF && bytes[11] == 0xFF && bytes[12] == 127
      let mappedWildcard = bytes.prefix(12).elementsEqual([UInt8](repeating: 0, count: 10) + [0xFF, 0xFF])
        && bytes.suffix(4).allSatisfy { $0 == 0 }
      if bytes.allSatisfy({ $0 == 0 }) || mappedLoopback || mappedWildcard {
        return .androidCompatibleLocal
      }
      return loopback || bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80 ? .unknown : .external
    }
    return .unknown
  }
}
