import AlertUI
import AppFeature
import AppShellClient
import BreakpointQueueClient
import BreakpointQueueFeature
import CollectionsFeature
import CommandBarFeature
import ComposableArchitecture
import DeviceStatusClient
import Foundation
import LensAccountClient
import LensCoreKit
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import LensSync
import MCPClient
import ModelCodeKit
import Observation
import ProxyConfigClient
import ProxyControlClient
import ProxyEngine
import RequestSenderClient
import RequestWindowFeature
import RulesClient
import RulesFeature
import SessionsFeature
import SetupClient
import SpaceAccessClient
import SpaceManagementClient
import SpacesFeature
import SQLiteData
import SwiftUI
import SyncClient
import ThemeUI
import ToastUI
import TrafficFeature
import TransactionDetailUI
import UpdaterClient
import WorkspaceChromeUI

actor ProxyLifecycleGate {
  private struct Waiter {
    let id: UUID
    let continuation: CheckedContinuation<Bool, Never>
  }

  private var isLocked = false
  private var waiters: [Waiter] = []

  func withLock<Value: Sendable>(
    _ operation: @MainActor @Sendable () async throws -> Value
  ) async throws -> Value {
    try await acquire()
    defer { release() }
    try Task.checkCancellation()
    return try await operation()
  }

  private func acquire() async throws {
    try Task.checkCancellation()
    guard isLocked else {
      isLocked = true
      return
    }
    let id = UUID()
    let acquired = await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        guard !Task.isCancelled else {
          continuation.resume(returning: false)
          return
        }
        waiters.append(Waiter(id: id, continuation: continuation))
      }
    } onCancel: {
      Task { await self.cancelWaiter(id) }
    }
    guard acquired else { throw CancellationError() }
  }

  private func release() {
    guard !waiters.isEmpty else {
      isLocked = false
      return
    }
    waiters.removeFirst().continuation.resume(returning: true)
  }

  private func cancelWaiter(_ id: UUID) {
    guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
    waiters.remove(at: index).continuation.resume(returning: false)
  }
}

nonisolated enum ProxyRuntimeAccessError: CatalogError {
  case unavailable

  func description(in locale: Locale) -> String {
    catalogText("The proxy is off in this test session.", in: locale)
  }
}

@Observable
@MainActor
final class AppState {
  var proxyConfiguration: ProxyConfiguration {
    didSet {
      if proxyConfiguration.inspectedHosts != oldValue.inspectedHosts {
        core.setInspectedHosts(proxyConfiguration.inspectedHosts)
      }
      do {
        try appPersistence.saveConfiguration(proxyConfiguration)
      } catch {
        persistenceNotice = .configurationNotSaved(error.localizedDescription)
      }
    }
  }

  @ObservationIgnored private var analyticsSession: ProductEvent.Session?

  var isProxyRunning: Bool = false {
    didSet {
      publishProxyStatus()
      guard oldValue != isProxyRunning else { return }
      if !isProxyRunning, let session = analyticsSession {
        analyticsSession = nil
        if session.epoch == AppTelemetry.epoch {
          AppTelemetry.track(session.completed(activity: core.proxyListener.activity))
        }
      }
    }
  }

  var routesMacTraffic: Bool = AppState.routingDefaults?.bool(forKey: AppState.routesMacTrafficKey) ?? false {
    didSet { Self.routingDefaults?.set(routesMacTraffic, forKey: Self.routesMacTrafficKey) }
  }

  nonisolated static let routesMacTrafficKey = "systemProxy.routesMacTraffic"

  private static let routingDefaults: UserDefaults? =
    ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil ? .standard : nil

  var isStarting: Bool = false {
    didSet { publishProxyStatus() }
  }

  var proxyStartError: ProxyStartError?

  var workspace: WorkspaceNavigation = .init() {
    didSet {
      pageKeyboard.page = workspace.selection.page
      if workspace.selection != oldValue.selection {
        pageLeft(oldValue.selection)
        closeBreakpointQueue()
      }
      if workspace.selection.trafficPage != nil {
        closeOpenedSession()
      }
    }
  }

  var selectedSidebarSection: SidebarSection {
    get { workspace.selection }
    set { workspace.selection = newValue }
  }

  var pageHistories: [UUID: PageHistory<HistoryPlace>] = [:]
  @ObservationIgnored var isRetracingSteps = false
  var isShownFromCollections = false

  func switchWorkspace(to mode: WorkspaceNavigation.Mode) {
    workspace.selection = mode == .traffic ? workspace.trafficSection : .collections
    pageKeyboard.giveToList()
  }

  var activeSpaceId: UUID {
    get { spaceStore.activeSpaceId }
    set { switchSpace(to: newValue) }
  }

  var spaces: [Space] {
    let local = spaceStore.spaces.filter { $0.id != teamWorkspace?.id }
    var teams = teamSpaces.map(\.space)
    if let active = teamWorkspace?.model.state, !teams.contains(where: { $0.id == active.id }) {
      teams.append(active.space)
    }
    return local + teams
  }

  var activeSpace: Space? {
    spaces.first { $0.id == activeSpaceId }
  }

  var isEditingTheme = false
  @ObservationIgnored var themeEditSpaceID: UUID?

  var isManagingSpaces = false {
    didSet { trafficUndo.isPageCovered = isManagingSpaces }
  }

  var isWhatsNewRequested = false

  private(set) var mutedHosts: Set<String> {
    didSet {
      guard !isApplyingMutedHostsSnapshot, mutedHosts != oldValue else { return }
      scheduleActiveSpaceRuntimeAutosave()
    }
  }

  func toggleMute(host: String) {
    let normalizedHost = MutedHostRecord.normalizedHost(host)
    guard !normalizedHost.isEmpty else { return }
    guard spaceAccessClient.workspaceMutationsAllowed() else {
      spaceAccessClient.requestRefresh(activeSpaceId)
      ruleMutationNotice = .spaceUnavailable
      return
    }
    if isHostMuted(normalizedHost) {
      mutedHosts.remove(normalizedHost)
    } else {
      mutedHosts.insert(normalizedHost)
    }
  }

  func clearMutedHosts() {
    guard spaceAccessClient.workspaceMutationsAllowed() else {
      spaceAccessClient.requestRefresh(activeSpaceId)
      ruleMutationNotice = .spaceUnavailable
      return
    }
    mutedHosts.removeAll()
  }

  func isHostMuted(_ host: String) -> Bool {
    mutedHosts.contains(MutedHostRecord.normalizedHost(host))
  }

  func shellSpacePageSnapshots() -> [UUID: ShellSpacePageSnapshot] {
    let showsTraffic = workspace.mode == .traffic
    let counts = showsTraffic ? captureRunLibrary.runCountsBySpace() : [:]
    return Dictionary(uniqueKeysWithValues: spaces.map { space in
      let isActive = space.id == activeSpaceId
      return (space.id, ShellSpacePageSnapshot(
        sessionCount: counts[space.id, default: 0],
        mutedHosts: showsTraffic ? (isActive ? mutedHosts : persistence?.loadMutedHosts(forSpace: space.id) ?? []) : [],
        accentHex: theme(for: space.id).map(Self.identityColor) ?? space.colorHex,
        hostOrder: hostOrders[space.id],
      ))
    })
  }

  func dismissDetail() {
    appStore.send(.traffic(.detailDismissed))
  }

  func closeOpenedSession() {
    guard captureRunLibrary.isViewingSnapshot else { return }
    appStore.send(.traffic(.selectionChanged(nil)))
    captureRunLibrary.closeRun()
  }

  var isSessionInFront: Bool {
    selectedSidebarSection == .sessions && captureRunLibrary.isViewingSnapshot
  }

  func showInTraffic(_ transactionID: UUID) {
    let isFromCollections = selectedSidebarSection == .collections
    guard goToList(of: transactionID) else { return }
    isShownFromCollections = isFromCollections
    appStore.send(.traffic(.showRequested(transactionID)))
    bringMainWindowForward()
  }

  func bringMainWindowForward() {
    guard let mainWindow else {
      openMainWindow?()
      return
    }
    guard !mainWindow.isKeyWindow else { return }
    if mainWindow.isMiniaturized {
      mainWindow.deminiaturize(nil)
    }
    mainWindow.makeKeyAndOrderFront(nil)
  }

  func whatsNewMenuItemSelected() -> Bool {
    isWhatsNewRequested = true
    guard let mainWindow else { return false }
    if mainWindow.alphaValue > 0 {
      bringMainWindowForward()
    }
    return true
  }

  func showBreakpointQueue(at interceptionID: UUID, orderedIds: [UUID], animation: Animation? = nil) {
    selectedSidebarSection = .allTraffic
    appStore.send(.traffic(.queue(.showRequested(interceptionID, orderedIds: orderedIds))), animation: animation)
    bringMainWindowForward()
  }

  func showCollection(_ collectionID: UUID) {
    let isInView = appStore.collectionsRequest.editor == nil
      && appStore.collections.selection == .collection(collectionID)
    rememberPlace(on: .collections, unless: isInView)
    selectedSidebarSection = .collections
    appStore.send(.collections(.revealCollection(collectionID)))
    bringMainWindowForward()
  }

  func showRule(_ ruleID: UUID) {
    rememberPlace(on: .rules, unless: appStore.rules.openRuleID == ruleID)
    selectedSidebarSection = .rules
    appStore.send(.rules(.focusRule(ruleID)))
    bringMainWindowForward()
  }

  @ObservationIgnored weak var authSessionStore: AuthSessionStore?
  @ObservationIgnored weak var personalSyncManager: PersonalSyncManager?
  @ObservationIgnored weak var spaceSharingManager: SpaceSharingManager?
  @ObservationIgnored var sharingRoute: SpaceSharingRoute?
  @ObservationIgnored private var syncHandOver: Task<Void, Never>?
  @ObservationIgnored private weak var syncCore: RemoteCoreClient?
  @ObservationIgnored private var storeNotifier: StoreNotifier?
  @ObservationIgnored private var coreActivation: Task<Void, Never>?
  @ObservationIgnored private var coreTransition: Task<Void, Never>?

  let coordinator: ProxyCoordinator
  @ObservationIgnored let persistence: PersistenceManager?
  private(set) var core: any CoreClient
  var usesInProcessCore: Bool {
    core === coordinator
  }

  let trafficMirror: TrafficStore = .init()
  let trafficContentSearch: TrafficContentSearch = .init()
  let trafficPlaces: TrafficPlaces = .init()
  let breakpointMirror: BreakpointEngine = .init()
  @ObservationIgnored private var trafficMirrorTask: Task<Void, Never>?
  @ObservationIgnored private(set) lazy var trafficUndo: TrafficUndo = makeTrafficUndo()
  @ObservationIgnored let rulesUndo: DeletionUndo = .init(topic: .deletedRules)
  @ObservationIgnored var devicesChosenAhead: [UUID: [RuleDevice]] = [:]
  @ObservationIgnored let collectionsUndo: DeletionUndo = .init(topic: .deletedSavedRequests)
  @ObservationIgnored let sessionsUndo: DeletionUndo = .init(topic: .changedSessions)
  @ObservationIgnored private(set) lazy var trafficVariableUpdater: TrafficVariableUpdater =
    makeTrafficVariableUpdater()
  @ObservationIgnored private var trafficVariablesTask: Task<Void, Never>?
  @ObservationIgnored private var breakpointMirrorTask: Task<Void, Never>?
  private(set) var mapLocalMatchCounts: [UUID: MapLocalMatchCount] = [:]
  @ObservationIgnored private var matchCountMirrorTask: Task<Void, Never>?
  private(set) var proxyDevices: ProxyDevices = .init()
  @ObservationIgnored private var proxyDevicesTask: Task<Void, Never>?
  @ObservationIgnored private let devicePrompt: ProxyDevicePrompt = .init()
  @ObservationIgnored private var mcpClientsTask: Task<Void, Never>?
  @ObservationIgnored private var mcpActivityTask: Task<Void, Never>?
  @ObservationIgnored private var coreLosses: [ContinuousClock.Instant] = []
  let captureRunLibrary: CaptureRunLibrary
  let hostOrders: SidebarHostOrders = .init()
  let captureRecorder: CaptureRecorder
  let systemProxyManager: SystemProxyManager
  let certificateTrustManager: CertificateTrustManager
  let simulatorCertManager: SimulatorCertManager = .init()
  var preparedCertificate: ProxyCertificate?
  let firstCaptureVerifier: FirstCaptureVerifier
  let networkMonitor: NetworkMonitor
  let persistenceHealth: PersistenceHealth
  @ObservationIgnored let spaceStore: StoreOf<SpaceFeature>

