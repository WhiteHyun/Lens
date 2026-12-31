import Foundation
import LensDatabase
import LensFoundation
import os
import ProxyEngine
import SQLiteData
import Synchronization

@MainActor
public protocol ProxyServerControlling: AnyObject {
  var boundEndpoint: ProxyEndpoint? { get }
  var certificateAuthority: CertificateAuthority? { get }

  func start() async throws
  func stop() async throws
  func updateInspectedHosts(_ hosts: [String])
  func useClientAccess(_ clientAccess: ClientAccess)
}

extension ProxyServerControlling {
  public func updateInspectedHosts(_: [String]) {
  }

  public func useClientAccess(_: ClientAccess) {
  }
}

extension ProxyServer: ProxyServerControlling {
}

public enum ProxyCoordinatorError: Error, LocalizedError {
  case missingBoundEndpoint
  case proxyNotRunning
  case cleanupFailed(String)
  case stopFailed(String)

  public var errorDescription: String? {
    switch self {
    case .proxyNotRunning:
      "Start Lens’s proxy before sending requests."
    case .missingBoundEndpoint:
      "The proxy did not report its listening endpoint"
    case let .cleanupFailed(message):
      "The proxy failed to clean up after startup: \(message)"
    case let .stopFailed(message):
      "The proxy could not be stopped: \(message)"
    }
  }
}

@Observable
@MainActor
public final class ProxyCoordinator {
  public typealias ProxyServerFactory = @MainActor (
    ProxyConfiguration,
    TrafficStore,
    BreakpointEngine,
    MapLocalEngine,
    RewriteEngine,
  ) -> any ProxyServerControlling

  public let trafficStore: TrafficStore
  public let breakpointEngine: BreakpointEngine
  public let mapLocalEngine: MapLocalEngine
  public let rewriteEngine: RewriteEngine
  public let requestSender: RequestSender
  let clientAccess: ClientAccess
  private var devices: ProxyDevices = .init()
  @ObservationIgnored private var deviceStore: ProxyDeviceStore?
  public let recordingFeed: RecordingFeed = .init()

  private var proxyServer: (any ProxyServerControlling)?
  private var configuration: ProxyConfiguration
  private let advertisedHostProvider: @MainActor (String) -> String
  private let proxyServerFactory: ProxyServerFactory
  @ObservationIgnored public private(set) var lifecycleGeneration: UInt = 0
  @ObservationIgnored private var startTask: Task<ProxyEndpoint, any Error>?
  @ObservationIgnored private var startTaskGeneration: UInt?
  @ObservationIgnored private var stopTask: Task<Void, any Error>?

  @ObservationIgnored private var teamUser: UUID?
  @ObservationIgnored private var usingTeamWorkspace = false
  @ObservationIgnored private var ruleDatabase: (any DatabaseReader)?
  @ObservationIgnored private var matchCountSaving: Task<Void, Never>?
  @ObservationIgnored private var probeWatcher: ProbeWatcher?
  private static let log: Logger = .init(subsystem: "com.whitehyun.Lens", category: "LensCore")
  static let trafficBatchInterval: Duration = .milliseconds(50)

  public private(set) var boundEndpoint: ProxyEndpoint?
  public private(set) var effectiveEndpoint: ProxyEndpoint?
  public private(set) var activeConfiguration: ProxyConfiguration?
  public private(set) var isRecordingSession = false
  public var isAttended = true {
    didSet { applyAttendance() }
  }

  public private(set) var agentRuleIDs: Set<UUID> = []
  public private(set) var activeSpaceID: UUID?
  private var certificate: ProxyCertificate?

