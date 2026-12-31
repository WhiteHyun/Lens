import Foundation
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import LensSync
import LensTelemetry
import os
import ProxyEngine
import SQLiteData
import SyncClient

@MainActor
public final class CoreHost {
  public let coordinator: ProxyCoordinator
  // launchd: doesn't restart a job that exits 0.
  public var onIdle: (@MainActor () -> Void)?

  private let socketPath: String
  private let databasePath: String?
  private let appVersion: String
  private let appSignature: PeerSignature?
  private let idleTimeout: Duration
  private let switches: MCPSwitches
  private let store: StoreService?
  private let sync: SyncClient?
  private let sharing: SpaceSharingClient?
  private let syncFollowed: (@MainActor (Bool) async -> Void)?
  private let writes: (@MainActor () async -> PersistenceManager?)?
  private let spaceAccess: CoreSpaceAccess?
  private let usage: CoreUsage?
  private let matchCounts: MapLocalMatchCountStore?
  private var trafficVariables: CoreTrafficVariables?
  private var server: MCPSocketServer?
  private var appSessions = 0
  private var appSession: CoreAppSession?
  private var database: DatabasePool?
  public let activity: MCPActivityLog = .init()
  public let approval: MCPNetworkApproval
  private let canAskForApproval: @Sendable () async -> Bool
  private lazy var control: CoreLiveControl = .init(
    coordinator: coordinator,
    activity: activity,
    switches: switches,
    approval: approval,
    configuration: { [weak self] in self?.savedProxyConfiguration() ?? ProxyConfiguration() },
    database: { [weak self] in self?.database },
    writes: { [weak self] in await self?.writableStores() },
    spaceAccess: spaceAccess,
  )
  private lazy var watchdog: MCPBreakpointWatchdog = .init(
    engine: coordinator.breakpointEngine,
    isAgentRule: { [coordinator] in coordinator.agentRuleIDs.contains($0) },
    activity: activity,
  )
  private var idleSince: ContinuousClock.Instant = .now
  private var idleCheck: Task<Void, Never>?
  private var clientWatch: Task<Void, Never>?
  private var idleCheckInterval: Duration {
    min(.seconds(15), idleTimeout / 4)
  }

  private static let log: Logger = .init(subsystem: "com.whitehyun.Lens", category: "LensCore")

  public init(
    socketPath: String = MCPWire.defaultSocketPath(),
    databasePath: String?,
    appVersion: String,
    appSignature: PeerSignature?,
    idleTimeout: Duration = .seconds(600),
    switches: MCPSwitches = .live,
    approvalDefaults: UserDefaults? = nil,
    approvalPresenter: MCPNetworkApproval.Presenter = .none,
    canAskForApproval: @escaping @Sendable () async -> Bool = { false },
    store: StoreService? = nil,
    sync: SyncClient? = nil,
    sharing: SpaceSharingClient? = nil,
    syncFollowed: (@MainActor (Bool) async -> Void)? = nil,
    writes: (@MainActor () async -> PersistenceManager?)? = nil,
    variableWrites: (@MainActor () -> (any DatabaseWriter)?)? = nil,
    spaceAccess: CoreSpaceAccess? = nil,
    usage: CoreUsage? = nil,
    matchCounts: MapLocalMatchCountStore? = nil,
    proxyDevices: ProxyDeviceStore? = nil,
    coordinator: ProxyCoordinator = ProxyCoordinator(),
  ) {
    self.usage = usage
    self.matchCounts = matchCounts
    if let proxyDevices {
      coordinator.keepProxyDevices(in: proxyDevices)
    }
    self.socketPath = socketPath
    self.databasePath = databasePath
    self.appVersion = appVersion
    self.appSignature = appSignature
    self.idleTimeout = idleTimeout
    self.switches = switches
    self.store = store
    self.sync = sync
    self.sharing = sharing
    self.syncFollowed = syncFollowed
    self.writes = writes
    self.spaceAccess = spaceAccess
    self.coordinator = coordinator
    self.canAskForApproval = canAskForApproval
    approval = MCPNetworkApproval(
      defaults: approvalDefaults ?? UserDefaults(suiteName: LensPreferences.domain) ?? .standard,
      presenter: approvalPresenter,
    )
    approval.onChange = {
      DistributedNotificationCenter.default().postNotificationName(
        LensPreferences.mcpSettingsChanged,
        object: nil,
        userInfo: nil,
        deliverImmediately: true,
      )
    }
    if let variableWrites {
      trafficVariables = CoreTrafficVariables(
        coordinator: coordinator,
        database: { [weak self] in self?.database },
        writer: variableWrites,
      )
    }
  }