  let commandRegistry: CommandRegistry = .init()
  @ObservationIgnored private(set) lazy var commandBarStore: StoreOf<CommandBarFeature> = Store(
    initialState: CommandBarFeature.State()
  ) {
    CommandBarFeature()
  } withDependencies: { [weak self, commandRegistry] in
    $0.commandBar = commandRegistry.client { await self?.returnKeyboard(beforeCommand: $0) }
  }

  @ObservationIgnored var commandBarOrigin: CommandBarOrigin?

  let accountStore: AccountStore
  let trafficChat: TrafficChat = .init()
  let mcp: MCPController = .init(
    appVersion: AccountInstallation.currentAppVersion(),
    approvalPresenter: .alertPanel(),
  )

  private let appPersistence: AppPersistenceClient

  private let personalRuntime: SpaceRuntimePersistenceClient
  private var spaceRuntimePersistence: SpaceRuntimePersistenceClient {
    teamWorkspace?.runtime ?? personalRuntime
  }

  var teamSpaces: [TeamState] = [] {
    didSet { listedTeams.formUnion(teamSpaces.map(\.id)) }
  }

  private(set) var listedTeams: Set<UUID> = []
  var openedTeams: Set<UUID> = []
  private var teamThemes: TeamThemePreferences?
  private(set) var teamWorkspace: TeamWorkspace?
  @ObservationIgnored var openingTeam: Task<Void, Never>?
  @ObservationIgnored private let spaceAccessClient: SpaceAccessClient
  @ObservationIgnored private let runtimeAutosaveDelay: Duration
  @ObservationIgnored private let runtimeDebouncer: ChangeDebouncer = .init()
  @ObservationIgnored private let proxyLifecycleGate: ProxyLifecycleGate = .init()
  @ObservationIgnored private let canStartProxy: @MainActor @Sendable () -> Bool
  @ObservationIgnored private var isApplyingMutedHostsSnapshot = false
  @ObservationIgnored private var pendingMutedHostsAutosave: (spaceID: UUID, hosts: Set<String>)?
  @ObservationIgnored private var workspaceMutationGenerationBySpaceID: [UUID: UInt] = [:]
  @ObservationIgnored private var pendingSystemProxyRebindEndpoint: ProxyEndpoint?
  @ObservationIgnored private var systemProxyRebindTask: Task<Void, Never>?
  private var ruleMutationNotice: WorkspaceMutationNotice?
  private(set) var persistenceNotice: PersistenceNotice?
  private(set) var ruleTree: RuleTree = .init(folders: [], rules: [])
  private(set) var activeRules: ActiveSpaceRules = .init()
  private(set) var teamUserID: UUID?
  var profile: LensProfile?
  var pendingTeamInvite: TeamInvite?
  private(set) var teamPin: TeamPin?

  func teamAccountChanged(_ state: AuthSessionState, preferences: UserDefaults = .standard) {
    let previous = teamUserID
    switch state {
    case let .authenticated(identity): teamUserID = identity.userID
    case let .offline(account): teamUserID = account.identity.userID
    default: teamUserID = nil
    }
    if previous != teamUserID {
      openingTeam?.cancel()
      if previous != nil {
        pendingTeamInvite = nil
      }
      profile = nil
      teamSpaces = []
      teamThemes = nil
      openedTeams = teamUserID.map { TeamWorkspace.opened(by: $0, in: preferences) } ?? []
      if let user = teamUserID, let server = try? SupabaseAuthConfiguration.resolve().baseURL.absoluteString {
        teamThemes = TeamThemePreferences(preferences: preferences, server: server, user: user)
      }
      if teamWorkspace != nil {
        leaveTeam(for: Space.defaultID)
      }
    }
    if teamUserID != nil {
      Task { [weak self] in await self?.refreshTeamSpaces() }
      Task { [weak self] in await self?.refreshProfile() }
    }
    readTeamPin()
    core.setTeamUser(teamUserID)
  }

  func readTeamPin() {
    guard let teamUserID, let persistence else {
      teamPin = nil
      return
    }
    let space = activeSpaceId
    teamPin = try? persistence.database.read { db in try TeamPin.read(space: space, user: teamUserID, db: db) }
  }

  func applyTeamPin(_ pin: TeamPin?, in space: UUID, user: UUID) throws {
    guard let persistence, activeSpaceId == space, teamUserID == user else { throw CancellationError() }
    try persistence.setTeamPin(pin, space: space, user: user)
    teamPin = pin
    core.rulesChanged(inSpace: space)
  }

  @ObservationIgnored private var agentFolderCreations: [UUID: Task<UUID?, Never>] = [:]

  deinit {
    trafficVariablesTask?.cancel()
    trafficMirrorTask?.cancel()
    breakpointMirrorTask?.cancel()
    matchCountMirrorTask?.cancel()
    proxyDevicesTask?.cancel()
  }

  private func followCore() {
    trafficMirrorTask?.cancel()
    breakpointMirrorTask?.cancel()
    let core = core
    trafficMirrorTask = Task { [trafficMirror, weak self] in
      for await batch in core.trafficBatches() {
        trafficMirror.apply(batch)
        if self?.analyticsSession?.mirrored == false, self?.core === core {
          self?.analyticsSession?.observe(batch)
        }
        self?.trafficVariablesSaw(batch)
        self?.repeatMayHaveArrived()
      }
    }
    breakpointMirror.clearMirror()
    breakpointMirrorTask = Task { [breakpointMirror] in
      for await snapshot in core.breakpointQueue() where !Task.isCancelled {
        breakpointMirror.applyMirror(snapshot)
      }
      if !Task.isCancelled {
        breakpointMirror.clearMirror()
      }
    }
    matchCountMirrorTask?.cancel()
    matchCountMirrorTask = Task { [weak self] in
      for await counts in core.mapLocalMatchCounts() where self?.mapLocalMatchCounts != counts {
        self?.mapLocalMatchCounts = counts
      }
    }
    proxyDevicesTask?.cancel()
    proxyDevicesTask = Task { [weak self] in
      for await devices in core.proxyDevices() where !Task.isCancelled {
        self?.proxyDevicesChanged(devices)
      }
      if !Task.isCancelled {
        self?.proxyDevicesChanged(ProxyDevices())
      }
    }
  }

  private func proxyDevicesChanged(_ devices: ProxyDevices) {
    if proxyDevices != devices {
      proxyDevices = devices
    }
    devicePrompt.ask(about: devices.waiting) { [weak self] device, allows in
      self?.core.answerProxyDevice(device.address, allows: allows)
    }
  }

  func attach(core newCore: any CoreClient) {
    if core !== newCore {
      analyticsSession = nil
      trafficUndo.forget()
    }
    core = newCore
    followCore()
    newCore.setTeamUser(teamUserID)
    notifyCore()
    newCore.recordingStateChanged(captureRecorder.isRecording)
    firstCaptureVerifier.coreChanged()
    let isRunning = newCore.proxyListener.isRunning
    if isProxyRunning != isRunning {
      isProxyRunning = isRunning
    }
  }

  func attachRemoteCore(_ remote: RemoteCoreClient, reconnectingWith connector: CoreConnector? = nil) {
    if let store = connector?.connectStore() {
      handOver(to: remote, store: store)
    } else {
      routeWrites(through: nil)
      takeSyncBack()
    }
    mcp.servesSocket = false
    if usesInProcessCore, coordinator.boundEndpoint != nil {
      Task { [coordinator] in try? await coordinator.stopProxy() }
    }
    attach(core: remote)
    remote.serveToolCalls { [weak self] call in
      guard let toolbox = self?.mcp.toolbox else { return .error("Lens is not ready. Try again in a moment.") }
      return await toolbox.call(call.tool, arguments: call.arguments, client: call.client)
    }
    mcpClientsTask?.cancel()
    mcpClientsTask = Task { [mcp] in
      for await clients in remote.mcpClients() {
        mcp.showClients(clients)
      }
    }
    mcpActivityTask?.cancel()
    mcpActivityTask = Task { [mcp] in
      for await entries in remote.mcpActivity() {
        mcp.showCoreActivity(entries)
      }
    }
    remote.onDisconnect = { [weak self, weak remote] in
      guard let self, let remote, core === remote else { return }
      coreDisconnected()
      guard let connector else {
        takeSyncBack()
        return
      }
      coreTransition = Task { await self.reconnectToCore(using: connector) }
    }
  }

  func routeWrites(through channel: StoreChannel?, onFailure: (@MainActor () -> Void)? = nil) {
    guard let persistence else { return }
    guard let channel else {
      persistence.remote = nil
      return
    }
    let notifier = StoreNotifier(database: persistence.database)
    storeNotifier = notifier
    let route = persistence.route
    persistence.remote = { command in
      let reply = channel.send(command)
      if !channel.isConnected {
        route.set(nil)
        if let onFailure {
          Task { @MainActor in onFailure() }
        }
      }
      notifier.noteWrite()
      return reply
    }
  }

  private func handOver(to remote: RemoteCoreClient, store: StoreChannel) {
    let earlier = syncHandOver
    syncHandOver = Task { [weak self] in
      await earlier?.value
      let sync = await remote.syncClient()
      let sharing = await remote.sharingClient()
      guard let self, core === remote else { return }
      guard let manager = personalSyncManager else {
        routeWrites(through: store)
        return
      }
      guard let sync, let sharing else {
        routeWrites(through: nil)
        await takeBack(from: nil)
        return
      }
      await manager.follow(sync) { [weak self] in self?.storeNotifier?.noteWrite() }
      sharingRoute?.remote = sharing
      syncCore = remote
      await remote.setSyncFollowed(true)
      guard core === remote else { return }
      routeWrites(through: store) { [weak self] in self?.takeSyncBack() }
    }
  }

  private func takeSyncBack() {
    let earlier = syncHandOver
    syncHandOver = Task { [weak self] in
      await earlier?.value
      guard let self else { return }
      let core = syncCore
      syncCore = nil
      await takeBack(from: core)
    }
  }

  private func takeBack(from core: RemoteCoreClient?) async {
    sharingRoute?.remote = nil
    guard let manager = personalSyncManager, manager.isFollowingCore else { return }
    await core?.setSyncFollowed(false)
    await manager.follow(nil)
  }

  func syncHandOverSettled() async {
    await syncHandOver?.value
  }

  func beginCoreActivation(using connector: CoreConnector = .live) {
    guard coreActivation == nil else { return }
    let transition = Task { await selectLaunchCore(using: connector) }
    coreTransition = transition
    coreActivation = Task {
      await transition.value
      await syncHandOverSettled()
      activateMCP()
    }
  }

  func coreActivationSettledForSync() async {
    guard CoreConnector.coreOwnsDatabase, let coreActivation else { return }
    await coreActivation.value
  }

  private func selectLaunchCore(using connector: CoreConnector) async {
    let start = ContinuousClock.now
    let staysInProcess = UserDefaults.standard.bool(forKey: "core.inProcess")
      || ProcessInfo.processInfo.environment["LENS_IN_PROCESS_CORE"] != nil
    defer {
      coreTransition = nil
      AppTelemetry.track(.activation(
        local: usesInProcessCore,
        reconnect: false,
        fallback: !staysInProcess && usesInProcessCore,
        since: start,
      ))
    }
    if !staysInProcess, let remote = await connector.connectToCore() {
      attachRemoteCore(remote, reconnectingWith: connector)
    }
  }

  private func reconnectToCore(using connector: CoreConnector) async {
    let start = ContinuousClock.now
    defer {
      coreTransition = nil
      AppTelemetry.track(.activation(local: usesInProcessCore, reconnect: true, fallback: usesInProcessCore, since: start))
    }
    let now = ContinuousClock.now
    coreLosses = coreLosses.filter { now - $0 < .seconds(60) } + [now]
    if coreLosses.count < 3, let remote = await connector.reconnectToCore() {
      attachRemoteCore(remote, reconnectingWith: connector)
      return
    }
    mcpClientsTask?.cancel()
    mcpClientsTask = nil
    mcpActivityTask?.cancel()
    mcpActivityTask = nil
    routeWrites(through: nil)
    takeSyncBack()
    attach(core: coordinator)
    mcp.servesSocket = true
    mcp.showCoreActivity([])
  }