  public init(
    configuration: ProxyConfiguration = ProxyConfiguration(),
    advertisedHostProvider: @escaping @MainActor (String) -> String = {
      ProxyCoordinator.resolveLocalIPAddress(for: $0)
    },
    proxyServerFactory: @escaping ProxyServerFactory = { configuration, trafficStore, breakpointEngine, mapLocalEngine,
      rewriteEngine in
      ProxyServer(
        configuration: configuration,
        trafficStore: trafficStore,
        breakpointEngine: breakpointEngine,
        mapLocalEngine: mapLocalEngine,
        rewriteEngine: rewriteEngine,
      )
    },
    clientAccess: ClientAccess = ClientAccess(),
  ) {
    self.clientAccess = clientAccess
    self.configuration = configuration
    self.advertisedHostProvider = advertisedHostProvider
    self.proxyServerFactory = proxyServerFactory
    trafficStore = TrafficStore()
    breakpointEngine = BreakpointEngine()
    mapLocalEngine = MapLocalEngine()
    rewriteEngine = RewriteEngine()
    requestSender = RequestSender(trafficStore: trafficStore)
    trafficStore.recordingObserver = recordingFeed
    clientAccess.observe { [weak self] in
      Task { @MainActor in self?.clientAccessChanged() }
    }
    requestSender.connectionProvider = { [weak self] in
      guard let self else { throw CancellationError() }
      guard stopTask == nil, let boundEndpoint else { throw ProxyCoordinatorError.proxyNotRunning }
      let endpoint = ProxyEndpoint(
        host: boundEndpoint.isWildcard ? (boundEndpoint.host.contains(":") ? "::1" : "127.0.0.1") : boundEndpoint.host,
        port: boundEndpoint.port,
      )
      return try RequestSender.ProxyConnection(endpoint: endpoint, certificateDER: certificateAuthority?.caCertificateDER)
    }
  }

  deinit {
    matchCountSaving?.cancel()
  }

  public var inspectedHosts: [String] {
    activeConfiguration?.inspectedHosts ?? configuration.inspectedHosts
  }

  private var stoppedActivity: ListenerActivity?

  public var proxyListener: ProxyListener {
    ProxyListener(
      bound: boundEndpoint,
      advertised: effectiveEndpoint,
      configuration: activeConfiguration,
      certificate: certificate,
      generation: lifecycleGeneration,
      activity: stoppedActivity,
    )
  }

  @discardableResult
  public func startProxy(with configuration: ProxyConfiguration) async throws -> ProxyEndpoint {
    updateConfiguration(configuration)
    return try await startProxy()
  }

  @discardableResult
  public func startProxy() async throws -> ProxyEndpoint {
    if let stopTask {
      try await stopTask.value
      self.stopTask = nil
      return try await startProxy()
    }
    if proxyServer != nil {
      if let effectiveEndpoint {
        return effectiveEndpoint
      }
      try await stopProxy()
      return try await startProxy()
    }
    if let startTask, let generation = startTaskGeneration {
      let endpoint = try await startTask.value
      guard generation == lifecycleGeneration else { throw CancellationError() }
      return endpoint
    }

    lifecycleGeneration &+= 1
    let generation = lifecycleGeneration
    let task = Task { @MainActor [self] in
      try await startNewServer(generation: generation)
    }
    startTask = task
    startTaskGeneration = generation
    do {
      let endpoint = try await task.value
      clearStartTask(generation: generation)
      guard generation == lifecycleGeneration else { throw CancellationError() }
      return endpoint
    } catch {
      clearStartTask(generation: generation)
      throw error
    }
  }

  public func stopProxy() async throws {
    if let stopTask {
      try await stopTask.value
      return
    }

    lifecycleGeneration &+= 1
    let generation = lifecycleGeneration
    let pendingStart = startTask
    let task = Task { @MainActor [self] in
      if let pendingStart {
        _ = try? await pendingStart.value
      }
      guard let server = proxyServer else {
        boundEndpoint = nil
        effectiveEndpoint = nil
        activeConfiguration = nil
        certificate = nil
        return
      }
      do {
        try await server.stop()
      } catch {
        throw ProxyCoordinatorError.stopFailed(englishDescription(of: error))
      }
      stoppedActivity = trafficStore.endListenerActivity()
      clientAccess.endRun()
      proxyServer = nil
      boundEndpoint = nil
      effectiveEndpoint = nil
      activeConfiguration = nil
      certificate = nil
    }
    stopTask = task
    do {
      try await task.value
      if generation == lifecycleGeneration {
        stopTask = nil
        clearStartTask(generation: startTaskGeneration)
      }
    } catch {
      if generation == lifecycleGeneration {
        stopTask = nil
        clearStartTask(generation: startTaskGeneration)
      }
      throw error
    }
  }

