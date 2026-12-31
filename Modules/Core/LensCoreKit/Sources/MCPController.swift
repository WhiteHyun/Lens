import Foundation
import LensMCPProtocol
import LensMCPServer
import MCPClient
import ProxyEngine

@MainActor
@Observable
public final class MCPController {
  public enum Status: Equatable {
    case off
    case listening
    case failed(String)
  }

  private enum Key {
    static let enabled: String = LensPreferences.mcpEnabledKey
    static let redactSecrets: String = LensPreferences.mcpRedactSecretsKey
    static let extraRedactedHeaders: String = LensPreferences.mcpExtraRedactedHeadersKey
    static let allowControl: String = LensPreferences.mcpAllowControlKey
    static let fullTools: String = LensPreferences.mcpFullToolsKey
  }

  public var isEnabled: Bool {
    didSet {
      defaults.set(isEnabled, forKey: Key.enabled)
      applyServerState()
      tellCore()
    }
  }

  public var servesSocket = true {
    didSet {
      guard servesSocket != oldValue else { return }
      applyServerState()
    }
  }

  public var redactsSecrets: Bool {
    didSet { defaults.set(redactsSecrets, forKey: Key.redactSecrets) }
  }

  public var extraRedactedHeaders: [String] {
    didSet { defaults.set(extraRedactedHeaders, forKey: Key.extraRedactedHeaders) }
  }

  public var allowsControl: Bool {
    didSet {
      defaults.set(allowsControl, forKey: Key.allowControl)
      publishAccess()
      tellCore()
    }
  }

  public var offersFullTools: Bool {
    didSet {
      defaults.set(offersFullTools, forKey: Key.fullTools)
      publishAccess()
      tellCore()
    }
  }

  public var managed: MCPManagedSettings {
    MCPManagedSettings(
      isEnabled: isManaged(Key.enabled),
      offersFullTools: isManaged(Key.fullTools),
      allowsControl: isManaged(Key.allowControl),
      redactsSecrets: isManaged(Key.redactSecrets),
    )
  }

  public var access: ToolAccess {
    ToolAccess(control: allowsControl, fullTools: offersFullTools)
  }

  public let agentRules: MCPAgentRules
  public let activity: MCPActivityLog = .init()
  public let networkApproval: MCPNetworkApproval

  public private(set) var status: Status = .off
  public private(set) var connectedClients: [ConnectedClient] = []

  public let setup: MCPClientSetup

  public var redactionPolicy: RedactionPolicy {
    RedactionPolicy(isEnabled: redactsSecrets, extraHeaderNames: extraRedactedHeaders)
  }

  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let isManaged: (String) -> Bool
  @ObservationIgnored private let socketPath: String
  @ObservationIgnored private let appVersion: String
  @ObservationIgnored private var snapshotSource: (@MainActor @Sendable (RedactionPolicy) -> TrafficSnapshot)?
  @ObservationIgnored private var versionSource: (@MainActor @Sendable () -> Int)?
  @ObservationIgnored private var control: (any LensControlProvider)?
  @ObservationIgnored private var breakpointWatchdog: MCPBreakpointWatchdog?
  @ObservationIgnored private var server: MCPSocketServer?
  @ObservationIgnored private var clientUpdates: Task<Void, Never>?
  @ObservationIgnored private var outsideChanges: (any NSObjectProtocol)?

  public init(
    defaults: UserDefaults = .standard,
    socketPath: String = MCPWire.defaultSocketPath(),
    bundleURL: URL = Bundle.main.bundleURL,
    appVersion: String,
    approvalPresenter: MCPNetworkApproval.Presenter = .none,
    isManaged: @escaping (String) -> Bool = LensPreferences.isManaged,
  ) {
    self.defaults = defaults
    self.isManaged = isManaged
    self.socketPath = socketPath
    self.appVersion = appVersion
    isEnabled = defaults.bool(forKey: Key.enabled)
    redactsSecrets = defaults.object(forKey: Key.redactSecrets) as? Bool ?? true
    extraRedactedHeaders = defaults.stringArray(forKey: Key.extraRedactedHeaders) ?? []
    allowsControl = defaults.bool(forKey: Key.allowControl)
    offersFullTools = defaults.bool(forKey: Key.fullTools)
    agentRules = MCPAgentRules(defaults: defaults)
    networkApproval = MCPNetworkApproval(defaults: defaults, presenter: approvalPresenter)
    setup = MCPClientSetup(bridgePath: bundleURL.appending(path: "Contents/MacOS/lens-mcp").path(percentEncoded: false))
    networkApproval.onChange = { [weak self] in self?.tellCore() }
  }