  private func coreDisconnected() {
    trafficUndo.forget()
    routeWrites(through: nil)
    guard isProxyRunning else { return }
    isProxyRunning = false
    Task { _ = await disableSystemProxy() }
  }

  func loadBodies(of transaction: HttpTransaction) async {
    for _ in 0 ..< 3 where !transaction.bodiesLoaded {
      guard let bodies = await core.bodies(for: transaction.id) else { return }
      if trafficMirror.attachBodies(bodies, to: transaction.id) {
        return
      }
      await Task.yield()
    }
  }

  var trafficBodyLoader: TrafficBodyLoader {
    TrafficBodyLoader { [weak self] transaction in await self?.loadBodies(of: transaction) }
  }

  init(
    configuration: ProxyConfiguration = ProxyConfiguration(),
    breakpointRules: [BreakpointRule] = [],
    mapLocalRules: [MapLocalRule] = [],
    rewriteRules: [RewriteRule] = [],
    mutedHosts: Set<String> = [],
    spaces: [Space] = [.makeDefault()],
    activeSpaceId: UUID = Space.defaultID,
    persistence: PersistenceManager? = nil,
    persistenceHealth: PersistenceHealth = .init(mode: .persistent),
    spaceAccess: SpaceAccessClient = .personal,
    runtimeAutosaveDelay: Duration = .milliseconds(500),
    accountStore: AccountStore = .init(),
    canStartProxy: @escaping @MainActor @Sendable () -> Bool = { true },
    coordinator: ProxyCoordinator? = nil,
    systemProxyManager: SystemProxyManager = .init(),
    certificateTrustManager: CertificateTrustManager = .init(),
    appPersistence: AppPersistenceClient? = nil,
    spacePersistence: SpacePersistenceClient? = nil,
    spaceRuntimePersistence: SpaceRuntimePersistenceClient? = nil,
  ) {
    proxyConfiguration = configuration
    self.mutedHosts = mutedHosts
    let spaceAccess = spaceAccess.includingTeams(appStateOwner)
    spaceAccessClient = spaceAccess
    self.runtimeAutosaveDelay = runtimeAutosaveDelay
    self.accountStore = accountStore
    self.canStartProxy = canStartProxy
    self.persistence = persistence
    self.appPersistence = appPersistence ?? AppPersistenceClient(persistence: persistence)
    personalRuntime = spaceRuntimePersistence ?? SpaceRuntimePersistenceClient(persistence: persistence)
    self.systemProxyManager = systemProxyManager
    self.certificateTrustManager = certificateTrustManager
    self.persistenceHealth = persistenceHealth
    captureRunLibrary = CaptureRunLibrary(captureStore: persistence?.captureStore)
    captureRecorder = CaptureRecorder(captureStore: persistence?.captureStore)
    captureRecorder.recoverDanglingRuns()
    var initialSpaceState = SpaceFeature.State(activeSpaceId: activeSpaceId, spaces: spaces)
    networkMonitor = NetworkMonitor()
    let resolvedCoordinator = coordinator ?? ProxyCoordinator(configuration: configuration)
    self.coordinator = resolvedCoordinator
    core = resolvedCoordinator
    #if DEBUG
    let firstCaptureVerifier = OnboardingVerificationFixture.active?.makeVerifier()
      ?? FirstCaptureVerifier()
    #else
    let firstCaptureVerifier = FirstCaptureVerifier()
    #endif
    self.firstCaptureVerifier = firstCaptureVerifier
    resolvedCoordinator.setRules(breakpoints: breakpointRules, mapLocal: mapLocalRules, rewrite: rewriteRules)
    activeRules = ActiveSpaceRules(breakpoints: breakpointRules, mapLocal: mapLocalRules, rewrite: rewriteRules)
    if let persistence {
      resolvedCoordinator.readRules(from: persistence.database)
    }
    if let persistence {
      let decoder = JSONDecoder()
      let persistedThemes: [UUID: ThemeManager.ThemeSnapshot] = persistence.loadSpaceThemes().reduce(into: [:]) { result, entry in
        if let snapshot = try? decoder.decode(ThemeManager.ThemeSnapshot.self, from: entry.value) {
          result[entry.key] = snapshot
        }
      }
      initialSpaceState.spaceThemes = persistedThemes.filter { initialSpaceState.containsSpace($0.key) }
    }
    @Shared(.activeSpaceID) var sharedActiveSpaceID
    $sharedActiveSpaceID.withLock { $0 = initialSpaceState.activeSpaceId }
    let requestSender = RequestSenderClient { [appStateOwner] request, appliesRules, transactionID in
      guard let appState = appStateOwner.appState else { return String(localized: "Lens is not ready.") }
      let failure = await appState.core.sendRequest(request, appliesRules: appliesRules, transactionID: transactionID)
      return failure.map(FailureReason.localized)
    } response: { [appStateOwner] transactionID in
      guard let core = appStateOwner.appState?.core else { return nil }
      return await CapturedResponse.awaiting(transactionID, from: core)
    } cancel: { [appStateOwner] transactionID in
      appStateOwner.appState?.core.cancelSend(transactionID)
    }
    var initialAppState = AppFeature.State()
    initialAppState.spaces = initialSpaceState
    initialAppState.sessions.spaceId = initialSpaceState.activeSpaceId
    let resolvedSpacePersistence = spacePersistence ?? SpacePersistenceClient(persistence: persistence)
    rulesClient = RulesClient.live(appStateOwner)
    let rulesClient = rulesClient
    appStore = Store(initialState: initialAppState) { [appStateOwner] in
      AppFeature(recordUse: AppTelemetry.record) { values in
        MainActor.assumeIsolated { appStateOwner.appState?.routeTeamDependencies(&values) }
      }
    } withDependencies: { [appStateOwner] in
      $0.spaceAccess = spaceAccess
      $0.spacePersistence = resolvedSpacePersistence
      $0.requestSender = requestSender
      $0.proxyControl = ProxyControlClient { await appStateOwner.appState?.startProxyForRequestWindow() }
      $0.breakpointQueue = BreakpointQueueClient { appStateOwner.appState?.answerBreakpoints($0) }
      #if DEBUG
      if RuleFilterQAFixture.usesComparisonFixture {
        $0.proxyControl = ProxyControlClient { nil }
        $0.requestSender = RequestSenderClient { [appStateOwner] request, _, id in
          guard let appState = appStateOwner.appState else { return String(localized: "Lens is not ready.") }
          return await RuleFilterQAFixture.recordComparison(request, id: id, in: appState.coordinator.trafficStore)
        } response: { _ in nil } cancel: { _ in }
      }
      #endif
      $0.appShell = AppShellClient(
        openSession: { appStateOwner.appState?.openSession($0) },
        editSessionDetails: { appStateOwner.appState?.editingSession = $0 },
        sessionDeleted: { appStateOwner.appState?.sessionDeleted($0) },
        saveCapture: { appStateOwner.appState?.beginCaptureSave() },
        showTraffic: { appStateOwner.appState?.showLiveTraffic() },
        beginRecording: { appStateOwner.appState?.beginRecordingSetup() },
        stopRecording: { await appStateOwner.appState?.stopRecording() },
        repeatIsHidden: { appStateOwner.appState?.repeatIsHidden($0) },
        repeatFailed: { appStateOwner.appState?.repeatFailed($0) },
        copyCURL: { TransactionCopyService.copyCURL($0, notSet: $1) },
        savedRequestSent: { appStateOwner.appState?.savedRequestSent($0, statusCode: $1, transactionID: $2) },
        importRefused: { appStateOwner.appState?.importRefused() },
        importHadProblems: { appStateOwner.appState?.importHadProblems($0) },
        requestsImported: { appStateOwner.appState?.requestsImported($0, into: $1) },
        environmentImported: { appStateOwner.appState?.environmentImported($0) },
        showRequestWindow: { appStateOwner.appState?.requestWindow?.show() },
        closeRequestWindow: { appStateOwner.appState?.requestWindow?.close() },
      )
      $0.rules = rulesClient
      $0.deletedRequests = .live(appStateOwner)
      $0.sessionUndo = .live(appStateOwner)
      $0.setup = SetupClient.live(appStateOwner)
      $0.proxyConfig = ProxyConfigClient.live(appStateOwner)
      $0.updater = .sparkle(appStateOwner)
      $0.mcp = MCPClient.live(appStateOwner)
      $0.lensAccount = LensAccountClient.live(appStateOwner)
      $0.sync = SyncClient.live(appStateOwner)
      $0.deviceStatus = DeviceStatusClient.live(appStateOwner)
      $0.spaceManagement = SpaceManagementClient.live(appStateOwner)
      $0.harExport = HARExportClient { runID in
        guard let appState = appStateOwner.appState else { throw CancellationError() }
        return try appState.harExport(runID: runID)
      }
      $0.harImport = HARImportClient { url, spaceID in
        guard let appState = appStateOwner.appState else { throw CancellationError() }
        return try await appState.importHAR(from: url, spaceId: spaceID)
      }
    }
    spaceStore = appStore.scope(state: \.spaces, action: \.spaces)
    appStateOwner.appState = self
    networkMonitor.pathDidChange = { [weak self] in
      self?.handleNetworkPathChange()
    }
    self.systemProxyManager.refreshEndpointAfterWake = { [weak self] in
      guard let self else { return }
      await refreshSystemProxyAfterWake()
    }
    #if DEBUG
    if ProcessInfo.processInfo.environment["LENS_THEME_EDITOR"] != nil {
      isEditingTheme = true
    }
    if ProcessInfo.processInfo.environment["LENS_MANAGE_SPACES"] != nil {
      isManagingSpaces = true
    }
    #endif
    followCore()
    trafficVariablesTask = Task { [weak self] in await self?.followTrafficVariables() }
    captureRecorder.onRecordingChange = { [weak self] in self?.core.recordingStateChanged($0) }
    firstCaptureVerifier.watchProbe = { [weak self] matcher in
      self?.core.watchProbe(matcher) ?? AsyncStream { $0.finish() }
    }
    applyRuleFolders()
  }

  var workspaceMutationNotice: WorkspaceMutationNotice? {
    ruleMutationNotice ?? spaceStore.mutationNotice
  }

  var isWorkspaceMutationNoticePresented: Bool {
    get { workspaceMutationNotice != nil }
    set {
      if !newValue {
        dismissWorkspaceMutationNotice()
      }
    }
  }

  var isPersistenceNoticePresented: Bool {
    get { persistenceNotice != nil }
    set {
      if !newValue {
        dismissPersistenceNotice()
      }
    }
  }

  func spaceAccess(for spaceId: UUID) -> SpaceAccess {
    spaceAccessClient.access(spaceId)
  }

  func dismissWorkspaceMutationNotice() {
    ruleMutationNotice = nil
    spaceStore.send(.mutationNoticeDismissed)
  }

  func dismissPersistenceNotice() {
    persistenceNotice = nil
  }

  func persistBreakpointRules(_ rules: [BreakpointRule], forSpace spaceId: UUID) async {
    await replaceBreakpointRules(rules, forSpace: spaceId)
  }

  func persistConfiguration(_ configuration: ProxyConfiguration) {
    do {
      try appPersistence.saveConfiguration(configuration)
    } catch {
      persistenceNotice = .configurationNotSaved(error.localizedDescription)
    }
  }

  func persistMapLocalRules(_ rules: [MapLocalRule], forSpace spaceId: UUID) async {
    await replaceMapLocalRules(rules, forSpace: spaceId)
  }

  func persistMutedHosts(_ hosts: Set<String>, forSpace spaceId: UUID) {
    guard spaceAccessClient.workspaceMutationsAllowed() else {
      spaceAccessClient.requestRefresh(spaceId)
      ruleMutationNotice = .spaceUnavailable
      return
    }
    do {
      try appPersistence.saveMutedHosts(hosts, spaceId)
    } catch {
      persistenceNotice = .mutedHostsNotSaved(error.localizedDescription)
    }
  }

  func persistRewriteRules(_ rules: [RewriteRule], forSpace spaceId: UUID) async {
    await replaceRewriteRules(rules, forSpace: spaceId)
  }