  public enum StartError: Error, Equatable {
    case alreadyServing
  }

  public func start() throws {
    if let fd = try? UnixSocket.connect(path: socketPath) {
      Darwin.close(fd)
      throw StartError.alreadyServing
    }
    if let matchCounts {
      coordinator.keepMatchCounts(in: matchCounts)
    }
    readRules()
    coordinator.isAttended = false
    watchdog.start()
    startCounting()
    let server = MCPSocketServer(
      path: socketPath,
      appVersion: appVersion,
      toolbox: toolbox,
      acceptsAgents: switches.isEnabled(),
      appSignature: appSignature,
      appSession: trackedAppSessions(),
      store: store?.handler,
      onCall: callObserver(),
    )
    try server.start()
    self.server = server
    trafficVariables?.start()
    publishAccess()
    idleSince = .now
    clientWatch = Task { [weak self] in
      for await _ in await server.clientUpdates {
        self?.idleSince = .now
      }
    }
    idleCheck = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: self?.idleCheckInterval ?? .seconds(15))
        await self?.checkIdle()
      }
    }
    let path = socketPath
    Self.log.notice("Core started on \(path, privacy: .public)")
  }

  public var toolbox: MCPToolbox {
    MCPToolbox(
      snapshots: CoreSnapshots(coordinator: coordinator, appVersion: appVersion),
      control: control,
      app: AppForwarding(runsInCore: { [weak self, canAskForApproval] tool in
        if LensToolCatalog.coreLiveTools.contains(tool) {
          return true
        }
        if LensToolCatalog.coreApprovedTools.contains(tool) {
          return await canAskForApproval()
        }
        if LensToolCatalog.coreDatabaseReadTools.contains(tool) {
          return await self?.answersDatabaseReads() == true
        }
        if LensToolCatalog.coreApprovedDatabaseTools.contains(tool) {
          guard await self?.hasAppSession == false else { return false }
          guard await canAskForApproval() else { return false }
          return await self?.answersDatabaseReads() == true
        }
        if LensToolCatalog.coreDatabaseWriteTools.contains(tool) {
          guard await self?.answersDatabaseReads() == true else { return false }
          return await self?.writableStores() != nil
        }
        return false
      }) { [weak self] tool, arguments, client in
        guard let session = await self?.appSession else { return nil }
        return await session.callTool(tool, arguments: arguments, client: client) ?? .appRequired(tool)
      },
    )
  }

  public func stop() {
    usage?.stop()
    trafficVariables?.stop()
    watchdog.stop()
    idleCheck?.cancel()
    idleCheck = nil
    clientWatch?.cancel()
    clientWatch = nil
    server?.stop()
    server = nil
  }

  public func telemetrySettingsChanged() {
    usage?.settingsChanged()
  }

  public func saveUsage() {
    usage?.stop()
  }

  private func startCounting() {
    guard let usage else { return }
    let coordinator = coordinator
    usage.activeSpaceID = { coordinator.activeSpaceID }
    usage.isAgentRule = { coordinator.agentRuleIDs.contains($0) }
    usage.deviceTargets = { coordinator.activeDeviceTargets }
    usage.spaceAccess = spaceAccess
    coordinator.trafficStore.usageObserver = { [weak usage] traffic in usage?.record(traffic) }
    usage.start()
  }

  private func callObserver() -> MCPSocketServer.CallObserver? {
    guard let usage else { return nil }
    return { tool, client, failed in
      Task { @MainActor in usage.recordCall(tool: tool, client: client, failed: failed) }
    }
  }

  public func mcpSettingsChanged() {
    let enabled = switches.isEnabled()
    guard let server else { return }
    Task { await server.setAcceptsAgents(enabled) }
    publishAccess()
    approval.reload()
  }

  private func publishAccess() {
    guard let server else { return }
    let access = ToolAccess(control: switches.allowsControl(), fullTools: switches.offersFullTools())
    Task { await server.setAccess(access) }
  }

  private func savedProxyConfiguration() -> ProxyConfiguration? {
    try? database?.read { db in
      try ConfigurationRecord.find(1).fetchOne(db)?.toProxyConfiguration()
    }
  }

  private func answersDatabaseReads() async -> Bool {
    guard let database else { return false }
    let activeSpace = try? await database.read { db in
      try ConfigurationRecord.find(1).fetchOne(db)?.activeSpaceId ?? Space.defaultID
    }
    guard let activeSpace else { return false }
    guard let spaceAccess else { return true }
    return await spaceAccess.access(activeSpace) != .unavailable
  }

  private var hasAppSession: Bool {
    appSession != nil
  }

  func variableUpdatesIdle() async {
    await trafficVariables?.idle()
  }

  private func writableStores() async -> PersistenceManager? {
    guard appSession == nil, let writes else { return nil }
    return await writes()
  }

  private func readRules() {
    guard let databasePath, FileManager.default.fileExists(atPath: databasePath) else { return }
    do {
      var configuration = Configuration()
      configuration.readonly = true
      let database = try DatabasePool(path: databasePath, configuration: configuration)
      self.database = database
      coordinator.readRules(from: database)
      let activeSpace = try database.read { db in
        try ConfigurationRecord.find(1).fetchOne(db)?.activeSpaceId
      } ?? Space.defaultID
      coordinator.rulesChanged(inSpace: activeSpace)
    } catch {
      Self.log.error("Couldn't open the database read-only: \(error, privacy: .public)")
    }
  }

  private func trackedAppSessions() -> MCPSocketServer.AppSessionHandler {
    let coordinator = coordinator
    return { [weak self] incoming, send in
      Task { @MainActor in
        let session = CoreAppSession(
          core: coordinator,
          send: send,
          clients: { [weak self] in await self?.server?.clientUpdates ?? AsyncStream { $0.finish() } },
          activity: self?.activity,
          sync: self?.sync,
          sharing: self?.sharing,
          syncFollowed: self?.syncFollowed,
        )
        self?.appSessions += 1
        self?.appSession = session
        coordinator.isAttended = true
        self?.trafficVariables?.stop()
        await self?.control.endRecordingForApp()
        await self?.syncFollowed?(false)
        await session.run(incoming)
        self?.appSessions -= 1
        coordinator.isAttended = (self?.appSessions ?? 0) > 0
        if self?.appSession === session {
          self?.appSession = nil
          coordinator.recordingStateChanged(false)
        }
        if self?.appSessions == 0, self?.server != nil {
          self?.trafficVariables?.start()
        }
        self?.idleSince = .now
      }
    }
  }

  private func checkIdle() async {
    let agents = await server?.connectedClients().count ?? 0
    let busy = appSessions > 0 || agents > 0 || coordinator.boundEndpoint != nil || coordinator.isRecordingSession
    if busy {
      idleSince = .now
      return
    }
    guard ContinuousClock.now - idleSince >= idleTimeout else { return }
    let timeout = idleTimeout
    Self.log.notice("Idle for \(timeout, privacy: .public); quitting")
    stop()
    onIdle?()
  }
}