  private func startNewServer(generation: UInt) async throws -> ProxyEndpoint {
    boundEndpoint = nil
    effectiveEndpoint = nil
    activeConfiguration = nil
    certificate = nil
    var serverConfiguration = configuration
    let server = proxyServerFactory(
      serverConfiguration,
      trafficStore,
      breakpointEngine,
      mapLocalEngine,
      rewriteEngine,
    )
    if let deviceStore {
      clientAccess.restore(allowedHardware: deviceStore.load())
    }
    server.useClientAccess(clientAccess)
    stoppedActivity = nil
    trafficStore.beginListenerActivity()
    do {
      try await server.start()
      guard generation == lifecycleGeneration else { throw CancellationError() }
      guard let boundEndpoint = server.boundEndpoint else {
        throw ProxyCoordinatorError.missingBoundEndpoint
      }
      if configuration.inspectedHosts != serverConfiguration.inspectedHosts {
        serverConfiguration.inspectedHosts = configuration.inspectedHosts
        server.updateInspectedHosts(configuration.inspectedHosts)
      }

      let endpoint = advertisedEndpoint(for: boundEndpoint)
      proxyServer = server
      self.boundEndpoint = boundEndpoint
      effectiveEndpoint = endpoint
      activeConfiguration = serverConfiguration
      certificate = server.certificateAuthority.flatMap { try? ProxyCertificate($0) }
      return endpoint
    } catch let startError {
      _ = trafficStore.endListenerActivity()
      do {
        try await server.stop()
      } catch {
        proxyServer = server
        boundEndpoint = nil
        effectiveEndpoint = nil
        activeConfiguration = nil
        certificate = nil
        throw ProxyCoordinatorError.cleanupFailed(englishDescription(of: error))
      }
      if generation == lifecycleGeneration {
        proxyServer = nil
        boundEndpoint = nil
        effectiveEndpoint = nil
        activeConfiguration = nil
        certificate = nil
      }
      throw startError
    }
  }

  private func clearStartTask(generation: UInt?) {
    guard generation == startTaskGeneration else { return }
    startTask = nil
    startTaskGeneration = nil
  }

  public func setRules(
    breakpoints: [BreakpointRule]? = nil,
    mapLocal: [MapLocalRule]? = nil,
    rewrite: [RewriteRule]? = nil,
  ) {
    if let breakpoints {
      breakpointEngine.rules = breakpoints
    }
    if let mapLocal {
      mapLocalEngine.rules = mapLocal
    }
    if let rewrite {
      rewriteEngine.rules = rewrite
    }
  }

  public func readRules(from database: any DatabaseReader) {
    ruleDatabase = database
  }

  public func keepMatchCounts(in store: MapLocalMatchCountStore) {
    mapLocalEngine.restoreMatchCounts(store.load())
    var saved = mapLocalEngine.matchCounts
    let counts = mapLocalMatchCounts()
    matchCountSaving?.cancel()
    matchCountSaving = Task { @MainActor in
      for await current in counts where current != saved {
        store.save(current)
        saved = current
      }
    }
  }

  public func keepProxyDevices(in store: ProxyDeviceStore) {
    clientAccess.restore(allowedHardware: store.load())
    deviceStore = store
  }

  private func clientAccessChanged() {
    let current = ProxyDevices(waiting: clientAccess.waiting, allowedCount: clientAccess.allowedCount)
    if devices != current {
      devices = current
    }
  }

  private func saveProxyDevices() {
    deviceStore?.save(clientAccess.allowedHardware)
  }

  public var readsRulesFromDatabase: Bool {
    ruleDatabase != nil
  }

  public func applyFolderSwitches(from tree: RuleTree?) {
    func inactive(_ kind: RuleTree.Kind) -> Set<UUID> {
      guard let tree else { return [] }
      return Set(tree.appliedRules(kind).filter { !$0.isActive }.map(\.id))
    }
    breakpointEngine.inactiveRuleIDs = inactive(.breakpoint)
    mapLocalEngine.inactiveRuleIDs = inactive(.mapLocal)
    rewriteEngine.inactiveRuleIDs = inactive(.rewrite)
    if let tree {
      applyRuleDevices(tree.ruleDevices)
    }
  }