  func committedRules(
    forSpace spaceId: UUID
  ) -> (breakpoints: [BreakpointRule], mapLocal: [MapLocalRule], rewrite: [RewriteRule])? {
    if spaceId == activeSpaceId {
      return (activeRules.breakpoints, activeRules.mapLocal, activeRules.rewrite)
    }
    do {
      return try (
        spaceRuntimePersistence.reloadBreakpointRules(spaceId),
        spaceRuntimePersistence.reloadMapLocalRules(spaceId),
        spaceRuntimePersistence.reloadRewriteRules(spaceId),
      )
    } catch {
      return nil
    }
  }

  @discardableResult
  func replaceBreakpointRules(_ rules: [BreakpointRule], forSpace spaceId: UUID) async -> Bool {
    let generation = beginWorkspaceMutation(for: spaceId)
    guard workspaceMutationIsAllowed(for: spaceId, reload: reloadBreakpointRules) else { return false }
    do {
      let committed = try spaceRuntimePersistence.replaceBreakpointRules(rules, spaceId)
      try teamWorkspace?.rulesCommitted()
      if activeSpaceId == spaceId {
        setActiveRules(breakpoints: committed)
        applyRuleFolders()
      }
      ruleMutationNotice = nil
      guard await sharedWorkspaceMutationSettled(spaceId, generation: generation) else { return false }
      return true
    } catch {
      handleWorkspaceMutationFailure(error, for: spaceId, reload: reloadBreakpointRules)
      return false
    }
  }

  @discardableResult
  func replaceMapLocalRules(_ rules: [MapLocalRule], forSpace spaceId: UUID) async -> Bool {
    let generation = beginWorkspaceMutation(for: spaceId)
    guard workspaceMutationIsAllowed(for: spaceId, reload: reloadMapLocalRules) else { return false }
    do {
      let disabled = Set(activeRules.mapLocal.lazy.filter { !$0.isEnabled }.map(\.id))
      let committed = try spaceRuntimePersistence.replaceMapLocalRules(rules, spaceId)
      try teamWorkspace?.rulesCommitted()
      if activeSpaceId == spaceId {
        setActiveRules(mapLocal: committed)
        applyRuleFolders()
      }
      ruleMutationNotice = nil
      guard await sharedWorkspaceMutationSettled(spaceId, generation: generation) else { return false }
      if activeSpaceId == spaceId, committed.contains(where: { $0.isEnabled && disabled.contains($0.id) }) {
        AppTelemetry.record(.mapLocalEnabled)
      }
      return true
    } catch {
      handleWorkspaceMutationFailure(error, for: spaceId, reload: reloadMapLocalRules)
      return false
    }
  }

  @discardableResult
  func replaceRewriteRules(_ rules: [RewriteRule], forSpace spaceId: UUID) async -> Bool {
    let generation = beginWorkspaceMutation(for: spaceId)
    guard workspaceMutationIsAllowed(for: spaceId, reload: reloadRewriteRules) else { return false }
    do {
      let committed = try spaceRuntimePersistence.replaceRewriteRules(rules, spaceId)
      try teamWorkspace?.rulesCommitted()
      if activeSpaceId == spaceId {
        setActiveRules(rewrite: committed)
        applyRuleFolders()
      }
      ruleMutationNotice = nil
      guard await sharedWorkspaceMutationSettled(spaceId, generation: generation) else { return false }
      return true
    } catch {
      handleWorkspaceMutationFailure(error, for: spaceId, reload: reloadRewriteRules)
      return false
    }
  }

  func mapLocalSchemas(inSpace spaceId: UUID) -> [UUID: ModelSchema] {
    let stored = (try? spaceRuntimePersistence.mapLocalSchemas(spaceId)) ?? [:]
    return stored.compactMapValues { try? JSONDecoder().decode(ModelSchema.self, from: $0) }
  }

  func mapLocalSchema(forRule ruleId: UUID) -> ModelSchema? {
    guard let stored = try? spaceRuntimePersistence.mapLocalSchema(ruleId) else { return nil }
    return try? JSONDecoder().decode(ModelSchema.self, from: stored)
  }

  func saveMapLocalSchemas(_ schemas: [UUID: ModelSchema?], inSpace spaceId: UUID) -> Bool {
    do {
      let encoder = JSONEncoder()
      try spaceRuntimePersistence.setMapLocalSchemas(schemas.mapValues { try $0.map(encoder.encode) }, spaceId)
      try teamWorkspace?.rulesCommitted()
      return true
    } catch {
      return false
    }
  }

  @discardableResult
  func setMapLocalFileBinding(
    _ localPath: String?,
    forRule ruleId: UUID,
    inSpace spaceId: UUID,
  ) -> Bool {
    guard spaceAccessClient.workspaceMutationsAllowed() else {
      spaceAccessClient.requestRefresh(spaceId)
      ruleMutationNotice = .spaceUnavailable
      return false
    }
    do {
      let committed = try spaceRuntimePersistence.setMapLocalFileBinding(localPath, ruleId, spaceId)
      if
        activeSpaceId == spaceId,
        let index = activeRules.mapLocal.firstIndex(where: { $0.id == ruleId }) {
        var rules = activeRules.mapLocal
        rules[index] = committed
        setActiveRules(mapLocal: rules)
        applyRuleFolders()
      }
      ruleMutationNotice = nil
      return true
    } catch {
      handleWorkspaceMutationFailure(error, for: spaceId, reload: reloadMapLocalRules)
      return false
    }
  }

  private func workspaceMutationIsAllowed(
    for spaceId: UUID,
    reload: (UUID) throws -> Void,
  ) -> Bool {
    if let team = teamWorkspace {
      guard team.id == spaceId else { return false }
      if team.access == .viewer {
        return true
      }
    }
    let access = spaceAccessClient.access(spaceId)
    guard access.canPersistWorkspaceChanges else {
      spaceAccessClient.requestRefresh(spaceId)
      do {
        try reload(spaceId)
      } catch {
        ruleMutationNotice = .persistenceFailure(error)
        return false
      }
      ruleMutationNotice = access == .viewer ? .accessChangedToViewer : .spaceUnavailable
      return false
    }
    return true
  }

  private func beginWorkspaceMutation(for spaceId: UUID) -> UInt {
    let generation = (workspaceMutationGenerationBySpaceID[spaceId] ?? 0) &+ 1
    workspaceMutationGenerationBySpaceID[spaceId] = generation
    return generation
  }

  func sharedWorkspaceChangeRefusal(in spaceId: UUID) async -> String? {
    guard spaceAccessClient.access(spaceId).isShared else { return nil }
    let settlement = await spaceAccessClient.workspaceMutationCommitted(spaceId)
    switch settlement {
    case let .synchronized(access):
      guard !access.canPersistWorkspaceChanges else { return nil }
      reloadWorkspaceAfterSync()
      ruleMutationNotice = access == .viewer ? .accessChangedToViewer : .spaceUnavailable
      return access == .viewer
        ? "The shared Space became read-only for you, so the change wasn't kept."
        : "The shared Space is unavailable, so the change wasn't kept."

    case .pending:
      ruleMutationNotice = .pending(settlement)
      return nil
    }
  }

  private func sharedWorkspaceMutationSettled(_ spaceId: UUID, generation: UInt) async -> Bool {
    if teamWorkspace?.id == spaceId {
      return true
    }
    guard spaceAccessClient.access(spaceId).isShared else { return true }
    let settlement = await spaceAccessClient.workspaceMutationCommitted(spaceId)
    guard workspaceMutationGenerationBySpaceID[spaceId] == generation else { return true }
    switch settlement {
    case let .synchronized(access):
      guard !access.canPersistWorkspaceChanges else {
        ruleMutationNotice = nil
        return true
      }
      reloadWorkspaceAfterSync()
      ruleMutationNotice = access == .viewer ? .accessChangedToViewer : .spaceUnavailable
      return false

    case .pending:
      ruleMutationNotice = .pending(settlement)
      return true
    }
  }

  private func handleWorkspaceMutationFailure(
    _ error: any Error,
    for spaceId: UUID,
    reload: (UUID) throws -> Void,
  ) {
    spaceAccessClient.requestRefresh(spaceId)
    do {
      try reload(spaceId)
    } catch {
      ruleMutationNotice = .persistenceFailure(error)
      return
    }
    if SpacePersistenceError.isReadOnlyRefusal(error) {
      ruleMutationNotice = .accessChangedToViewer
    } else {
      ruleMutationNotice = .persistenceFailure(error)
    }
  }

  @discardableResult
  func createRuleFolder(id: UUID, name: String, parentFolderID: UUID?) async -> Bool {
    await changeRuleTree(.createFolder(id: id, name: name, parentFolderID: parentFolderID))
  }

  @discardableResult
  func moveRuleTreeItem(_ item: RuleTree.Item, toFolder folderID: UUID?, at index: Int) async -> Bool {
    await changeRuleTree(.move(item, toFolder: folderID, at: index))
  }

  @discardableResult
  func placeRules(_ placements: [RulePlacement]) async -> Bool {
    guard !placements.isEmpty else { return true }
    return await changeRuleTree(.place(placements))
  }

  @discardableResult
  func renameRuleFolder(id: UUID, name: String) async -> Bool {
    await changeRuleTree(.renameFolder(id: id, name: name))
  }

  @discardableResult
  func setRuleFolderEnabled(id: UUID, isEnabled: Bool) async -> Bool {
    await changeRuleTree(.setFolderEnabled(id: id, isEnabled: isEnabled))
  }

  @discardableResult
  func setRuleDevices(_ devices: [RuleDevice]?, for item: RuleTree.Item) async -> Bool {
    let change = RuleTreeChange.setDevices(devices, for: item)
    guard devices != nil, ruleTree.ownDevices(of: item) != nil, teamWorkspace == nil else {
      return await changeRuleTree(change)
    }
    let spaceId = activeSpaceId
    guard spaceAccessClient.workspaceMutationsAllowed() else {
      spaceAccessClient.requestRefresh(spaceId)
      ruleMutationNotice = .spaceUnavailable
      return false
    }
    do {
      try spaceRuntimePersistence.changeRuleTree(change, spaceId)
      try reloadAllRules(for: spaceId)
      ruleMutationNotice = nil
      return true
    } catch {
      handleWorkspaceMutationFailure(error, for: spaceId, reload: reloadAllRules)
      return false
    }
  }

  @discardableResult
  func deleteRuleFolder(id: UUID) async -> Bool {
    await changeRuleTree(.delete(.folder(id)))
  }

  func rulesToRemove(_ item: RuleTree.Item) -> RemovedRules? {
    do {
      return try spaceRuntimePersistence.rulesToRemove(item, activeSpaceId)
    } catch {
      handleWorkspaceMutationFailure(error, for: activeSpaceId, reload: reloadAllRules)
      return nil
    }
  }

  func changeRuleTree(_ change: RuleTreeChange, inSpace spaceId: UUID? = nil) async -> Bool {
    let spaceId = spaceId ?? activeSpaceId
    let generation = beginWorkspaceMutation(for: spaceId)
    guard workspaceMutationIsAllowed(for: spaceId, reload: reloadAllRules) else { return false }
    let restoring =
      if case .restore = change {
        true
      } else {
        false
      }
    do {
      try spaceRuntimePersistence.changeRuleTree(change, spaceId)
      try teamWorkspace?.rulesCommitted(restoring: restoring)
      try reloadAllRules(for: spaceId)
      ruleMutationNotice = nil
      return await sharedWorkspaceMutationSettled(spaceId, generation: generation)
    } catch {
      handleWorkspaceMutationFailure(error, for: spaceId, reload: reloadAllRules)
      return false
    }
  }

  func ensureAgentFolder(inSpace spaceId: UUID? = nil) async -> UUID? {
    let spaceId = spaceId ?? activeSpaceId
    if let existing = (try? spaceRuntimePersistence.loadRuleTree(spaceId))?.agentFolderID {
      return existing
    }
    if let pending = agentFolderCreations[spaceId] {
      return await pending.value
    }
    let creation = Task { [weak self] () -> UUID? in
      guard let self else { return nil }
      guard await changeRuleTree(.createAgentFolder(id: UUID()), inSpace: spaceId) else { return nil }
      return (try? spaceRuntimePersistence.loadRuleTree(spaceId))?.agentFolderID
    }
    agentFolderCreations[spaceId] = creation
    let folderID = await creation.value
    agentFolderCreations[spaceId] = nil
    return folderID
  }