struct CoreSnapshots: TrafficSnapshotProvider {
  let coordinator: ProxyCoordinator
  let appVersion: String

  func snapshot() async -> TrafficSnapshot {
    await MainActor.run {
      let store = coordinator.trafficStore
      let endpoint = coordinator.effectiveEndpoint
      var status = LensStatus(
        appVersion: appVersion,
        isProxyRunning: endpoint != nil,
        proxyEndpoint: endpoint.map { "\($0.host):\($0.port)" },
        isCapturePaused: store.isPaused,
        isRecording: coordinator.isRecordingSession,
        captureLimitBytes: coordinator.activeConfiguration?.maxBodyCaptureSize
          ?? ProxyConfiguration().maxBodyCaptureSize,
        pausedBreakpoints: coordinator.breakpointEngine.activeInterceptions.count,
      )
      status.isSystemProxyOn = endpoint.map(MacSystemProxy.points(at:)) ?? false
      status.peopleBreakpointsPassThrough = !coordinator.isAttended
      status.inspectedHosts = coordinator.inspectedHosts
      return TrafficSnapshot(
        status: status,
        redaction: RedactionPolicy(
          isEnabled: LensPreferences.bool(LensPreferences.mcpRedactSecretsKey, default: true),
          extraHeaderNames: LensPreferences.strings(LensPreferences.mcpExtraRedactedHeadersKey),
        ),
        transactions: store.transactions.map(TransactionSnapshot.init(copying:)),
      )
    }
  }

  func version() async -> Int {
    await MainActor.run { coordinator.trafficStore.listVersion }
  }
}