  private func applyRuleDevices(_ devices: [UUID: [RuleDevice]]) {
    let targets = RuleDeviceTargets(devices)
    breakpointEngine.deviceTargets = targets
    mapLocalEngine.deviceTargets = targets
    rewriteEngine.deviceTargets = targets
    ClientProcessResolver.shared.answersEveryLookup = !targets.isEmpty
  }

  var activeDeviceTargets: RuleDeviceTargets {
    let targets = mapLocalEngine.deviceTargets
    guard !targets.isEmpty else { return targets }
    var active = Set(breakpointEngine.rules.filter(\.isEnabled).map(\.id))
    active.formUnion(mapLocalEngine.rules.filter(\.isEnabled).map(\.id))
    active.formUnion(rewriteEngine.rules.filter(\.isEnabled).map(\.id))
    active.subtract(breakpointEngine.inactiveRuleIDs)
    active.subtract(mapLocalEngine.inactiveRuleIDs)
    active.subtract(rewriteEngine.inactiveRuleIDs)
    return RuleDeviceTargets(targets.devices.filter { active.contains($0.key) })
  }

  public func updateConfiguration(_ newConfig: ProxyConfiguration) {
    configuration = newConfig
  }

  public var certificateAuthority: CertificateAuthority? {
    proxyServer?.certificateAuthority
  }

  public var localIPAddress: String {
    advertisedHostProvider("0.0.0.0")
  }

  public func advertisedEndpoint(for boundEndpoint: ProxyEndpoint) -> ProxyEndpoint {
    Self.advertisedEndpoint(for: boundEndpoint, hostProvider: advertisedHostProvider)
  }

  static func advertisedEndpoint(
    for boundEndpoint: ProxyEndpoint,
    hostProvider: (String) -> String,
  ) -> ProxyEndpoint {
    guard boundEndpoint.isWildcard else {
      return boundEndpoint
    }
    return ProxyEndpoint(host: hostProvider(boundEndpoint.host), port: boundEndpoint.port)
  }

  @discardableResult
  public func refreshAdvertisedEndpoint() -> ProxyEndpoint? {
    guard let boundEndpoint else { return nil }
    let endpoint = advertisedEndpoint(for: boundEndpoint)
    effectiveEndpoint = endpoint
    return endpoint
  }

  @usableFromInline
  nonisolated static func resolveLocalIPAddress(for wildcardHost: String) -> String {
    let requestedFamily = wildcardHost.contains(":") ? UInt8(AF_INET6) : UInt8(AF_INET)
    let fallbackAddress = requestedFamily == UInt8(AF_INET6) ? "::1" : "127.0.0.1"
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else {
      return fallbackAddress
    }
    defer { freeifaddrs(ifaddr) }

    var candidates = [(name: String, address: String)]()

    var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
    while let current = ptr {
      let interface = current.pointee
      guard let addr = interface.ifa_addr else {
        ptr = interface.ifa_next
        continue
      }
      let addrFamily = addr.pointee.sa_family
      if addrFamily == requestedFamily {
        let name = String(cString: interface.ifa_name)
        if name != "lo0" {
          var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
          let result = getnameinfo(
            addr,
            socklen_t(addr.pointee.sa_len),
            &hostname,
            socklen_t(hostname.count),
            nil,
            socklen_t(0),
            NI_NUMERICHOST,
          )
          if result == 0 {
            let bytes = hostname
              .prefix { $0 != 0 }
              .map(UInt8.init(bitPattern:))

            let address = String(
              decoding: bytes,
              as: UTF8.self,
            )
            candidates.append((name, address))
          }
        }
      }
      ptr = interface.ifa_next
    }

    if let en0 = candidates.first(where: { $0.name == "en0" }) {
      return en0.address
    }
    if let en = candidates.first(where: { $0.name.hasPrefix("en") }) {
      return en.address
    }
    return candidates.first?.address ?? fallbackAddress
  }
}