  @discardableResult
  func moveIntoAgentFolder(
    _ ruleID: UUID,
    inSpace spaceId: UUID? = nil,
    approvedByPerson: Bool = false,
  ) async -> Bool {
    let spaceId = spaceId ?? activeSpaceId
    guard
      let folderID = await ensureAgentFolder(inSpace: spaceId),
      let tree = try? spaceRuntimePersistence.loadRuleTree(spaceId), tree.rule(ruleID) != nil
    else { return false }
    if approvedByPerson, tree.folder(folderID)?.isEnabled == false {
      let root = tree.items(in: nil).filter { $0 != .rule(ruleID) }
      let place = root.firstIndex(of: .folder(folderID)) ?? root.count
      return await changeRuleTree(.move(.rule(ruleID), toFolder: nil, at: place), inSpace: spaceId)
    }
    let end = tree.items(in: folderID).filter { $0 != .rule(ruleID) }.count
    return await changeRuleTree(.move(.rule(ruleID), toFolder: folderID, at: end), inSpace: spaceId)
  }

  func isAgentRule(_ ruleID: UUID) -> Bool {
    if ruleTree.rule(ruleID) != nil {
      return ruleTree.agentRuleIDs.contains(ruleID)
    }
    return spaces.contains { space in
      space.id != activeSpaceId
        && (try? spaceRuntimePersistence.loadRuleTree(space.id))?.agentRuleIDs.contains(ruleID) == true
    }
  }

  func agentFolderSummary() -> (rules: Int, switchedOn: Int) {
    var rules = 0
    var switchedOn = 0
    for space in spaces where spaceAccess(for: space.id).canPersistWorkspaceChanges {
      guard
        let tree = try? spaceRuntimePersistence.loadRuleTree(space.id),
        let folderID = tree.agentFolderID
      else { continue }
      rules += tree.agentRuleIDs.count
      if tree.folder(folderID)?.isEnabled == true {
        switchedOn += 1
      }
    }
    return (rules, switchedOn)
  }

  func turnOffAgentFolders() async -> Int {
    var count = 0
    for space in spaces where spaceAccess(for: space.id).canPersistWorkspaceChanges {
      guard
        let tree = try? spaceRuntimePersistence.loadRuleTree(space.id),
        let folderID = tree.agentFolderID, tree.folder(folderID)?.isEnabled == true
      else { continue }
      let applying = tree.agentRuleIDs.count { id in tree.rule(id)?.isEnabled == true }
      if await changeRuleTree(.setFolderEnabled(id: folderID, isEnabled: false), inSpace: space.id) {
        count += applying
      }
    }
    return count
  }

  func migrateAgentRules(_ legacy: MCPAgentRules) async {
    for entry in legacy.entries.sorted(by: { $0.createdAt < $1.createdAt }) {
      guard
        spaces.contains(where: { $0.id == entry.spaceID }),
        spaceAccess(for: entry.spaceID).canPersistWorkspaceChanges,
        let tree = try? spaceRuntimePersistence.loadRuleTree(entry.spaceID), tree.rule(entry.ruleID) != nil
      else {
        legacy.remove(entry.ruleID)
        continue
      }
      var isInFolder = tree.agentRuleIDs.contains(entry.ruleID)
      if !isInFolder {
        isInFolder = await moveIntoAgentFolder(entry.ruleID, inSpace: entry.spaceID)
      }
      if isInFolder {
        legacy.remove(entry.ruleID)
      }
    }
  }

  private func reloadAllRules(for spaceId: UUID) throws {
    let breakpoints = try spaceRuntimePersistence.reloadBreakpointRules(spaceId)
    let mapLocal = try spaceRuntimePersistence.reloadMapLocalRules(spaceId)
    let rewrite = try spaceRuntimePersistence.reloadRewriteRules(spaceId)
    guard activeSpaceId == spaceId else { return }
    setActiveRules(breakpoints: breakpoints, mapLocal: mapLocal, rewrite: rewrite)
    applyRuleFolders()
  }

  private func applyRuleFolders() {
    readTeamPin()
    let tree: RuleTree
    do {
      tree = try spaceRuntimePersistence.loadRuleTree(activeSpaceId)
    } catch {
      activeRules.inactiveIDs = []
      if coreReadsRulesFromDatabase {
        core.rulesChanged(inSpace: activeSpaceId)
      } else {
        coordinator.applyFolderSwitches(from: nil)
      }
      ruleMutationNotice = .persistenceFailure(error)
      return
    }
    ruleTree = tree
    activeRules.inactiveIDs = Set(
      [RuleTree.Kind.breakpoint, .mapLocal, .rewrite]
        .flatMap { tree.appliedRules($0) }
        .filter { !$0.isActive }
        .map(\.id)
    )
    if teamWorkspace != nil || coreReadsRulesFromDatabase {
      notifyCore()
    } else {
      coordinator.applyFolderSwitches(from: tree)
    }
  }

  private func notifyCore() {
    guard let team = teamWorkspace, team.id == activeSpaceId, let user = teamUserID else {
      core.rulesChanged(inSpace: activeSpaceId)
      return
    }
    core.setTeamWorkspaceRules(TeamWorkspaceRules(
      user: user,
      space: team.id,
      breakpoints: activeRules.breakpoints,
      mapLocal: activeRules.mapLocal,
      rewrite: activeRules.rewrite,
      inactive: activeRules.inactiveIDs,
      devices: ruleTree.ruleDevices,
    ))
  }

  private var coreReadsRulesFromDatabase: Bool {
    !usesInProcessCore || coordinator.readsRulesFromDatabase
  }

  private func setActiveRules(
    breakpoints: [BreakpointRule]? = nil,
    mapLocal: [MapLocalRule]? = nil,
    rewrite: [RewriteRule]? = nil,
  ) {
    if let breakpoints {
      activeRules.breakpoints = breakpoints
    }
    if let mapLocal {
      activeRules.mapLocal = mapLocal
    }
    if let rewrite {
      activeRules.rewrite = rewrite
    }
    guard !coreReadsRulesFromDatabase else { return }
    coordinator.setRules(breakpoints: breakpoints, mapLocal: mapLocal, rewrite: rewrite)
  }

  private func reloadBreakpointRules(for spaceId: UUID) throws {
    let committed = try spaceRuntimePersistence.reloadBreakpointRules(spaceId)
    if activeSpaceId == spaceId {
      setActiveRules(breakpoints: committed)
      applyRuleFolders()
    }
  }

  private func reloadMapLocalRules(for spaceId: UUID) throws {
    let committed = try spaceRuntimePersistence.reloadMapLocalRules(spaceId)
    if activeSpaceId == spaceId {
      setActiveRules(mapLocal: committed)
      applyRuleFolders()
    }
  }

  private func reloadRewriteRules(for spaceId: UUID) throws {
    let committed = try spaceRuntimePersistence.reloadRewriteRules(spaceId)
    if activeSpaceId == spaceId {
      setActiveRules(rewrite: committed)
      applyRuleFolders()
    }
  }

  private func scheduleActiveSpaceRuntimeAutosave() {
    let spaceId = activeSpaceId
    let hosts = mutedHosts
    pendingMutedHostsAutosave = (spaceId, hosts)
    runtimeDebouncer.schedule(key: "space-runtime", delay: runtimeAutosaveDelay) { [weak self] in
      guard
        let self,
        let pending = pendingMutedHostsAutosave,
        pending.spaceID == spaceId,
        pending.hosts == hosts
      else { return }
      do {
        try spaceRuntimePersistence.saveMutedHosts(spaceId, hosts)
      } catch {
        persistenceNotice = .mutedHostsNotSaved(error.localizedDescription)
      }
      pendingMutedHostsAutosave = nil
    }
  }

  private func flushPendingMutedHostsAutosave() {
    guard let pendingMutedHostsAutosave else { return }
    runtimeDebouncer.cancel(key: "space-runtime")
    do {
      try spaceRuntimePersistence.saveMutedHosts(pendingMutedHostsAutosave.spaceID, pendingMutedHostsAutosave.hosts)
    } catch {
      persistenceNotice = .mutedHostsNotSaved(error.localizedDescription)
    }
    self.pendingMutedHostsAutosave = nil
  }

  private func applyMutedHostsSnapshot(_ hosts: Set<String>) {
    isApplyingMutedHostsSnapshot = true
    defer { isApplyingMutedHostsSnapshot = false }
    mutedHosts = hosts
  }

  func flushActiveSpaceRuntime() {
    runtimeDebouncer.cancel(key: "space-runtime")
    pendingMutedHostsAutosave = nil
    do {
      try spaceRuntimePersistence.saveMutedHosts(activeSpaceId, mutedHosts)
    } catch {
      persistenceNotice = .mutedHostsNotSaved(error.localizedDescription)
    }
  }

  func prepareWorkspaceForSync() {
    flushActiveSpaceRuntime()
  }

  func reloadWorkspaceAfterSync() {
    flushPendingMutedHostsAutosave()
    appPersistence.ensureDefaultSpace()
    appPersistence.normalizeWorkspaceSortOrders()

    let refreshedSpaces = appPersistence.loadSpaces()
    if let team = teamWorkspace?.model.state {
      spaceStore.send(.syncSnapshotLoaded(
        spaces: refreshedSpaces + [team.space],
        themes: spaceStore.spaceThemes,
        activeSpaceId: team.id,
      ))
      return
    }
    let resolvedSpaces = refreshedSpaces.isEmpty ? [.makeDefault()] : refreshedSpaces
    let previousActiveSpaceId = activeSpaceId
    let resolvedActiveSpaceId = resolvedSpaces.contains { $0.id == previousActiveSpaceId }
      ? previousActiveSpaceId
      : Space.defaultID

    let decoder = JSONDecoder()
    let themes: [UUID: ThemeManager.ThemeSnapshot] = appPersistence.loadSpaceThemes().reduce(into: [:]) {
      result,
      entry in
      guard let snapshot = try? decoder.decode(ThemeManager.ThemeSnapshot.self, from: entry.value) else { return }
      result[entry.key] = snapshot
    }
    spaceStore.send(.syncSnapshotLoaded(
      spaces: resolvedSpaces,
      themes: themes,
      activeSpaceId: resolvedActiveSpaceId,
    ))

    if resolvedActiveSpaceId != previousActiveSpaceId {
      do {
        try appPersistence.saveActiveSpaceId(resolvedActiveSpaceId)
      } catch {
        persistenceNotice = .activeSpaceNotSaved(error.localizedDescription)
      }
    }
    if let snapshot = spaceRuntimePersistence.load(resolvedActiveSpaceId) {
      setActiveRules(
        breakpoints: snapshot.breakpointRules,
        mapLocal: snapshot.mapLocalRules,
        rewrite: snapshot.rewriteRules,
      )
      applyRuleFolders()
      applyMutedHostsSnapshot(snapshot.mutedHosts)
    }

    guard resolvedActiveSpaceId != previousActiveSpaceId else { return }
    closeOpenedSession()
  }

  func switchSpace(to spaceId: UUID) {
    guard spaceId != activeSpaceId, spaces.contains(where: { $0.id == spaceId }) else { return }
    guard spaceAccessClient.access(spaceId) != .unavailable else {
      spaceAccessClient.requestRefresh(spaceId)
      ruleMutationNotice = .spaceUnavailable
      return
    }
    if reviewOpenRule(before: .switchSpace(spaceId)) {
      return
    }
    if spaceAccessClient.access(activeSpaceId) != .unavailable, reviewRequestTabs(before: .switchSpace(spaceId)) {
      return
    }
    applySpaceSwitch(to: spaceId)
  }

  func teamOpenFailed(_ error: any Error) {
    ruleMutationNotice = .persistenceFailure(error)
  }