  public func activate(
    snapshot: @escaping @MainActor @Sendable (RedactionPolicy) -> TrafficSnapshot,
    version: @escaping @MainActor @Sendable () -> Int,
    control: any LensControlProvider,
  ) {
    snapshotSource = snapshot
    versionSource = version
    self.control = control
    outsideChanges = DistributedNotificationCenter.default().addObserver(
      forName: LensPreferences.mcpSettingsChanged,
      object: nil,
      queue: .main,
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.settingsChangedOutside() }
    }
    applyServerState()
  }

  public func settingsChangedOutside() {
    let enabled = defaults.bool(forKey: Key.enabled)
    if enabled != isEnabled {
      isEnabled = enabled
    }
    networkApproval.reload()
  }

  public func startBreakpointWatchdog(engine: BreakpointEngine, isAgentRule: @escaping @MainActor (UUID) -> Bool) {
    guard breakpointWatchdog == nil else { return }
    let watchdog = MCPBreakpointWatchdog(engine: engine, isAgentRule: isAgentRule, activity: activity)
    watchdog.start()
    breakpointWatchdog = watchdog
  }

  public func deactivate() {
    breakpointWatchdog?.stop()
    breakpointWatchdog = nil
    if let outsideChanges {
      DistributedNotificationCenter.default().removeObserver(outsideChanges)
      self.outsideChanges = nil
    }
    snapshotSource = nil
    versionSource = nil
    control = nil
    applyServerState()
  }

  private func applyServerState() {
    guard let toolbox else {
      stopServer()
      return
    }
    guard servesSocket else {
      stopServer()
      status = isEnabled ? .listening : .off
      return
    }
    if let server {
      let accepts = isEnabled
      Task { await server.setAcceptsAgents(accepts) }
      status = isEnabled ? .listening : .off
      return
    }

    let server = MCPSocketServer(
      path: socketPath,
      appVersion: appVersion,
      toolbox: toolbox,
      acceptsAgents: isEnabled,
    )
    do {
      try server.start()
    } catch {
      status = .failed(String(describing: error))
      return
    }
    self.server = server
    status = isEnabled ? .listening : .off
    publishAccess()
    clientUpdates = Task { [weak self] in
      for await clients in await server.clientUpdates {
        self?.connectedClients = clients
      }
    }
  }

  public func showClients(_ clients: [ConnectedClient]) {
    guard !servesSocket else { return }
    connectedClients = clients
  }

  public private(set) var coreActivity: [MCPActivityLog.Entry] = []

  public func showCoreActivity(_ entries: [MCPActivityLog.Entry]) {
    coreActivity = servesSocket ? [] : entries
  }

  public var allActivity: [MCPActivityLog.Entry] {
    guard !coreActivity.isEmpty else { return activity.entries }
    return Array((activity.entries + coreActivity).sorted { $0.date > $1.date }.prefix(MCPActivityLog.capacity))
  }

  public var toolbox: MCPToolbox? {
    guard let snapshotSource, let versionSource else { return nil }
    let snapshots = LiveTrafficSnapshots(
      read: { [weak self] in
        snapshotSource(self?.redactionPolicy ?? RedactionPolicy(isEnabled: true, extraHeaderNames: []))
      },
      readVersion: versionSource,
      readRedaction: { [weak self] in self?.redactionPolicy ?? RedactionPolicy(isEnabled: true, extraHeaderNames: []) },
    )
    return MCPToolbox(snapshots: snapshots, control: control)
  }

  public func isTurnedOffByOrganization(_ change: ChatChange) -> Bool {
    func isForcedOff(_ key: String) -> Bool {
      isManaged(key) && !defaults.bool(forKey: key)
    }
    return isForcedOff(Key.enabled) || isForcedOff(Key.allowControl)
      || (LensToolCatalog.fullToolNames.contains(change.tool) && isForcedOff(Key.fullTools))
  }

  public func makeApproved(_ change: ChatChange, as client: ClientIdentity) async throws(ControlFailure) -> UUID? {
    guard !isTurnedOffByOrganization(change) else {
      throw ControlFailure("The organization that manages this Mac has turned this action off.")
    }
    guard let control else { throw ControlFailure("Lens is not ready. Try again in a moment.") }
    switch change {
    case let .setCapturePaused(paused):
      try await control.setCapturePaused(paused, client: client)
      return nil

    case let .setBreakpointsArmed(armed):
      try await control.setBreakpointsArmed(armed, client: client)
      return nil

    case let .mockOnce(id):
      let overrides = MapLocalOverrides(matchLimit: 1)
      return try await control.createApprovedMapLocalRule(fromTransaction: id, overrides: overrides, client: client).id
    }
  }

  private func tellCore() {
    guard !servesSocket else { return }
    CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
    DistributedNotificationCenter.default().postNotificationName(
      LensPreferences.mcpSettingsChanged,
      object: nil,
      userInfo: nil,
      deliverImmediately: true,
    )
  }

  private func publishAccess() {
    guard let server else { return }
    let access = access
    Task { await server.setAccess(access) }
  }

  private func stopServer() {
    clientUpdates?.cancel()
    clientUpdates = nil
    server?.stop()
    server = nil
    connectedClients = []
    status = .off
  }
}

public enum ChatChange: Equatable, Sendable {
  case setCapturePaused(Bool)
  case setBreakpointsArmed(Bool)
  case mockOnce(transaction: UUID)

  var tool: String {
    switch self {
    case .setCapturePaused: "set_capture_paused"
    case .setBreakpointsArmed: "set_breakpoints_armed"
    case .mockOnce: "create_map_local_from_transaction"
    }
  }
}

private struct LiveTrafficSnapshots: TrafficSnapshotProvider {
  let read: @MainActor @Sendable () -> TrafficSnapshot
  let readVersion: @MainActor @Sendable () -> Int
  let readRedaction: @MainActor @Sendable () -> RedactionPolicy

  func snapshot() async -> TrafficSnapshot {
    await read()
  }

  func version() async -> Int {
    await readVersion()
  }

  func redaction() async -> RedactionPolicy {
    await readRedaction()
  }
}