extension ProxyCoordinator: CoreClient {
  public func setInspectedHosts(_ hosts: [String]) {
    configuration.inspectedHosts = hosts
    guard let proxyServer, activeConfiguration != nil else { return }
    proxyServer.updateInspectedHosts(hosts)
    activeConfiguration?.inspectedHosts = hosts
  }

  public func proxyDevices() -> AsyncStream<ProxyDevices> {
    let (stream, continuation) = AsyncStream.makeStream(of: ProxyDevices.self)
    let task = Task { @MainActor [weak self] in
      while !Task.isCancelled, let current = self {
        continuation.yield(current.devices)
        await Self.nextChange {
          _ = current.devices
        }
      }
      continuation.finish()
    }
    continuation.onTermination = { _ in task.cancel() }
    return stream
  }

  public func answerProxyDevice(_ address: String, allows: Bool) {
    clientAccess.answer(address, allows: allows)
    saveProxyDevices()
  }

  public func forgetProxyDevices() {
    clientAccess.forgetAll()
    saveProxyDevices()
  }

  public func clearTraffic(_ ids: Set<UUID>?, removal: UUID) -> TrafficRemovalResult? {
    trafficStore.clear(ids, removal: removal)
  }

  public func deleteTransactions(_ ids: Set<UUID>, removal: UUID) -> TrafficRemovalResult? {
    trafficStore.delete(ids, removal: removal)
  }

  public func restoreTraffic(_ removal: UUID) -> Bool {
    trafficStore.restore(removal)
  }

  public func setCapturePaused(_ paused: Bool) {
    trafficStore.setPaused(paused)
  }

  public func setHighlightColor(_ color: HighlightColor?, forTransaction id: UUID) {
    trafficStore.setHighlightColor(id: id, color: color)
  }

  public func setBreakpointsArmed(_ armed: Bool) {
    breakpointEngine.isArmed = armed
  }

  public func resumeInterception(_ id: UUID, with modified: BreakpointInterception) {
    breakpointEngine.resume(interceptionId: id, modified: modified)
  }

  public func resumeInterceptionUnchanged(_ id: UUID) {
    breakpointEngine.resumeOriginal(interceptionId: id)
  }

  public func dropInterception(_ id: UUID) {
    breakpointEngine.drop(interceptionId: id)
  }

  public func trafficBatches() -> AsyncStream<TrafficMirrorBatch> {
    let (stream, continuation) = AsyncStream.makeStream(of: TrafficMirrorBatch.self)
    let task = Task { @MainActor [weak store = trafficStore] in
      var version = -1
      while !Task.isCancelled, let current = store {
        let batch = current.mirrorChanges(since: version)
        if batch.version != version {
          continuation.yield(batch)
        }
        version = batch.version
        await Self.nextChange { _ = current.updateVersion }
        try? await Task.sleep(for: Self.trafficBatchInterval)
      }
      continuation.finish()
    }
    continuation.onTermination = { _ in task.cancel() }
    return stream
  }

  public func setTeamWorkspaceRules(_ rules: TeamWorkspaceRules) {
    guard rules.user == teamUser else { return }
    usingTeamWorkspace = true
    activeSpaceID = rules.space
    setRules(breakpoints: rules.breakpoints, mapLocal: rules.mapLocal, rewrite: rules.rewrite)
    breakpointEngine.inactiveRuleIDs = rules.inactive
    mapLocalEngine.inactiveRuleIDs = rules.inactive
    rewriteEngine.inactiveRuleIDs = rules.inactive
    applyRuleDevices(rules.devices)
    agentRuleIDs = []
    applyAttendance()
  }

  public func setTeamUser(_ user: UUID?) {
    guard user != teamUser else { return }
    teamUser = user
    if usingTeamWorkspace {
      setRules(breakpoints: [], mapLocal: [], rewrite: [])
      applyFolderSwitches(from: nil)
    }
    if let activeSpaceID {
      rulesChanged(inSpace: activeSpaceID)
    }
  }