  func activateTeam(_ workspace: TeamWorkspace) {
    guard let team = workspace.model.state, workspace.model.client.user == teamUserID else { return }
    flushActiveSpaceRuntime()
    let local = spaceStore.spaces.filter { $0.id != teamWorkspace?.id }
    appStore.send(.collections(.activeSpaceChanged(team.id)))
    teamWorkspace?.close()
    teamWorkspace = workspace
    teamThemes = workspace.themes
    workspace.changed = { [weak self, weak workspace] in
      guard let self, let workspace, workspace === teamWorkspace else { return }
      if workspace.model.state == nil {
        teamSpaces.removeAll { $0.id == workspace.id }
        leaveTeam(for: Space.defaultID)
        teamOpenFailed(TeamSpaceClient.Failure.denied)
        return
      }
      appStore.send(.workspaceAccessChanged(workspace.access))
      do { try reloadAllRules(for: workspace.id) } catch { teamOpenFailed(error) }
    }
    spaceStore.send(.syncSnapshotLoaded(
      spaces: local + [team.space],
      themes: spaceStore.spaceThemes,
      activeSpaceId: team.id,
    ))
    appStore.send(.workspaceAccessChanged(workspace.access))
    do { try reloadAllRules(for: team.id) } catch { teamOpenFailed(error) }
    applyMutedHostsSnapshot([])
    closeOpenedSession()
    workspace.start()
  }

  private func leaveTeam(for id: UUID) {
    guard let workspace = teamWorkspace else { return }
    flushActiveSpaceRuntime()
    appStore.send(.collections(.workspaceAccessChanged(.unavailable)))
    workspace.close()
    teamWorkspace = nil
    let local = spaceStore.spaces.filter { $0.id != workspace.id }
    spaceStore.send(.syncSnapshotLoaded(spaces: local, themes: spaceStore.spaceThemes, activeSpaceId: id))
    appStore.send(.workspaceAccessChanged(spaceAccess(for: activeSpaceId)))
    do {
      try appPersistence.saveActiveSpaceId(activeSpaceId)
    } catch { persistenceNotice = .activeSpaceNotSaved(error.localizedDescription) }
    do {
      try reloadAllRules(for: activeSpaceId)
    } catch { teamOpenFailed(error) }
    applyMutedHostsSnapshot(personalRuntime.load(activeSpaceId)?.mutedHosts ?? [])
    closeOpenedSession()
  }

  enum PendingRequestExit: Equatable {
    case switchSpace(UUID)
    case quit
  }

  var pendingRequestExit: PendingRequestExit? {
    didSet {
      if oldValue == .quit, pendingRequestExit != .quit {
        answerLogout(quits: false)
      }
      guard pendingRequestExit == nil else { return }
      requestExitQuestion = nil
      requestExitWait?.cancel()
    }
  }

  var requestExitQuestion: RequestExitQuestion?
  @ObservationIgnored var requestExitWait: Task<Void, Never>?
  var discardTabsOnQuit = false

  var editedRequestTitles: [String] {
    appStore.collectionsRequest.tabs.filter(\.editor.needsConfirmation).map(\.title)
  }

  func reviewRequestTabs(before exit: PendingRequestExit, byItself: Bool = false) -> Bool {
    if exit == .quit, mainWindow?.alphaValue == 0 {
      return askAboutEditsOverScreen(byItself: byItself)
    }
    guard let question = nextRequestExitQuestion(before: exit) else { return false }
    pendingRequestExit = exit
    askBeforeRequestExit(question)
    bringMainWindowForward()
    return true
  }

  func reviewEditedRequest() {
    let question = requestExitQuestion
    pendingRequestExit = nil
    switch question {
    case .sendingInWindow, .editedInWindow:
      requestWindow?.show()
      return

    case .sending, .saving, .edited, nil: break
    }
    let tabs = appStore.collectionsRequest.tabs
    let sending = question == .sending ? tabs.first(where: \.editor.canCancelSend) : nil
    selectedSidebarSection = .collections
    if let tab = sending ?? tabs.first(where: { $0.editor.needsConfirmation || $0.editor.isBusy }) {
      appStore.send(.collectionsRequest(.selectTab(tab.id)))
    }
  }

  func discardAndLeaveRequests() {
    guard let exit = pendingRequestExit else { return }
    if exit == .quit {
      quitDiscardingRequests()
    }
    pendingRequestExit = nil
    guard
      case let .switchSpace(id) = exit, spaces.contains(where: { $0.id == id }),
      spaceAccessClient.access(id) != .unavailable
    else { return }
    applySpaceSwitch(to: id)
  }

  func quitDiscardingRequests() {
    guard !answerLogout(quits: true) else { return }
    discardTabsOnQuit = true
    terminate()
    discardTabsOnQuit = false
  }

  private func applySpaceSwitch(to spaceId: UUID) {
    openingTeam?.cancel()
    if
      let workspace = teamWorkspace, workspace.access.canPersistWorkspaceChanges,
      workspace.sending || appStore.collections.hasUnsavedHeaders || appStore.collections.hasUnsavedAuth {
      openingTeam = Task { [weak self] in
        guard let self, await finishTeamEdits(), !Task.isCancelled, workspace === teamWorkspace else { return }
        requestSpaceSwitch(to: spaceId)
      }
      return
    }
    isShownFromCollections = false
    if isTeamSpace(spaceId) {
      selectTeam(spaceId)
      return
    }
    if teamWorkspace != nil {
      leaveTeam(for: spaceId)
      return
    }
    flushActiveSpaceRuntime()

    spaceStore.send(.spaceSelected(spaceId))
    guard activeSpaceId == spaceId else { return }

    if let snapshot = spaceRuntimePersistence.load(spaceId) {
      setActiveRules(
        breakpoints: snapshot.breakpointRules,
        mapLocal: snapshot.mapLocalRules,
        rewrite: snapshot.rewriteRules,
      )
      applyRuleFolders()
      applyMutedHostsSnapshot(snapshot.mutedHosts)
    }

    closeOpenedSession()
  }

  @discardableResult
  func fallBackFromUnavailableActiveSpace() -> Bool {
    guard
      activeSpaceId != Space.defaultID,
      spaceAccessClient.access(activeSpaceId) == .unavailable
    else { return false }
    if spaceAccessClient.workspaceMutationsAllowed() {
      switchSpace(to: Space.defaultID)
    } else {
      applySpaceSwitch(to: Space.defaultID)
    }
    return activeSpaceId == Space.defaultID
  }

  var pendingSpaceSwitch: UUID?

  func requestSpaceSwitch(to spaceId: UUID) {
    guard spaceId != activeSpaceId, spaces.contains(where: { $0.id == spaceId }) else { return }
    guard spaceAccess(for: spaceId) != .unavailable else { return switchSpace(to: spaceId) }
    if reviewOpenRule(before: .switchSpace(spaceId)) {
      return
    }
    if captureRecorder.isRecording {
      pendingSpaceSwitch = spaceId
    } else {
      switchSpace(to: spaceId)
    }
  }

  func confirmPendingSpaceSwitch() {
    guard let target = pendingSpaceSwitch else { return }
    pendingSpaceSwitch = nil
    Task { @MainActor in
      _ = await captureRecorder.stop()
      switchSpace(to: target)
    }
  }

  func cancelPendingSpaceSwitch() {
    pendingSpaceSwitch = nil
  }

  var isSettingUpRecording = false

  func beginRecordingSetup() {
    guard !captureRecorder.isRecording, takesSessions() else { return }
    isSettingUpRecording = true
  }

  func startRecording(_ metadata: CaptureMetadata) {
    isSettingUpRecording = false
    let wasRecording = captureRecorder.isRecording
    captureRecorder.start(
      metadata: metadata,
      spaceId: activeSpaceId,
      ruleSnapshot: currentRuleSnapshot(),
      events: core.recordingEvents(),
    )
    if !wasRecording, captureRecorder.isRecording {
      AppTelemetry.record(.recordingStarted)
    }
  }

  func currentRuleSnapshot() -> CapturedRuleSet {
    if let pin = teamPin {
      let rules = pin.rules(in: activeSpaceId)
      return .applied(
        breakpoints: rules.breakpoints,
        mapLocal: rules.mapLocal,
        rewrite: rules.rewrite,
        inactiveIDs: [],
        tree: rules.tree,
        breakpointsArmed: breakpointMirror.isArmed,
      )
    }
    let rules = activeRules
    return .applied(
      breakpoints: rules.breakpoints,
      mapLocal: rules.mapLocal,
      rewrite: rules.rewrite,
      inactiveIDs: rules.inactiveIDs,
      tree: try? spaceRuntimePersistence.loadRuleTree(activeSpaceId),
      breakpointsArmed: breakpointMirror.isArmed,
    )
  }

  func stopRecording() async {
    let spaceID = activeSpaceId
    guard let runID = await captureRecorder.stop() else { return }
    AppTelemetry.record(.recordingSaved)
    guard spaceID == activeSpaceId else { return }
    if captureRunLibrary.openedRun?.id == runID {
      closeOpenedSession()
    }
    showSession(runID)
  }

  var isSavingCapture = false {
    didSet {
      if !isSavingCapture {
        captureSegment = nil
      }
    }
  }

  private(set) var captureSegment: (ids: Set<UUID>, name: String, space: UUID)?

  func beginSegmentSave(_ ids: Set<UUID>, name: String) {
    guard
      !ids.isEmpty, !isSavingCapture, spaceAccess(for: activeSpaceId).canPersistWorkspaceChanges, takesSessions()
    else { return }
    captureSegment = (ids, name, activeSpaceId)
    isSavingCapture = true
  }

  var captureSaveRows: [HttpTransaction] {
    guard let captureSegment else { return trafficMirror.transactions }
    return trafficMirror.transactions.filter { captureSegment.ids.contains($0.id) }
  }

  var editingSession: CaptureRunSummary?

  @ObservationIgnored var requestWindow: (show: () -> Void, close: () -> Void)?
  @ObservationIgnored weak var mainWindow: NSWindow? {
    didSet { pageKeyboard.window = mainWindow }
  }

  @ObservationIgnored let dialogChanges: DialogChanges = .init()

  @ObservationIgnored private(set) lazy var pageKeyboard: PageKeyboard = {
    let keyboard = PageKeyboard()
    keyboard.page = workspace.selection.page
    keyboard.isCovered = { [weak self] in self?.isManagingSpaces == true }
    return keyboard
  }()

  @ObservationIgnored private(set) lazy var settingsKeyboard: PageKeyboard = {
    let keyboard = PageKeyboard(page: nil)
    keyboard.isCovered = { [weak keyboard] in
      guard let window = keyboard?.window else { return false }
      return Self.isCovered(window)
    }
    return keyboard
  }()

  @ObservationIgnored var openMainWindow: (() -> Void)?
  @ObservationIgnored var isSidebarInSight: (() -> Bool)?
  @ObservationIgnored var terminate: () -> Void = { NSApp.terminate(nil) }
  @ObservationIgnored var activate: () -> Void = { NSApp.activate() }
  @ObservationIgnored var logoutAnswer: ((_ quits: Bool) -> Void)?
  @ObservationIgnored var askOverScreen: (AlertContent?) -> Void = {
    let panel = AlertPanel()
    return { content in
      if let content {
        panel.present(content)
      } else {
        panel.dismiss()
      }
    }
  }()

  @ObservationIgnored var ruleQuestionOverScreen: Task<Void, Never>?

  @ObservationIgnored let appStore: StoreOf<AppFeature>
  @ObservationIgnored let rulesClient: RulesClient
  @ObservationIgnored private let appStateOwner: WeakAppState = .init()

  func editAndRepeat(_ transaction: HttpTransaction) {
    trafficBodyLoader.then(transaction) { [weak self] transaction in
      self?.appStore.send(.requestWindow(.open(RepeatableRequest(from: transaction))))
    }
  }

  func newRequestButtonTapped() {
    guard spaceAccess(for: activeSpaceId) != .unavailable else { return }
    let isInRequestWindow = NSApp.keyWindow?.identifier?.rawValue == RequestWindowPresenter.identifier
    if selectedSidebarSection == .collections, mainWindow?.isVisible == true, !isInRequestWindow {
      appStore.send(.collections(.newRequestButtonTapped))
      return
    }
    appStore.send(.requestWindow(.open(
      RepeatableRequest(id: UUID(), source: .new, name: "", method: "GET", urlString: "https://")
    )))
  }

  var hasOpenRequest: Bool {
    appStore.requestWindow.editor != nil
  }

  func requestWindowCloseRequested() {
    appStore.send(.requestWindow(.closeButtonTapped))
  }

  private func startProxyForRequestWindow() async -> String? {
    guard !isStarting else { return nil }
    isStarting = true
    defer { isStarting = false }
    let start = Task { try await startProxy(followsMacRouting: false, performPostStartSideEffects: true) }
    do {
      _ = try await start.value
      return nil
    } catch {
      return ProxyStartError(from: error, port: proxyConfiguration.port).message
    }
  }

  private func publishProxyStatus() {
    @Shared(.proxyStatus) var proxyStatus
    let status: ProxyStatus = isStarting ? .starting : isProxyRunning ? .running : .stopped
    if proxyStatus != status {
      $proxyStatus.withLock { $0 = status }
    }
  }

  func beginCaptureSave() {
    guard !trafficMirror.transactions.isEmpty, takesSessions() else { return }
    isSavingCapture = true
  }

  func commitCaptureSave(_ metadata: CaptureMetadata) async {
    guard isSavingCapture else { return }
    let segment = captureSegment
    isSavingCapture = false
    let transactions: [HttpTransaction]
    if let segment {
      var selected = [HttpTransaction]()
      for id in segment.ids {
        guard activeSpaceId == segment.space, let bodies = await core.bodies(for: id) else { break }
        selected.append(HttpTransaction(copying: bodies))
      }
      guard
        activeSpaceId == segment.space, spaceAccess(for: activeSpaceId).canPersistWorkspaceChanges,
        selected.count == segment.ids.count
      else {
        Task { @MainActor in
          captureRunLibrary.lastError = String(localized: "The capture or Space changed. Select the segment again.")
        }
        return
      }
      transactions = selected.sorted { $0.sequenceNumber < $1.sequenceNumber }
    } else {
      transactions = await core.fullCapture().map(HttpTransaction.init(copying:))
      guard takesSessions() else { return }
    }
    let saved = captureRunLibrary.saveCapture(
      metadata: metadata,
      transactions: transactions,
      spaceId: activeSpaceId,
      ruleSnapshot: currentRuleSnapshot(),
    )
    // SwiftUI: an alert presented in the same update that dismisses another one is dropped.
    guard let saved else {
      if let message = captureRunLibrary.lastError {
        captureRunLibrary.lastError = nil
        Task { @MainActor in captureRunLibrary.lastError = message }
      }
      return
    }
    AppTelemetry.record(.captureSaved)
    showSession(saved.id)
  }

  private var nextPersonalSpaceOrder: Int {
    (spaceStore.spaces.filter { $0.id != teamWorkspace?.id }.map(\.sortOrder).max() ?? -1) + 1
  }

  @discardableResult
  func createSpace(name: String, colorHex: String = Space.defaultColorHex) -> Space {
    let space = Space(name: name, colorHex: colorHex, sortOrder: nextPersonalSpaceOrder)
    spaceStore.send(.spaceCreated(space))
    return space
  }

  @discardableResult
  func createSpace(name: String, themeSnapshot: ThemeManager.ThemeSnapshot) -> Space {
    let space = createSpace(name: name, colorHex: Self.identityColor(for: themeSnapshot))
    storeTheme(themeSnapshot, for: space.id)
    return space
  }

  func createSpaceIfCommitted(
    id: UUID,
    name: String,
    themeSnapshot: ThemeManager.ThemeSnapshot,
  ) -> Space? {
    guard !spaces.contains(where: { $0.id == id }) else { return nil }
    let space = Space(
      id: id,
      name: name,
      colorHex: Self.identityColor(for: themeSnapshot),
      sortOrder: nextPersonalSpaceOrder,
    )
    spaceStore.send(.spaceCreatedWithTheme(space, themeSnapshot))
    guard spaceStore.mutationNotice == nil else { return nil }
    return spaces.first { $0.id == id }
  }

  static func identityColor(for snapshot: ThemeManager.ThemeSnapshot) -> String {
    guard !snapshot.dots.isEmpty else { return Space.defaultColorHex }
    let index = snapshot.activeDotIndex.flatMap { snapshot.dots.indices.contains($0) ? $0 : nil } ?? 0
    let dot = snapshot.dots[index]
    return ThemeManager.shaded(dot.baseHex, shade: dot.shade)
  }

  func colorHex(of space: Space) -> String {
    guard let theme = theme(for: space.id), !theme.dots.isEmpty else { return space.colorHex }
    return Self.identityColor(for: theme)
  }

  func updateSpace(_ space: Space) {
    guard !isTeamSpace(space.id), spaces.contains(where: { $0.id == space.id }) else { return }
    spaceStore.send(.spaceUpdated(space))
  }

  func reorderSpaces(_ orderedIds: [UUID]) {
    guard teamWorkspace == nil else { return }
    spaceStore.send(.spacesReordered(orderedIds.filter { !isTeamSpace($0) }))
  }

  func contents(ofSpace spaceId: UUID) -> SpaceContents? {
    var contents = appPersistence.spaceContents(spaceId)
    if spaceId == activeSpaceId {
      contents?.mutedHosts = mutedHosts.count
    }
    return contents
  }

  func ruleCountsBySpace() -> [UUID: Int] {
    var counts = appPersistence.ruleCountsBySpace()
    counts[activeSpaceId] = activeRules.breakpoints.count + activeRules.mapLocal.count + activeRules.rewrite.count
    return counts
  }

  func ruleDigests(forSpace spaceId: UUID) -> [SpaceRuleDigest] {
    if spaceId == activeSpaceId {
      return activeRuleDigests()
    }
    return appPersistence.loadRuleDigests(spaceId)
  }

  private func activeRuleDigests() -> [SpaceRuleDigest] {
    activeRules.mapLocal.map { SpaceRuleDigest(kind: .mapLocal, name: $0.name) }
      + activeRules.rewrite.map { SpaceRuleDigest(kind: .rewrite, name: $0.name) }
      + activeRules.breakpoints.map { SpaceRuleDigest(kind: .breakpoint, name: $0.name) }
  }

  func theme(for spaceId: UUID) -> ThemeManager.ThemeSnapshot? {
    if isTeamSpace(spaceId) {
      return teamThemes?[spaceId]
    }
    return spaceStore.spaceThemes[spaceId]
  }

  func canEditTheme(for id: UUID) -> Bool {
    if isTeamSpace(id) {
      return teamWorkspace?.id == id && teamWorkspace?.access != .unavailable
    }
    return spaceAccess(for: id).canPersistWorkspaceChanges
  }

  func editTheme(ofSpace id: UUID) async {
    guard id != activeSpaceId else {
      isEditingTheme = true
      return
    }
    themeEditSpaceID = id
    requestSpaceSwitch(to: id)
    if !isAskingBeforeSpaceSwitch {
      await openingTeam?.value
    }
    if activeSpaceId != id, themeEditSpaceID == id {
      themeEditSpaceID = nil
    }
  }

  func storeTheme(_ snapshot: ThemeManager.ThemeSnapshot, for spaceId: UUID) {
    if isTeamSpace(spaceId) {
      teamThemes?[spaceId] = snapshot
      return
    }
    guard spaceStore.spaces.contains(where: { $0.id == spaceId }) else { return }
    spaceStore.send(.themeStored(snapshot: snapshot, spaceId: spaceId))
  }

  func deleteSpace(_ spaceId: UUID) {
    guard spaceId != Space.defaultID, !isTeamSpace(spaceId), spaces.contains(where: { $0.id == spaceId }) else { return }
    let wasActive = activeSpaceId == spaceId
    spaceStore.send(.deleteSpaceButtonTapped(spaceId))
    guard !spaces.contains(where: { $0.id == spaceId }) else { return }
    hostOrders[spaceId] = .init()
    guard wasActive else { return }

    runtimeDebouncer.cancel(key: "space-runtime")
    pendingMutedHostsAutosave = nil
    if let snapshot = spaceRuntimePersistence.load(Space.defaultID) {
      setActiveRules(
        breakpoints: snapshot.breakpointRules,
        mapLocal: snapshot.mapLocalRules,
        rewrite: snapshot.rewriteRules,
      )
      applyRuleFolders()
      applyMutedHostsSnapshot(snapshot.mutedHosts)
    }
    closeOpenedSession()
  }

  var configuredProxyEndpoint: ProxyEndpoint {
    ProxyEndpoint(host: proxyConfiguration.bindAddress, port: proxyConfiguration.port)
  }

  var advertisedProxyEndpoint: ProxyEndpoint {
    #if DEBUG
    if OnboardingVerificationFixture.active != nil {
      return OnboardingVerificationFixture.endpoint
    }
    #endif
    return core.proxyListener.advertised ?? core.advertisedEndpoint(for: configuredProxyEndpoint)
  }

  @discardableResult
  func startProxy(
    enableSystemProxy: Bool = false,
    followsMacRouting: Bool = true,
    performPostStartSideEffects: Bool = false,
    resumesCapture: Bool = false,
  ) async throws -> ProxyEndpoint {
    try await proxyLifecycleGate.withLock { [self] in
      let endpoint = try await startProxyWithoutLifecycleLock()
      if resumesCapture {
        core.setCapturePaused(false)
      }
      if !enableSystemProxy, followsMacRouting, routesMacTraffic {
        _ = await enableSystemProxyWithoutLifecycleLock(endpoint: endpoint)
      }
      if enableSystemProxy {
        let systemProxyResult = await enableSystemProxyWithoutLifecycleLock(endpoint: endpoint)
        if case let .failure(failure) = systemProxyResult {
          if systemProxyManager.requiresRecovery {
            try await disableSystemProxyWithoutLifecycleLock().get()
          }
          try await core.stopProxy()
          isProxyRunning = false
          throw failure
        }
      }
      if performPostStartSideEffects {
        await postStartSideEffects()
      }
      return endpoint
    }
  }

  private func startProxyWithoutLifecycleLock(reason: ProductEvent.StartReason = .start) async throws -> ProxyEndpoint {
    var attempt = ProductEvent.Start(reason: reason, waiting: coreTransition != nil)
    AppTelemetry.track(attempt.requested)
    defer { AppTelemetry.track(attempt.completed(local: usesInProcessCore)) }
    do {
      return try await startListener(attempt: &attempt)
    } catch is CancellationError {
      attempt.outcome = .cancelled
      throw CancellationError()
    }
  }

  private func startListener(attempt: inout ProductEvent.Start) async throws -> ProxyEndpoint {
    try requireProxyRuntimeAccess()
    while let coreTransition {
      attempt.stage = .transition
      let wait = ContinuousClock.now
      await coreTransition.value
      attempt.waitMS += ProductEvent.milliseconds(since: wait)
      try Task.checkCancellation()
      attempt.stage = .access
      try requireProxyRuntimeAccess()
    }
    attempt.stage = .listener
    let wasRunning = core.proxyListener.isRunning
    let session = !wasRunning && AppTelemetry.isEnabled
      ? ProductEvent.Session(epoch: AppTelemetry.epoch, local: usesInProcessCore)
      : nil
    let startingCore = core
    let endpoint = try await startingCore.startProxy(with: proxyConfiguration)
    guard core === startingCore, coreTransition == nil else {
      attempt.stage = .coreChanged
      try? await startingCore.stopProxy()
      throw CancellationError()
    }
    attempt.stage = .access
    do {
      try requireProxyRuntimeAccess()
    } catch {
      try? await core.stopProxy()
      isProxyRunning = false
      throw error
    }
    if let session, session.epoch == AppTelemetry.epoch {
      analyticsSession = session
    }
    isProxyRunning = true
    attempt.outcome = wasRunning ? .alreadyRunning : .success
    return endpoint
  }

  private func requireProxyRuntimeAccess() throws {
    guard canStartProxy() else { throw ProxyRuntimeAccessError.unavailable }
  }

  @discardableResult
  func enableSystemProxy() async -> Result<Void, SystemProxyFailure> {
    do {
      return try await proxyLifecycleGate.withLock { [self] in
        guard isProxyRunning, let endpoint = core.proxyListener.advertised else {
          return .failure(SystemProxyFailure(
            stage: .connect,
            message: "The proxy listener is unavailable",
          ))
        }
        return await enableSystemProxyWithoutLifecycleLock(endpoint: endpoint)
      }
    } catch {
      return .failure(SystemProxyFailure(stage: .connect, message: error.localizedDescription))
    }
  }

  private func enableSystemProxyWithoutLifecycleLock(
    endpoint: ProxyEndpoint
  ) async -> Result<Void, SystemProxyFailure> {
    let result = await systemProxyManager.autoEnableSystemProxy(host: endpoint.host, port: endpoint.port)
    AppTelemetry.track(.systemProxy(enabled: true, result: result))
    return result
  }