  public func rulesChanged(inSpace spaceID: UUID) {
    usingTeamWorkspace = false
    activeSpaceID = spaceID
    guard let ruleDatabase else { return }
    do {
      let hasMatchCounts = !mapLocalEngine.matchCounts.isEmpty
      let user = teamUser
      let (rules, limited) = try ruleDatabase.read { db in
        let pin = try user.flatMap { try TeamPin.read(space: spaceID, user: $0, db: db) }
        return try (
          pin?.rules(in: spaceID) ?? RuleReads.activeRules(forSpace: spaceID, db: db),
          hasMatchCounts && pin == nil ? RuleReads.mapLocalRuleIDsWithMatchLimit(db: db) : nil,
        )
      }
      setRules(breakpoints: rules.breakpoints, mapLocal: rules.mapLocal, rewrite: rules.rewrite)
      applyFolderSwitches(from: rules.tree)
      if let limited, mapLocalEngine.matchCounts.keys.contains(where: { !limited.contains($0) }) {
        mapLocalEngine.forgetMatchCounts(except: limited)
      }
      agentRuleIDs = rules.tree.agentRuleIDs
      applyAttendance()
    } catch {
      Self.log.error("Couldn't read the rules of Space \(spaceID, privacy: .public): \(error, privacy: .public)")
    }
  }

  private func applyAttendance() {
    breakpointEngine.pausingRuleIDs = isAttended ? nil : agentRuleIDs
    guard !isAttended else { return }
    for interception in breakpointEngine.activeInterceptions where !agentRuleIDs.contains(interception.matchedRule.id) {
      breakpointEngine.resumeOriginal(interceptionId: interception.id)
    }
  }

  public func breakpointQueue() -> AsyncStream<BreakpointQueueSnapshot> {
    let (stream, continuation) = AsyncStream.makeStream(of: BreakpointQueueSnapshot.self)
    let task = Task { @MainActor [weak engine = breakpointEngine] in
      while !Task.isCancelled, let current = engine {
        continuation.yield(current.queueSnapshot)
        await Self.nextChange {
          _ = current.isArmed
          _ = current.activeInterceptions
        }
      }
      continuation.finish()
    }
    continuation.onTermination = { _ in task.cancel() }
    return stream
  }

  public func mapLocalMatchCounts() -> AsyncStream<[UUID: MapLocalMatchCount]> {
    let (stream, continuation) = AsyncStream.makeStream(of: [UUID: MapLocalMatchCount].self)
    let task = Task { @MainActor [weak engine = mapLocalEngine] in
      while !Task.isCancelled, let current = engine {
        continuation.yield(current.matchCounts)
        await Self.nextChange {
          _ = current.matchCounts
        }
      }
      continuation.finish()
    }
    continuation.onTermination = { _ in task.cancel() }
    return stream
  }

  public func currentMapLocalMatchCounts() async -> [UUID: MapLocalMatchCount] {
    mapLocalEngine.matchCounts
  }

  public func resetMapLocalMatchCounts(_ ruleIDs: Set<UUID>) {
    mapLocalEngine.resetMatchCounts(for: ruleIDs)
  }

  public func proxyListenerUpdates() -> AsyncStream<ProxyListener> {
    let (stream, continuation) = AsyncStream.makeStream(of: ProxyListener.self)
    let task = Task { @MainActor [weak self] in
      var sent: ProxyListener?
      while !Task.isCancelled, let self {
        let listener = proxyListener
        if listener != sent {
          continuation.yield(listener)
          sent = listener
        }
        await Self.nextChange { _ = self.proxyListener }
      }
      continuation.finish()
    }
    continuation.onTermination = { _ in task.cancel() }
    return stream
  }

  public func watchProbe(_ matcher: CaptureProbeMatcher) -> AsyncStream<TrafficRow> {
    let (stream, continuation) = AsyncStream.makeStream(of: TrafficRow.self)
    probeWatcher?.finish()
    let watcher = ProbeWatcher(matcher: matcher, continuation: continuation)
    probeWatcher = watcher
    trafficStore.verificationObserver = watcher
    continuation.onTermination = { [weak self, weak watcher] _ in
      Task { @MainActor [weak self, weak watcher] in
        guard let self, let watcher, probeWatcher === watcher else { return }
        probeWatcher = nil
        trafficStore.verificationObserver = nil
      }
    }
    return stream
  }

  public func recordingEvents() -> RecordingSubscription {
    recordingFeed.subscribe()
  }

  public func recordingStateChanged(_ isRecording: Bool) {
    isRecordingSession = isRecording
  }

  public func fullCapture() async -> [TrafficBodies] {
    trafficStore.transactions.compactMap { trafficStore.bodies(for: $0.id) }
  }

  public func capturePage(
    after position: CapturePosition?,
    byteBudget: Int,
  ) -> (bodies: [TrafficBodies], next: CapturePosition?) {
    let last = position.map { trafficStore.transaction(byId: $0.id)?.sequenceNumber ?? $0.sequenceNumber } ?? .min
    var page = [TrafficBodies]()
    var bytes = 0
    for transaction in trafficStore.transactions where transaction.sequenceNumber > last {
      guard page.isEmpty || bytes < byteBudget else {
        return (page, page.last.map { CapturePosition(id: $0.row.id, sequenceNumber: $0.row.sequenceNumber) })
      }
      guard let bodies = trafficStore.bodies(for: transaction.id) else { continue }
      bytes += bodies.byteCount
      page.append(bodies)
    }
    return (page, nil)
  }

  public func currentBreakpointQueue() async -> BreakpointQueueSnapshot {
    breakpointEngine.queueSnapshot
  }

  public func bodies(for transactionID: UUID) async -> TrafficBodies? {
    trafficStore.bodies(for: transactionID)
  }

  public func searchMatches(_ conditions: [TrafficSearchCondition], in ids: [UUID]) async -> [TrafficSearchMatch]? {
    let subjects = ids.compactMap { id in
      trafficStore.transaction(byId: id).map { (id: id, subject: $0.searchSubject(for: conditions)) }
    }
    return await TrafficSearch.evaluate(conditions, on: subjects)
  }

  public func sendRequest(_ request: RepeatableRequest, appliesRules: Bool, transactionID: UUID) async -> String? {
    await requestSender.sendRequest(request, appliesRules: appliesRules, transactionID: transactionID)
  }

  public func cancelSend(_ transactionID: UUID) {
    trafficStore.recordCancellation(of: transactionID)
  }

  static func nextChange(_ track: @escaping @MainActor () -> Void) async {
    let wake = Wake()
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        wake.arm(continuation)
        withObservationTracking(track) {
          wake.fire()
        }
        if Task.isCancelled {
          wake.fire()
        }
      }
    } onCancel: {
      wake.fire()
    }
  }
}

private final nonisolated class Wake: Sendable {
  private let continuation: Mutex<CheckedContinuation<Void, Never>?> = .init(nil)

  func arm(_ waiting: CheckedContinuation<Void, Never>) {
    continuation.withLock { $0 = waiting }
  }

  func fire() {
    continuation.withLock { waiting in
      waiting?.resume()
      waiting = nil
    }
  }
}

@MainActor
private final class ProbeWatcher: TrafficVerificationObserver {
  private nonisolated let matcher: CaptureProbeMatcher
  private let continuation: AsyncStream<TrafficRow>.Continuation

  init(matcher: CaptureProbeMatcher, continuation: AsyncStream<TrafficRow>.Continuation) {
    self.matcher = matcher
    self.continuation = continuation
  }

  nonisolated func trafficStoreShouldObserve(_ request: TrafficVerificationRequest) -> Bool {
    matcher.shouldObserve(request)
  }

  func trafficStore(_: TrafficStore, shouldObserve transaction: HttpTransaction) -> Bool {
    matcher.shouldObserve(
      url: transaction.url,
      isHTTPS: transaction.isHTTPS,
      startTime: transaction.startTime,
      clientAddress: transaction.clientAddress,
    )
  }

  func trafficStore(_: TrafficStore, didChange transaction: HttpTransaction) {
    continuation.yield(TrafficRow(transaction))
  }

  func finish() {
    continuation.finish()
  }
}