  private func refreshSystemProxyAfterWake() async {
    try? await proxyLifecycleGate.withLock { [self] in
      guard
        systemProxyManager.wantsSystemProxyEnabled,
        isProxyRunning,
        let endpoint = core.refreshAdvertisedEndpoint()
      else { return }
      _ = await enableSystemProxyWithoutLifecycleLock(endpoint: endpoint)
    }
  }

  func setRoutesMacTraffic(_ routes: Bool) async -> String? {
    await routeMacTraffic(routes)?.localizedDescription
  }

  func routeMacTraffic(_ routes: Bool) async -> SystemProxyFailure? {
    routesMacTraffic = routes
    guard isProxyRunning else { return nil }
    let result = routes ? await enableSystemProxy() : await disableSystemProxy()
    guard case let .failure(failure) = result, isProxyRunning else { return nil }
    return failure
  }

  @discardableResult
  func disableSystemProxy() async -> Result<Void, SystemProxyFailure> {
    do {
      return try await proxyLifecycleGate.withLock { [self] in
        await disableSystemProxyWithoutLifecycleLock()
      }
    } catch {
      return .failure(SystemProxyFailure(stage: .restore, message: error.localizedDescription))
    }
  }

  private func disableSystemProxyWithoutLifecycleLock() async -> Result<Void, SystemProxyFailure> {
    systemProxyManager.cancelEnableIntent()
    guard systemProxyManager.shouldAttemptCleanup else { return .success(()) }
    let result = await systemProxyManager.disableSystemProxy()
    AppTelemetry.track(.systemProxy(enabled: false, result: result))
    return result
  }

  func uninstallSystemProxyHelper() async throws {
    systemProxyManager.cancelEnableIntent()
    try await proxyLifecycleGate.withLock { [self] in
      try systemProxyManager.uninstallHelper()
    }
  }

  func stopProxy(disableSystemProxy: Bool = false) async throws {
    try await proxyLifecycleGate.withLock { [self] in
      if disableSystemProxy {
        let cleanup = await disableSystemProxyWithoutLifecycleLock()
        if case let .failure(failure) = cleanup, failure.stage != .liveOwner {
          throw failure
        }
      }
      try await core.stopProxy()
      isProxyRunning = false
    }
  }

  func applyProxyConfiguration() async -> String? {
    do {
      if isProxyRunning {
        try await restartProxyWithCurrentConfiguration()
      } else {
        try await startProxy(performPostStartSideEffects: true)
      }
      return nil
    } catch let error as SystemProxyFailure {
      return String(
        localized: "\(error.localizedDescription)\n\nUse the status card at the bottom of the main window's sidebar to fix it."
      )
    } catch {
      return ProxyStartError(from: error, port: proxyConfiguration.port).message
    }
  }

  func restartProxyWithCurrentConfiguration() async throws {
    try await proxyLifecycleGate.withLock { [self] in
      let reenableSystemProxy = systemProxyManager.shouldPreserveEnablement
      if reenableSystemProxy {
        try await disableSystemProxyWithoutLifecycleLock().get()
      }
      try await core.stopProxy()
      isProxyRunning = false
      let endpoint = try await startProxyWithoutLifecycleLock(reason: .restart)
      if reenableSystemProxy {
        _ = await enableSystemProxyWithoutLifecycleLock(endpoint: endpoint)
      }
      await postStartSideEffects()
    }
  }

  private func handleNetworkPathChange() {
    guard let endpoint = core.refreshAdvertisedEndpoint() else { return }
    guard isProxyRunning else {
      pendingSystemProxyRebindEndpoint = nil
      return
    }
    switch systemProxyManager.operationState {
    case .enabled, .enabling:
      break
    case .disabled where systemProxyManager.wantsSystemProxyEnabled:
      break
    case .disabled, .disabling, .recovering, .recoveryRequired:
      pendingSystemProxyRebindEndpoint = nil
      return
    }

    pendingSystemProxyRebindEndpoint = endpoint
    scheduleSystemProxyRebind()
  }

  private func scheduleSystemProxyRebind() {
    guard systemProxyRebindTask == nil else { return }

    systemProxyRebindTask = Task { [weak self] in
      guard let self else { return }
      try? await proxyLifecycleGate.withLock {
        await self.drainSystemProxyRebindsWithoutLifecycleLock()
      }
    }
  }

  private func drainSystemProxyRebindsWithoutLifecycleLock() async {
    defer {
      systemProxyRebindTask = nil
      if pendingSystemProxyRebindEndpoint != nil {
        scheduleSystemProxyRebind()
      }
    }

    while isProxyRunning, pendingSystemProxyRebindEndpoint != nil {
      switch systemProxyManager.operationState {
      case .enabling:
        try? await Task.sleep(for: .milliseconds(25))
        continue

      case .enabled:
        break

      case .disabled where systemProxyManager.wantsSystemProxyEnabled:
        break

      case .disabled, .disabling, .recovering, .recoveryRequired:
        pendingSystemProxyRebindEndpoint = nil
        return
      }

      guard let endpoint = core.proxyListener.advertised else {
        pendingSystemProxyRebindEndpoint = nil
        return
      }
      pendingSystemProxyRebindEndpoint = nil
      if
        case let .enabled(host, port) = systemProxyManager.operationState,
        host == endpoint.host,
        port == endpoint.port {
        continue
      }
      switch await systemProxyManager.autoEnableSystemProxy(
        host: endpoint.host,
        port: endpoint.port,
      ) {
      case .success:
        break
      case let .failure(failure):
        guard
          !failure.requiresRecovery,
          systemProxyManager.wantsSystemProxyEnabled,
          pendingSystemProxyRebindEndpoint != nil
        else {
          pendingSystemProxyRebindEndpoint = nil
          return
        }
      }
    }

    if !isProxyRunning {
      pendingSystemProxyRebindEndpoint = nil
    }
  }

  private func installActiveCACertificate() async {
    guard let certificate = core.proxyListener.certificate else { return }
    await certificateTrustManager.installCertificate(derData: certificate.der)
  }

  func installCACertificate() {
    Task {
      await installActiveCACertificate()
    }
  }

  func installSimulatorCertificate() async {
    guard let certificate = core.proxyListener.certificate else { return }
    await simulatorCertManager.installCertificate(
      pemData: certificate.pem,
      certificateIdentity: certificate.sha256Fingerprint,
    )
  }

  func postStartSideEffects() async {
    let identity = core.proxyListener.certificate?.sha256Fingerprint
    simulatorCertManager.setActiveCertificateIdentity(identity)
    await simulatorCertManager.checkXcodeAvailability()
    guard simulatorCertManager.isXcodeAvailable else { return }
    await simulatorCertManager.refreshBootedDevices()
    if !simulatorCertManager.bootedDevices.isEmpty {
      await installSimulatorCertificate()
    }
  }

  enum CARotationError: Error, LocalizedError {
    case proxyStopFailed(any Error)
    case proxyRestartFailed(any Error)
    case proxyRestartCleanupFailed(restart: any Error, cleanup: any Error)
    case systemProxyReconfigurationFailed(any Error)

    var errorDescription: String? {
      switch self {
      case let .proxyStopFailed(underlying):
        String(localized: "The proxy could not be stopped, so the CA was not rotated: \(underlying.localizedDescription)")

      case let .proxyRestartFailed(underlying):
        String(localized: "CA was rotated, but the proxy failed to restart: \(underlying.localizedDescription)")

      case let .proxyRestartCleanupFailed(restart, cleanup):
        String(
          localized: """
            CA was rotated, the proxy failed to restart (\(restart.localizedDescription)), and system proxy cleanup \
            also failed: \(cleanup.localizedDescription)
            """
        )

      case let .systemProxyReconfigurationFailed(underlying):
        String(
          localized: "CA was rotated, but the system proxy could not follow the new listener: \(underlying.localizedDescription)"
        )
      }
    }
  }

  func rotateCA() async throws {
    try await proxyLifecycleGate.withLock { [self] in
      try await rotateCAWithoutLifecycleLock()
    }
  }

  private func rotateCAWithoutLifecycleLock() async throws {
    let wasSystemProxyEnabled = shouldReconfigureSystemProxyAfterCARotation

    try await stopProxyForCARotationWithoutLifecycleLock()

    await certificateTrustManager.uninstallAllLensCerts()

    CertificateAuthority.deleteStoredCA()

    let endpoint: ProxyEndpoint
    do {
      endpoint = try await startProxyWithoutLifecycleLock(reason: .rotation)
    } catch {
      throw await resolveCARotationRestartFailure(
        error,
        wasSystemProxyEnabled: wasSystemProxyEnabled,
      )
    }

    await installActiveCACertificate()

    await postStartSideEffects()

    do {
      try await reconfigureSystemProxyAfterRestart(
        wasEnabled: wasSystemProxyEnabled,
        endpoint: endpoint,
      )
    } catch {
      throw CARotationError.systemProxyReconfigurationFailed(error)
    }
  }

  var shouldReconfigureSystemProxyAfterCARotation: Bool {
    systemProxyManager.shouldPreserveEnablement
  }

  func stopProxyForCARotation() async throws {
    try await proxyLifecycleGate.withLock { [self] in
      try await stopProxyForCARotationWithoutLifecycleLock()
    }
  }

  private func stopProxyForCARotationWithoutLifecycleLock() async throws {
    do {
      try await core.stopProxy()
    } catch {
      throw CARotationError.proxyStopFailed(error)
    }
    isProxyRunning = false
  }

  func resolveCARotationRestartFailure(
    _ restartError: any Error,
    wasSystemProxyEnabled: Bool,
  ) async -> CARotationError {
    guard wasSystemProxyEnabled else {
      return .proxyRestartFailed(restartError)
    }
    switch await systemProxyManager.disableSystemProxy() {
    case .success:
      return .proxyRestartFailed(restartError)
    case let .failure(cleanupError):
      return .proxyRestartCleanupFailed(restart: restartError, cleanup: cleanupError)
    }
  }

  func reconfigureSystemProxyAfterRestart(
    wasEnabled: Bool,
    endpoint: ProxyEndpoint,
  ) async throws {
    guard wasEnabled, systemProxyManager.wantsSystemProxyEnabled else { return }
    let endpoint = core.proxyListener.advertised ?? endpoint
    try await systemProxyManager.autoEnableSystemProxy(
      host: endpoint.host,
      port: endpoint.port,
    ).get()
  }

  @discardableResult
  func refreshCertificateStatus() -> Task<Void, Never>? {
    guard isProxyRunning, proxyConfiguration.mitmEnabled else {
      certificateTrustManager.resetStatus()
      return nil
    }
    guard let fingerprint = core.proxyListener.certificate?.sha256Fingerprint else {
      certificateTrustManager.resetStatus()
      return nil
    }
    return Task { [certificateTrustManager] in
      await certificateTrustManager.checkInstallStatus(sha256Fingerprint: fingerprint)
    }
  }
}

extension AppState {
  func openSession(_ run: CaptureRunSummary) {
    rememberPlace(on: .sessions, unless: captureRunLibrary.openedRun?.id == run.id)
    appStore.send(.traffic(.selectionChanged(nil)))
    captureRunLibrary.openRun(run)
    pageKeyboard.giveToList()
  }

  func commitSessionDetails(_ metadata: CaptureMetadata) {
    guard let run = editingSession else { return }
    editingSession = nil
    captureRunLibrary.updateDetails(of: run, to: metadata)
  }

  func sessionDeleted(_ id: UUID) {
    if editingSession?.id == id {
      editingSession = nil
    }
    guard captureRunLibrary.openedRun?.id == id else { return }
    closeOpenedSession()
  }

  func showSessionList() {
    rememberPlace(on: .sessions)
    closeOpenedSession()
    pageKeyboard.giveToList()
  }

  func showLiveTraffic() {
    chosenSection = .allTraffic
  }

  func harExport(runID: UUID) throws -> Data {
    let transactions = try captureRunLibrary.loadTransactions(runID: runID).map(TransactionSnapshot.init(copying:))
    return HARExport.encoded(transactions, creatorVersion: AccountInstallation.currentAppVersion())
  }
}

@MainActor
final class WeakAppState {
  weak var appState: AppState?
}

struct ActiveSpaceRules: Equatable {
  var breakpoints: [BreakpointRule] = []
  var mapLocal: [MapLocalRule] = []
  var rewrite: [RewriteRule] = []
  var inactiveIDs: Set<UUID> = []
}
