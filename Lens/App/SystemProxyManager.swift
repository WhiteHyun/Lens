import AppKit
import Darwin
import Foundation
import os.log
import ServiceManagement
import Synchronization

// swiftlint:disable:next no_unchecked_sendable
private final nonisolated class SystemProxyClientCallGate: @unchecked Sendable {
  private let lock: NSLock = .init()
  private var client: (any SystemProxyClient)?
  private var isFinished = false
  private var timeoutGeneration: UInt = 0
  private var didStartConnecting = false

  var hasStartedConnecting: Bool {
    lock.withLock { didStartConnecting }
  }

  func beginConnecting() -> Bool {
    lock.withLock {
      guard !isFinished else { return false }
      didStartConnecting = true
      return true
    }
  }

  func register(_ client: any SystemProxyClient) -> Bool {
    lock.withLock {
      guard !isFinished else { return false }
      self.client = client
      return true
    }
  }

  func finish() -> (didWin: Bool, client: (any SystemProxyClient)?) {
    lock.withLock {
      guard !isFinished else { return (false, client) }
      isFinished = true
      return (true, client)
    }
  }

  var canProceed: Bool {
    lock.withLock { !isFinished }
  }

  @discardableResult
  func refreshTimeout(
    after timeout: TimeInterval,
    on queue: DispatchQueue,
    timeoutHandler: @escaping @Sendable ((any SystemProxyClient)?) -> Void,
  ) -> Bool {
    let generation: UInt? = lock.withLock {
      guard !isFinished else { return nil }
      timeoutGeneration &+= 1
      return timeoutGeneration
    }
    guard let generation else { return false }

    queue.asyncAfter(deadline: .now() + timeout) { [self] in
      let timedOutClient: (any SystemProxyClient)?? = lock.withLock {
        guard !isFinished, timeoutGeneration == generation else { return nil }
        isFinished = true
        return client
      }
      guard let timedOutClient else { return }
      timeoutHandler(timedOutClient)
    }
    return true
  }
}

private final nonisolated class ProgressReportingSystemProxyClient: SystemProxyClient, Sendable {
  private let base: any SystemProxyClient
  private let reportProgress: @Sendable () -> Void

  init(base: any SystemProxyClient, reportProgress: @escaping @Sendable () -> Void) {
    self.base = base
    self.reportProgress = reportProgress
  }

  func healthCheck() throws {
    try reporting { try base.healthCheck() }
  }

  func networkServices(usingLegacySelector: Bool) throws -> [String] {
    try reporting { try base.networkServices(usingLegacySelector: usingLegacySelector) }
  }

  func webProxyState(
    for service: String,
    usingLegacySelector: Bool,
  ) throws -> SystemProxyEndpointSnapshot {
    try reporting { try base.webProxyState(for: service, usingLegacySelector: usingLegacySelector) }
  }

  func secureWebProxyState(
    for service: String,
    usingLegacySelector: Bool,
  ) throws -> SystemProxyEndpointSnapshot {
    try reporting { try base.secureWebProxyState(for: service, usingLegacySelector: usingLegacySelector) }
  }

  func proxyBypassDomains(for service: String) throws -> [String] {
    try reporting { try base.proxyBypassDomains(for: service) }
  }

  func restoreProxyConfiguration(_ snapshot: SystemProxyServiceSnapshot) throws {
    try reporting { try base.restoreProxyConfiguration(snapshot) }
  }

  func setWebProxy(service: String, host: String, port: Int) throws {
    try reporting { try base.setWebProxy(service: service, host: host, port: port) }
  }

  func setSecureWebProxy(service: String, host: String, port: Int) throws {
    try reporting { try base.setSecureWebProxy(service: service, host: host, port: port) }
  }

  func setWebProxyState(service: String, enabled: Bool) throws {
    try reporting { try base.setWebProxyState(service: service, enabled: enabled) }
  }

  func setSecureWebProxyState(service: String, enabled: Bool) throws {
    try reporting { try base.setSecureWebProxyState(service: service, enabled: enabled) }
  }

  func setProxyBypassDomains(service: String, domains: [String]) throws {
    try reporting { try base.setProxyBypassDomains(service: service, domains: domains) }
  }

  func startWatchingProcess(pid: Int32, proxyHost: String, proxyPort: Int) throws {
    try reporting { try base.startWatchingProcess(pid: pid, proxyHost: proxyHost, proxyPort: proxyPort) }
  }

  func stopWatchingProcess() throws {
    try reporting { try base.stopWatchingProcess() }
  }

  func finishOperation() {
    base.finishOperation()
  }

  func invalidate() {
    base.invalidate()
  }

  private func reporting<Value>(_ operation: () throws -> Value) rethrows -> Value {
    defer { reportProgress() }
    return try operation()
  }
}

// swiftlint:disable:next no_unchecked_sendable
private final nonisolated class SystemProxyCompletionGate: @unchecked Sendable {
  private let lock: NSLock = .init()
  private var isFinished = false
  private var timeoutGeneration: UInt = 0

  func claim() -> Bool {
    lock.withLock {
      guard !isFinished else { return false }
      isFinished = true
      return true
    }
  }

  @discardableResult
  func refreshTimeout(
    after timeout: TimeInterval,
    on queue: DispatchQueue,
    timeoutHandler: @escaping @Sendable () -> Void,
  ) -> Bool {
    let generation: UInt? = lock.withLock {
      guard !isFinished else { return nil }
      timeoutGeneration &+= 1
      return timeoutGeneration
    }
    guard let generation else { return false }

    queue.asyncAfter(deadline: .now() + timeout) { [self] in
      let didTimeout = lock.withLock {
        guard !isFinished, timeoutGeneration == generation else { return false }
        isFinished = true
        return true
      }
      guard didTimeout else { return }
      timeoutHandler()
    }
    return true
  }
}

// swiftlint:disable:next no_unchecked_sendable
private final nonisolated class HelperPreparationProgressBroadcaster: @unchecked Sendable {
  private let lock: NSLock = .init()
  private var observers: [UUID: @Sendable () -> Void] = [:]

  func addObserver(_ observer: @escaping @Sendable () -> Void) -> UUID {
    let id = UUID()
    lock.withLock { observers[id] = observer }
    return id
  }

  func removeObserver(_ id: UUID) {
    _ = lock.withLock { observers.removeValue(forKey: id) }
  }

  func reportProgress() {
    let currentObservers = lock.withLock { Array(observers.values) }
    for currentObserver in currentObservers {
      currentObserver()
    }
  }
}

// swiftlint:disable:next no_unchecked_sendable
private final nonisolated class SystemProxyOperationQueuePool: @unchecked Sendable {
  struct Checkout: Sendable {
    var generation: UInt
    var queue: DispatchQueue
  }

  private let lock: NSLock = .init()
  private var generation: UInt = 0
  private var queue: DispatchQueue = SystemProxyOperationQueuePool.makeQueue(generation: 0)

  func checkout() -> Checkout {
    lock.withLock { Checkout(generation: generation, queue: queue) }
  }

  func abandon(generation abandonedGeneration: UInt) {
    lock.withLock {
      guard generation == abandonedGeneration else { return }
      generation &+= 1
      queue = Self.makeQueue(generation: generation)
    }
  }

  func isCurrent(generation candidate: UInt) -> Bool {
    lock.withLock { generation == candidate }
  }

  private static func makeQueue(generation: UInt) -> DispatchQueue {
    DispatchQueue(
      label: "com.whitehyun.Lens.system-proxy-transactions.\(generation)",
      qos: .userInitiated,
    )
  }
}

final nonisolated class SystemProxyCrossProcessLock: Sendable {
  // swiftlint:disable:next no_unchecked_sendable
  final class Lease: @unchecked Sendable {
    private let lock: NSLock = .init()
    private var releaseOperation: (@Sendable () -> Void)?

    init(releaseOperation: @escaping @Sendable () -> Void = {
    }) {
      self.releaseOperation = releaseOperation
    }

    deinit {
      release()
    }

    func release() {
      let operation = lock.withLock {
        defer { releaseOperation = nil }
        return releaseOperation
      }
      operation?()
    }
  }

  private let fileURL: URL?

  init(fileURL: URL?) {
    self.fileURL = fileURL
  }

  static func live() -> SystemProxyCrossProcessLock {
    let ownershipURL = FileSystemProxyOwnershipStore.live().fileURL
    return SystemProxyCrossProcessLock(
      fileURL: ownershipURL.deletingLastPathComponent()
        .appending(path: "system-proxy-operation.lock", directoryHint: .notDirectory)
    )
  }

  static func inProcessOnly() -> SystemProxyCrossProcessLock {
    SystemProxyCrossProcessLock(fileURL: nil)
  }

  func acquire(while shouldContinue: @Sendable () -> Bool) throws -> Lease? {
    guard let fileURL else { return Lease() }
    try FileManager.default.createDirectory(
      at: fileURL.deletingLastPathComponent(),
      withIntermediateDirectories: true,
    )
    let descriptor = Darwin.open(fileURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else {
      throw SystemProxyClientCallError(message: "Could not open the system proxy operation lock")
    }

    while shouldContinue() {
      if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
        return Lease {
          flock(descriptor, LOCK_UN)
          Darwin.close(descriptor)
        }
      }
      guard errno == EWOULDBLOCK || errno == EAGAIN else {
        let code = errno
        Darwin.close(descriptor)
        throw SystemProxyClientCallError(
          message: "Could not lock system proxy operations (errno \(code))"
        )
      }
      Thread.sleep(forTimeInterval: 0.005)
    }

    Darwin.close(descriptor)
    return nil
  }
}

@Observable
@MainActor
final class SystemProxyManager {
  typealias HelperPreparation = @MainActor @Sendable (
    _ reportProgress: @escaping @Sendable () -> Void
  ) async throws -> Void

  enum HelperStatus: Equatable {
    case notInstalled
    case requiresApproval
    case installed
  }

  enum OperationState: Equatable {
    case disabled
    case enabling
    case disabling
    case recovering
    case recoveryRequired
    case enabled(host: String, port: Int)
  }

  private(set) var isSystemProxyEnabled = false
  private(set) var isHelperAvailable = false
  private(set) var helperStatus: HelperStatus = .notInstalled
  private(set) var operationState: OperationState = .disabled
  private(set) var lastFailure: SystemProxyFailure?
  private(set) var wantsSystemProxyEnabled = false
  @ObservationIgnored var refreshEndpointAfterWake: (@MainActor @Sendable () async -> Void)?

  var requiresRecovery: Bool {
    operationState == .recoveryRequired
  }

  var isRoutingMacTraffic: Bool {
    guard case .enabled = operationState else { return false }
    return isSystemProxyEnabled
  }

  var shouldAttemptCleanup: Bool {
    guard operationState == .disabled, !isSystemProxyEnabled else { return true }
    guard let result = ownershipStore.loadIfAvailable() else { return true }
    switch result {
    case let .success(record):
      return record != nil
    case .failure:
      return true
    }
  }

  var shouldPreserveEnablement: Bool {
    isSystemProxyEnabled || wantsSystemProxyEnabled
  }

  private var lastProxyHost: String?
  private var lastProxyPort: Int?
  private var sleepWakeObserver: (any NSObjectProtocol)?
  private let refreshesHelperStatus: Bool
  private let helperStatusOverride: HelperStatus?
  private let manualHelperPlistExists: @Sendable () -> Bool
  private let registerHelperService: @MainActor (SMAppService) throws -> Void
  private let unregisterHelperService: @MainActor () throws -> Void
  private var operationGeneration: UInt = 0
  private var helperPreparationGeneration: UInt = 0
  private var helperPreparationTask: Task<Void, any Error>?
  private var helperRefreshInProgress = false
  private var activeHelperReplacementGeneration: UInt?
  private var hasResponsiveRegisteredHelper = false
  #if DEBUG
  // macOS: SMAppService never reports a daemon loaded by load_helper.sh.
  private var usesManuallyLoadedHelper = false
  #endif
  private let helperPreparation: HelperPreparation?
  private static let preparedHelperBuildKey = "preparedSystemProxyHelperBuild"

  private nonisolated let clientFactory: @Sendable () throws -> any SystemProxyClient
  private nonisolated let ownershipStore: SerializedSystemProxyOwnershipStore
  private nonisolated let operationLock: SystemProxyCrossProcessLock
  private nonisolated let appPID: Int32
  private nonisolated let appLaunchTime: TimeInterval?
  private nonisolated let processLaunchTime: @Sendable (Int32) -> TimeInterval?
  private nonisolated let operationTimeout: TimeInterval
  private nonisolated let currentOperationGeneration: Mutex<UInt> = .init(0)
  private nonisolated let operationQueues: SystemProxyOperationQueuePool = .init()
  private nonisolated let helperPreparationProgress: HelperPreparationProgressBroadcaster = .init()
  private nonisolated let timeoutQueue: DispatchQueue = .init(
    label: "com.whitehyun.Lens.system-proxy-timeouts",
    qos: .userInitiated,
    attributes: .concurrent,
  )

  private static let daemonPlistName = "com.whitehyun.Lens.HelperTool.plist"
  private nonisolated static let logger: Logger = .init(
    subsystem: "com.whitehyun.Lens",
    category: "SystemProxyManager",
  )

  init(
    clientFactory: @escaping @Sendable () throws -> any SystemProxyClient = {
      try XPCSystemProxyClient()
    },
    ownershipStore: any SystemProxyOwnershipStoring = FileSystemProxyOwnershipStore.live(),
    initialHelperStatus: HelperStatus? = nil,
    helperPreparation: HelperPreparation? = nil,
    manualHelperPlistExists: @escaping @Sendable () -> Bool = {
      FileManager.default.fileExists(atPath: "/Library/LaunchDaemons/com.whitehyun.Lens.HelperTool.plist")
    },
    registerHelperService: @escaping @MainActor (SMAppService) throws -> Void = { try $0.register() },
    unregisterHelperService: @escaping @MainActor () throws -> Void = {
      try SMAppService.daemon(plistName: "com.whitehyun.Lens.HelperTool.plist").unregister()
    },
    operationTimeout: TimeInterval = 5,
    operationLock: SystemProxyCrossProcessLock? = nil,
    appPID: Int32 = getpid(),
    appLaunchTime: TimeInterval? = nil,
    processLaunchTime: (@Sendable (Int32) -> TimeInterval?)? = nil,
  ) {
    self.clientFactory = clientFactory
    self.ownershipStore = SerializedSystemProxyOwnershipStore(base: ownershipStore)
    self.operationLock = operationLock ?? (
      ownershipStore is FileSystemProxyOwnershipStore
        ? .live()
        : .inProcessOnly()
    )
    self.appPID = appPID
    self.processLaunchTime = processLaunchTime ?? Self.runningLensLaunchTime
    self.appLaunchTime = appLaunchTime ?? self.processLaunchTime(appPID)
    self.operationTimeout = operationTimeout
    refreshesHelperStatus = initialHelperStatus == nil
    helperStatusOverride = initialHelperStatus
    self.manualHelperPlistExists = manualHelperPlistExists
    self.registerHelperService = registerHelperService
    self.unregisterHelperService = unregisterHelperService
    self.helperPreparation = helperPreparation

    if let initialHelperStatus {
      helperStatus = initialHelperStatus
      isHelperAvailable = initialHelperStatus == .installed
    } else {
      refreshHelperStatus()
    }
  }

  func installHelper() throws {
    let service = SMAppService.daemon(plistName: Self.daemonPlistName)
    try registerHelper(service)
    refreshHelperStatus()
    recordPreparedHelperBuild()
  }

  func prepareHelper() async throws {
    try Task.checkCancellation()
    #if DEBUG
    guard helperStatus != .installed || usesManuallyLoadedHelper || hasResponsiveRegisteredHelper else { return }
    let manuallyLoaded = try await probeManuallyLoadedHelper()
    try Task.checkCancellation()
    if manuallyLoaded {
      return
    }
    #else
    guard helperStatus != .installed || hasResponsiveRegisteredHelper else { return }
    #endif
    if try await probeRegisteredHelperRequiringApproval() {
      return
    }
    try installHelper()
  }

  private func registerHelper(_ service: SMAppService) throws {
    do {
      try registerHelperService(service)
    } catch {
      refreshHelperStatus()
      guard helperStatus != .notInstalled else { throw error }
    }
  }

  func uninstallHelper() throws {
    cancelEnableIntent()
    guard !helperRefreshInProgress else { throw SystemProxyClientCallError(message: "Helper update is in progress") }
    try restoreOwnedProxyBeforeHelperUninstall()
    #if DEBUG
    if usesManuallyLoadedHelper {
      if registeredHelperStatus() != .notInstalled {
        try unregisterHelperService()
      }
      throw SystemProxyClientCallError(
        message: """
          This helper was loaded manually by load_helper.sh. Proxy settings have been restored. \
          Quit Lens, then run this command to unload the daemon and remove both installed files. \
          If bootout fails, do not delete the files until the daemon is confirmed stopped:
          sudo launchctl bootout system/com.whitehyun.Lens.HelperTool && \
          sudo rm /Library/LaunchDaemons/com.whitehyun.Lens.HelperTool.plist /Library/PrivilegedHelperTools/LensHelper
          """
      )
    }
    #endif
    try unregisterHelperService()
    hasResponsiveRegisteredHelper = false
    helperStatus = .notInstalled
    isHelperAvailable = false
  }

  func restoreOwnedProxyBeforeHelperUninstall() throws {
    cancelEnableIntent()
    guard shouldAttemptCleanup else { return }
    let generation = beginOperation(.disabling)
    if case let .failure(failure) = disableSystemProxyBlocking() {
      guard generation == operationGeneration else { throw failure }
      lastFailure = failure
      operationState = .recoveryRequired
      throw failure
    }
    guard generation == operationGeneration else { return }
    isSystemProxyEnabled = false
    wantsSystemProxyEnabled = false
    operationState = .disabled
    lastFailure = nil
    lastProxyHost = nil
    lastProxyPort = nil
    stopSleepWakeMonitoring()
  }

  private func registeredHelperStatus() -> HelperStatus {
    if let helperStatusOverride {
      return helperStatusOverride
    }
    let service = SMAppService.daemon(plistName: Self.daemonPlistName)
    switch service.status {
    case .notRegistered, .notFound:
      return .notInstalled
    case .requiresApproval:
      return .requiresApproval
    case .enabled:
      return .installed
    @unknown default:
      return .notInstalled
    }
  }

  func refreshHelperStatus() {
    helperStatus = registeredHelperStatus()
    if helperStatus != .requiresApproval {
      hasResponsiveRegisteredHelper = false
    } else if hasResponsiveRegisteredHelper {
      helperStatus = .installed
    }

    #if DEBUG
    if usesManuallyLoadedHelper {
      helperStatus = .installed
    }
    #endif

    isHelperAvailable = helperStatus == .installed
  }

  func refreshHelperStatusDetectingManualLoad() async {
    refreshHelperStatus()
    #if DEBUG
    _ = try? await probeManuallyLoadedHelper()
    if usesManuallyLoadedHelper {
      return
    }
    #endif
    _ = try? await probeRegisteredHelperRequiringApproval()
  }

  @discardableResult
  private func probeRegisteredHelperRequiringApproval() async throws -> Bool {
    #if DEBUG
    guard !manualHelperPlistExists() else { return false }
    #endif
    guard registeredHelperStatus() == .requiresApproval else { return false }
    let generation = operationGeneration
    let probe: Result<Void, SystemProxyFailure> = await withClient(isAvailabilityProbe: true) { _, _ in .success(()) }
    try Task.checkCancellation()
    guard
      generation == operationGeneration,
      helperStatus != .notInstalled,
      registeredHelperStatus() == .requiresApproval
    else {
      throw CancellationError()
    }
    switch probe {
    case .success:
      if !hasResponsiveRegisteredHelper {
        Self.logger.notice("Helper responded while ServiceManagement reports pending approval")
      }
      hasResponsiveRegisteredHelper = true

    case let .failure(failure):
      if failure.stage == .waitForHelper {
        throw failure
      }
      hasResponsiveRegisteredHelper = false
    }
    refreshHelperStatus()
    return hasResponsiveRegisteredHelper
  }

  #if DEBUG
  @discardableResult
  private func probeManuallyLoadedHelper() async throws -> Bool {
    guard helperStatus != .installed || usesManuallyLoadedHelper else { return false }
    guard manualHelperPlistExists() else {
      setUsesManuallyLoadedHelper(false)
      return false
    }
    let probe: Result<Void, SystemProxyFailure> = await withClient(isAvailabilityProbe: true) { _, _ in .success(()) }
    switch probe {
    case .success:
      setUsesManuallyLoadedHelper(true)
      return true

    case let .failure(failure):
      if failure.stage == .waitForHelper {
        throw failure
      }
      Self.logger.debug("Manually loaded helper did not answer: \(failure.localizedDescription, privacy: .public)")
      setUsesManuallyLoadedHelper(false)
      return false
    }
  }

  private func setUsesManuallyLoadedHelper(_ isLoaded: Bool) {
    guard usesManuallyLoadedHelper != isLoaded else { return }
    usesManuallyLoadedHelper = isLoaded
    if isLoaded {
      Self.logger.notice("Using the helper daemon loaded by load_helper.sh (DEBUG build)")
    }
    refreshHelperStatus()
  }
  #endif

  func refreshEnabledConfiguration() async {
    guard
      isSystemProxyEnabled,
      case let .enabled(host, port) = operationState
    else { return }

    let result: Result<Bool, SystemProxyFailure> = await withClient { client, _ in
      Self.systemProxyConfigurationMatches(client: client, host: host, port: port)
    }
    guard
      isSystemProxyEnabled,
      operationState == .enabled(host: host, port: port)
    else { return }

    switch result {
    case .success(true):
      break

    case .success(false):
      isSystemProxyEnabled = false
      operationState = .disabled

    case let .failure(failure):
      lastFailure = failure
      operationState = .recoveryRequired
      if [.connect, .helperHealthCheck, .helperCommunication].contains(failure.stage) {
        isHelperAvailable = false
      }
    }
  }

  nonisolated static func systemProxyConfigurationMatches(
    client: any SystemProxyClient,
    host: String,
    port: Int,
  ) -> Result<Bool, SystemProxyFailure> {
    do {
      let services = try client.networkServices(usingLegacySelector: false)
      guard !services.isEmpty else { return .success(false) }
      for service in services {
        let web = try client.webProxyState(for: service, usingLegacySelector: false)
        let secureWeb = try client.secureWebProxyState(for: service, usingLegacySelector: false)
        guard
          web.isEnabled,
          web.host == host,
          web.port == port,
          secureWeb.isEnabled,
          secureWeb.host == host,
          secureWeb.port == port
        else { return .success(false) }
      }
      return .success(true)
    } catch {
      return .failure(SystemProxyFailure(
        stage: .helperCommunication,
        message: error.localizedDescription,
      ))
    }
  }

  func cancelEnableIntent() {
    wantsSystemProxyEnabled = false
  }

  @discardableResult
  func autoEnableSystemProxy(host: String, port: Int) async -> Result<Void, SystemProxyFailure> {
    wantsSystemProxyEnabled = true
    let recoveryWasRequired = isSystemProxyEnabled || requiresRecovery
    let generation = beginOperation(.enabling)
    do {
      try await prepareHelper()
      try Task.checkCancellation()
    } catch {
      guard generation == operationGeneration else { return .success(()) }
      let failure = (error as? SystemProxyFailure) ?? SystemProxyFailure(
        stage: .installHelper,
        message: error.localizedDescription,
      )
      lastFailure = failure
      if !(error is CancellationError), (error as? SystemProxyFailure)?.stage != .waitForHelper {
        isHelperAvailable = false
      }
      let retainsRecovery: Bool =
        switch ownershipStore.loadIfAvailable() {
        case let .success(record):
          (recoveryWasRequired || record != nil) && !Self.hasLiveForeignOwner(
            record: record,
            currentPID: appPID,
            processLaunchTime: processLaunchTime,
          )

        case .failure, .none:
          true
        }
      operationState = retainsRecovery ? .recoveryRequired : .disabled
      if !retainsRecovery {
        isSystemProxyEnabled = false
        stopSleepWakeMonitoring()
      }
      if error is CancellationError {
        wantsSystemProxyEnabled = false
      }
      return .failure(failure)
    }

    guard generation == operationGeneration else { return .success(()) }

    let ownershipStore = ownershipStore
    let appPID = appPID
    let appLaunchTime = appLaunchTime
    let processLaunchTime = processLaunchTime
    let result = await withPreparedClient(legacyOrphanPort: port) { client, clientOperationIsCurrent in
      let isCurrent = SystemProxyOperationFence {
        self.isCurrentOperation(generation) && clientOperationIsCurrent()
      }
      guard isCurrent() else { return .success(()) }
      do {
        if
          try Self.hasLiveForeignOwner(
            in: ownershipStore,
            currentPID: appPID,
            processLaunchTime: processLaunchTime,
          ) {
          return .failure(Self.liveOwnerFailure())
        }
      } catch {
        return .failure(SystemProxyFailure(stage: .persistOwnership, message: error.localizedDescription))
      }
      return SystemProxyTransaction.enable(
        client: client,
        ownershipStore: ownershipStore,
        host: host,
        port: port,
        bypassDomains: Self.defaultBypassDomains,
        appPID: appPID,
        appLaunchTime: appLaunchTime,
        isCurrent: isCurrent,
      ).map { _ in () }
    }

    guard generation == operationGeneration else { return result }

    switch result {
    case .success:
      isHelperAvailable = true
      isSystemProxyEnabled = true
      operationState = .enabled(host: host, port: port)
      lastProxyHost = host
      lastProxyPort = port
      startSleepWakeMonitoring()

    case let .failure(failure):
      lastFailure = failure
      if [.connect, .helperHealthCheck, .helperCommunication].contains(failure.stage) {
        isHelperAvailable = false
      }
      let retainsOwnership: Bool =
        if failure.stage == .liveOwner {
          false
        } else {
          switch ownershipStore.loadIfAvailable() {
          case let .success(record):
            record != nil
          case .failure, .none:
            true
          }
        }
      isSystemProxyEnabled = retainsOwnership
      operationState = retainsOwnership || failure.requiresRecovery ? .recoveryRequired : .disabled
      if !retainsOwnership {
        stopSleepWakeMonitoring()
      }
      Self.logger.error("Failed to enable system proxy: \(failure.localizedDescription, privacy: .public)")
    }
    return result
  }

  private func refreshBundledHelper(
    legacyOrphanPort: Int?,
    preparationGeneration: UInt,
    reportProgress: @escaping @Sendable () -> Void,
  ) async throws {
    reportProgress()
    let service = SMAppService.daemon(plistName: Self.daemonPlistName)
    guard service.status == .enabled else { return }
    guard UserDefaults.standard.string(forKey: Self.preparedHelperBuildKey) != Self.currentAppBuild else { return }
    try Task.checkCancellation()
    let restoredOwnership = try await restoreSystemProxyBeforeHelperRefresh().get()
    reportProgress()
    if !restoredOwnership, let legacyOrphanPort {
      try await cleanOrphan(port: legacyOrphanPort, usingLegacySelectors: true)
      reportProgress()
    }
    try Task.checkCancellation()
    activeHelperReplacementGeneration = preparationGeneration
    defer {
      if activeHelperReplacementGeneration == preparationGeneration {
        activeHelperReplacementGeneration = nil
      }
    }
    try await service.unregister()
    reportProgress()
    try registerHelper(service)
    reportProgress()
    refreshHelperStatus()
    if !restoredOwnership, let legacyOrphanPort, helperStatus == .installed {
      try await cleanOrphan(port: legacyOrphanPort)
      reportProgress()
    }
    recordPreparedHelperBuild()
  }

  nonisolated func restoreSystemProxyBeforeHelperRefresh() async -> Result<Bool, SystemProxyFailure> {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        let result = self.disableSystemProxyBlocking()
        if
          case let .failure(failure) = result,
          [.connect, .helperHealthCheck, .helperCommunication].contains(failure.stage) {
          continuation.resume(returning: self.disableSystemProxyBlocking(performHealthCheck: false))
        } else {
          continuation.resume(returning: result)
        }
      }
    }
  }

  private func recordPreparedHelperBuild() {
    guard refreshesHelperStatus, helperStatus != .notInstalled else { return }
    UserDefaults.standard.set(Self.currentAppBuild, forKey: Self.preparedHelperBuildKey)
  }

  private func cleanOrphan(port: Int, usingLegacySelectors: Bool = false) async throws {
    _ = try await withClient(performHealthCheck: !usingLegacySelectors) { client, isCurrent in
      Self.cleanLegacyOrphan(
        client: client,
        expectedPort: port,
        localAddresses: Self.localInterfaceAddresses(),
        usingLegacySelectors: usingLegacySelectors,
        isCurrent: isCurrent,
      )
    }.get()
  }

  private static var currentAppBuild: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
  }

  @discardableResult
  func disableSystemProxy() async -> Result<Void, SystemProxyFailure> {
    wantsSystemProxyEnabled = false
    let generation = beginOperation(.disabling)
    let ownershipStore = ownershipStore
    let appPID = appPID
    let processLaunchTime = processLaunchTime
    let result = await withPreparedClient(legacyOrphanPort: lastProxyPort) { client, clientOperationIsCurrent in
      let isCurrent = SystemProxyOperationFence {
        self.isCurrentOperation(generation) && clientOperationIsCurrent()
      }
      guard isCurrent() else { return .success(()) }
      do {
        if
          try Self.hasLiveForeignOwner(
            in: ownershipStore,
            currentPID: appPID,
            processLaunchTime: processLaunchTime,
          ) {
          return .failure(Self.liveOwnerFailure())
        }
      } catch {
        return .failure(SystemProxyFailure(stage: .restore, message: error.localizedDescription))
      }
      return SystemProxyTransaction.disable(
        client: client,
        ownershipStore: ownershipStore,
        isCurrent: isCurrent,
      )
    }

    guard generation == operationGeneration else { return result }

    switch result {
    case .success:
      isSystemProxyEnabled = false
      operationState = .disabled
      stopSleepWakeMonitoring()
      lastProxyHost = nil
      lastProxyPort = nil

    case let .failure(failure):
      lastFailure = failure
      if failure.stage == .liveOwner {
        isSystemProxyEnabled = false
        operationState = .disabled
      } else {
        operationState = .recoveryRequired
      }
      stopSleepWakeMonitoring()
      Self.logger.error("Failed to disable system proxy: \(failure.localizedDescription, privacy: .public)")
    }
    return result
  }

  @discardableResult
  nonisolated func disableSystemProxyBlocking(
    performHealthCheck: Bool = true
  ) -> Result<Bool, SystemProxyFailure> {
    let semaphore = DispatchSemaphore(value: 0)
    let clientFactory = clientFactory
    let ownershipStore = ownershipStore
    let appPID = appPID
    let processLaunchTime = processLaunchTime
    let operationLock = operationLock
    let operationQueues = operationQueues
    let checkout = operationQueues.checkout()
    let operationQueue = checkout.queue
    let timeoutQueue = timeoutQueue
    let operationTimeout = operationTimeout
    let helperPreparationProgress = helperPreparationProgress
    let resultBox = Mutex<Result<Bool, SystemProxyFailure>?>(nil)
    let gate = SystemProxyClientCallGate()
    let timeoutHandler: @Sendable ((any SystemProxyClient)?) -> Void = { client in
      operationQueues.abandon(generation: checkout.generation)
      client?.invalidate()
      let failure = SystemProxyFailure(
        stage: .helperCommunication,
        message: Self.timeoutMessage(seconds: operationTimeout, operation: "restoring system proxy"),
      )
      resultBox.withLock { $0 = .failure(failure) }
      Self.logHelperFailure(
        failure,
        timeout: operationTimeout,
        diagnosticContext: "blocking-cleanup",
      )
      semaphore.signal()
    }
    gate.refreshTimeout(after: operationTimeout, on: timeoutQueue, timeoutHandler: timeoutHandler)

    operationQueue.async {
      let result: Result<Bool, SystemProxyFailure>
      do {
        guard operationQueues.isCurrent(generation: checkout.generation) else {
          let completion = gate.finish()
          guard completion.didWin else { return }
          resultBox.withLock {
            $0 = .failure(SystemProxyFailure(
              stage: .helperCommunication,
              message: "System proxy cleanup was superseded by a newer operation",
            ))
          }
          semaphore.signal()
          return
        }
        guard let lease = try operationLock.acquire(while: { gate.canProceed }) else { return }
        defer { lease.release() }
        let client = try clientFactory()
        guard gate.register(client) else {
          client.invalidate()
          return
        }
        let reportingClient = ProgressReportingSystemProxyClient(base: client) {
          gate.refreshTimeout(after: operationTimeout, on: timeoutQueue, timeoutHandler: timeoutHandler)
          helperPreparationProgress.reportProgress()
        }
        defer {
          client.finishOperation()
          client.invalidate()
        }
        if
          try Self.hasLiveForeignOwner(
            in: ownershipStore,
            currentPID: appPID,
            processLaunchTime: processLaunchTime,
          ) {
          result = .failure(Self.liveOwnerFailure())
          let completion = gate.finish()
          guard completion.didWin else { return }
          resultBox.withLock { $0 = result }
          semaphore.signal()
          return
        }
        if performHealthCheck {
          do {
            try reportingClient.healthCheck()
            guard gate.canProceed else { return }
          } catch {
            result = .failure(SystemProxyFailure(
              stage: .helperHealthCheck,
              message: error.localizedDescription,
            ))
            let completion = gate.finish()
            guard completion.didWin else { return }
            resultBox.withLock { $0 = result }
            semaphore.signal()
            return
          }
        }
        result = SystemProxyTransaction.recoverOwnedProxy(
          client: reportingClient,
          ownershipStore: ownershipStore,
          isCurrent: SystemProxyOperationFence { gate.canProceed },
        )
      } catch {
        result = .failure(SystemProxyFailure(
          stage: .connect,
          message: error.localizedDescription,
        ))
      }
      let completion = gate.finish()
      guard completion.didWin else { return }
      resultBox.withLock { $0 = result }
      semaphore.signal()
    }

    semaphore.wait()

    let result = resultBox.withLock { $0 } ?? .failure(SystemProxyFailure(
      stage: .restore,
      message: "System proxy cleanup completed without a result",
    ))
    if case let .failure(failure) = result {
      Self.logger.error("Failed to restore system proxy during shutdown: \(failure.localizedDescription, privacy: .public)")
    }
    return result
  }

  private func startSleepWakeMonitoring() {
    guard sleepWakeObserver == nil else { return }
    sleepWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification,
      object: nil,
      queue: .main,
    ) { [weak self] _ in
      guard let self else { return }
      Task { @MainActor in
        guard
          case .enabled = self.operationState,
          self.isSystemProxyEnabled,
          let host = self.lastProxyHost,
          let port = self.lastProxyPort
        else { return }
        Self.logger.info("Re-enabling system proxy after wake from sleep")
        if let refreshEndpointAfterWake = self.refreshEndpointAfterWake {
          await refreshEndpointAfterWake()
        } else {
          await self.autoEnableSystemProxy(host: host, port: port)
        }
      }
    }
  }

  private func stopSleepWakeMonitoring() {
    if let observer = sleepWakeObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
      sleepWakeObserver = nil
    }
  }

  @discardableResult
  func checkAndCleanOrphanedProxy(expectedPort: Int) async -> Bool {
    let generation = beginOperation(.recovering)
    let ownershipStore = ownershipStore
    let appPID = appPID
    let processLaunchTime = processLaunchTime
    let localAddresses = Self.localInterfaceAddresses()
    let hasDurableOwnership: Bool

    switch ownershipStore.loadIfAvailable() {
    case let .success(record):
      hasDurableOwnership = record != nil
    case .none:
      hasDurableOwnership = true
    case let .failure(error):
      guard generation == operationGeneration else { return false }
      let failure = SystemProxyFailure(
        stage: .restore,
        message: error.localizedDescription,
      )
      lastFailure = failure
      operationState = .recoveryRequired
      Self.logger.error("Failed to read system proxy ownership: \(failure.localizedDescription, privacy: .public)")
      return false
    }

    let result: Result<Bool, SystemProxyFailure> = await withPreparedClient(
      legacyOrphanPort: expectedPort
    ) { client, clientOperationIsCurrent in
      let isCurrent = SystemProxyOperationFence {
        self.isCurrentOperation(generation) && clientOperationIsCurrent()
      }
      guard isCurrent() else { return .success(false) }
      do {
        if
          try Self.hasLiveForeignOwner(
            in: ownershipStore,
            currentPID: appPID,
            processLaunchTime: processLaunchTime,
          ) {
          return .success(false)
        }
      } catch {
        return .failure(SystemProxyFailure(stage: .restore, message: error.localizedDescription))
      }
      switch SystemProxyTransaction.recoverOwnedProxy(
        client: client,
        ownershipStore: ownershipStore,
        isCurrent: isCurrent,
      ) {
      case let .success(recovered) where recovered:
        return .success(true)

      case .success:
        guard !hasDurableOwnership else { return .success(true) }
        return Self.cleanLegacyOrphan(
          client: client,
          expectedPort: expectedPort,
          localAddresses: localAddresses,
          isCurrent: isCurrent,
        )

      case let .failure(failure):
        return .failure(failure)
      }
    }

    guard generation == operationGeneration else {
      return (try? result.get()) ?? false
    }

    switch result {
    case let .success(foundOrphan):
      operationState = .disabled
      isSystemProxyEnabled = false
      if foundOrphan {
        Self.logger.info("Restored system proxy settings from a previous Lens session")
      }
      return foundOrphan

    case let .failure(failure):
      guard hasDurableOwnership else {
        operationState = .disabled
        Self.logger.debug("Could not check for a legacy orphaned proxy: \(failure.localizedDescription, privacy: .public)")
        return false
      }
      lastFailure = failure
      operationState = .recoveryRequired
      Self.logger.error("Failed to recover orphaned system proxy: \(failure.localizedDescription, privacy: .public)")
      return false
    }
  }

  private func beginOperation(_ state: OperationState) -> UInt {
    operationGeneration &+= 1
    currentOperationGeneration.withLock { $0 = operationGeneration }
    operationState = state
    lastFailure = nil
    return operationGeneration
  }

  private func withClient<Value: Sendable>(
    performHealthCheck: Bool = true,
    isAvailabilityProbe: Bool = false,
    _ operation: @escaping @Sendable (
      any SystemProxyClient,
      SystemProxyOperationFence,
    ) -> Result<Value, SystemProxyFailure>,
  ) async -> Result<Value, SystemProxyFailure> {
    let clientFactory = clientFactory
    let operationLock = operationLock
    let operationQueues = operationQueues
    let checkout = operationQueues.checkout()
    let operationQueue = checkout.queue
    let timeoutQueue = timeoutQueue
    let operationTimeout = operationTimeout
    let helperPreparationProgress = helperPreparationProgress
    let diagnosticContext = helperDiagnosticContext
    return await withCheckedContinuation { continuation in
      let gate = SystemProxyClientCallGate()
      let timeoutHandler: @Sendable ((any SystemProxyClient)?) -> Void = { client in
        let waitedWithoutConnecting = isAvailabilityProbe && !gate.hasStartedConnecting
        if !waitedWithoutConnecting {
          operationQueues.abandon(generation: checkout.generation)
        }
        client?.invalidate()
        let failure = SystemProxyFailure(
          stage: waitedWithoutConnecting ? .waitForHelper : .helperCommunication,
          message: Self.timeoutMessage(
            seconds: operationTimeout,
            operation: waitedWithoutConnecting
              ? "waiting for another system proxy operation"
              : "contacting the privileged helper",
          ),
        )
        Self.logHelperFailure(
          failure,
          timeout: operationTimeout,
          diagnosticContext: diagnosticContext,
        )
        continuation.resume(returning: .failure(failure))
      }
      gate.refreshTimeout(after: operationTimeout, on: timeoutQueue, timeoutHandler: timeoutHandler)

      operationQueue.async {
        let result: Result<Value, SystemProxyFailure>
        do {
          guard operationQueues.isCurrent(generation: checkout.generation) else {
            let completion = gate.finish()
            guard completion.didWin else { return }
            continuation.resume(returning: .failure(SystemProxyFailure(
              stage: isAvailabilityProbe ? .waitForHelper : .helperCommunication,
              message: "System proxy operation was superseded by a newer operation",
            )))
            return
          }
          guard let lease = try operationLock.acquire(while: { gate.canProceed }) else { return }
          defer { lease.release() }
          guard gate.beginConnecting() else { return }
          let client = try clientFactory()
          guard gate.register(client) else {
            client.invalidate()
            return
          }
          let reportingClient = ProgressReportingSystemProxyClient(base: client) {
            gate.refreshTimeout(after: operationTimeout, on: timeoutQueue, timeoutHandler: timeoutHandler)
            helperPreparationProgress.reportProgress()
          }
          defer {
            client.finishOperation()
            client.invalidate()
          }
          if performHealthCheck {
            do {
              try reportingClient.healthCheck()
              guard gate.canProceed else { return }
              result = operation(reportingClient, SystemProxyOperationFence { gate.canProceed })
            } catch {
              result = .failure(SystemProxyFailure(
                stage: .helperHealthCheck,
                message: error.localizedDescription,
              ))
            }
          } else {
            result = operation(reportingClient, SystemProxyOperationFence { gate.canProceed })
          }
        } catch {
          result = .failure(SystemProxyFailure(
            stage: isAvailabilityProbe && !gate.hasStartedConnecting ? .waitForHelper : .connect,
            message: error.localizedDescription,
          ))
        }
        let completion = gate.finish()
        guard completion.didWin else { return }
        if
          case let .failure(failure) = result,
          [.connect, .helperHealthCheck].contains(failure.stage) {
          Self.logHelperFailure(
            failure,
            timeout: operationTimeout,
            diagnosticContext: diagnosticContext,
          )
        }
        continuation.resume(returning: result)
      }
    }
  }

  private func withPreparedClient<Value: Sendable>(
    legacyOrphanPort: Int? = nil,
    _ operation: @escaping @Sendable (
      any SystemProxyClient,
      SystemProxyOperationFence,
    ) -> Result<Value, SystemProxyFailure>,
  ) async -> Result<Value, SystemProxyFailure> {
    if helperPreparation != nil || refreshesHelperStatus {
      let task: Task<Void, any Error>
      let preparationGeneration: UInt
      if let existingTask = helperPreparationTask {
        task = existingTask
        preparationGeneration = helperPreparationGeneration
      } else {
        helperPreparationGeneration &+= 1
        preparationGeneration = helperPreparationGeneration
        helperRefreshInProgress = true
        let reportProgress: @Sendable () -> Void = { [helperPreparationProgress] in
          helperPreparationProgress.reportProgress()
        }
        task = Task {
          defer { completeHelperPreparation(generation: preparationGeneration) }
          if let helperPreparation {
            try await helperPreparation(reportProgress)
          } else {
            try await refreshBundledHelper(
              legacyOrphanPort: legacyOrphanPort,
              preparationGeneration: preparationGeneration,
              reportProgress: reportProgress,
            )
          }
        }
        helperPreparationTask = task
      }
      do {
        try await awaitHelperPreparation(task)
        if preparationGeneration == helperPreparationGeneration {
          refreshHelperStatus()
        }
      } catch {
        task.cancel()
        if
          preparationGeneration == helperPreparationGeneration,
          activeHelperReplacementGeneration != preparationGeneration {
          helperPreparationTask = nil
          helperRefreshInProgress = false
        }
        if let failure = error as? SystemProxyFailure {
          return .failure(failure)
        }
        return .failure(SystemProxyFailure(stage: .installHelper, message: error.localizedDescription))
      }
    }
    return await withClient(operation)
  }

  private func completeHelperPreparation(generation: UInt) {
    guard generation == helperPreparationGeneration else { return }
    helperPreparationTask = nil
    helperRefreshInProgress = false
  }

  private func awaitHelperPreparation(_ task: Task<Void, any Error>) async throws {
    let operationTimeout = operationTimeout
    let timeoutQueue = timeoutQueue
    let helperPreparationProgress = helperPreparationProgress
    let diagnosticContext = helperDiagnosticContext
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
      let gate = SystemProxyCompletionGate()
      let observerID = Mutex<UUID?>(nil)
      let timeoutHandler: @Sendable () -> Void = {
        if let id = observerID.withLock({ $0 }) {
          helperPreparationProgress.removeObserver(id)
        }
        task.cancel()
        let error = SystemProxyClientCallError(
          message: Self.timeoutMessage(seconds: operationTimeout, operation: "preparing the privileged helper")
        )
        Self.logHelperFailure(
          SystemProxyFailure(stage: .installHelper, message: error.localizedDescription),
          timeout: operationTimeout,
          diagnosticContext: diagnosticContext,
        )
        continuation.resume(throwing: error)
      }
      let id = helperPreparationProgress.addObserver {
        gate.refreshTimeout(after: operationTimeout, on: timeoutQueue, timeoutHandler: timeoutHandler)
      }
      observerID.withLock { $0 = id }
      gate.refreshTimeout(after: operationTimeout, on: timeoutQueue, timeoutHandler: timeoutHandler)

      Task {
        let result = await task.result
        guard gate.claim() else { return }
        helperPreparationProgress.removeObserver(id)
        continuation.resume(with: result)
      }
    }
  }

  private var helperDiagnosticContext: String {
    "build=\(Self.currentAppBuild) app=\(Bundle.main.bundleURL.path) helperStatus=\(String(describing: helperStatus))"
  }

  private nonisolated static func timeoutMessage(seconds: TimeInterval, operation: String) -> String {
    "Timed out after \(seconds.formatted(.number.precision(.fractionLength(0 ... 1)))) seconds while \(operation)"
  }

  private nonisolated static func hasLiveForeignOwner(
    in ownershipStore: any SystemProxyOwnershipStoring,
    currentPID: Int32,
    processLaunchTime: @Sendable (Int32) -> TimeInterval?,
  ) throws -> Bool {
    try hasLiveForeignOwner(
      record: ownershipStore.load(),
      currentPID: currentPID,
      processLaunchTime: processLaunchTime,
    )
  }

  private nonisolated static func hasLiveForeignOwner(
    record: SystemProxyOwnershipRecord?,
    currentPID: Int32,
    processLaunchTime: @Sendable (Int32) -> TimeInterval?,
  ) -> Bool {
    guard
      let record,
      record.appPID > 0,
      record.appPID != currentPID
    else { return false }
    guard let runningLaunchTime = processLaunchTime(record.appPID) else {
      return false
    }
    guard let recordedLaunchTime = record.appLaunchTime else {
      return true
    }
    return abs(runningLaunchTime - recordedLaunchTime) < 0.5
  }

  private nonisolated static func runningLensLaunchTime(_ pid: Int32) -> TimeInterval? {
    guard
      let application = NSRunningApplication(processIdentifier: pid),
      application.bundleIdentifier == Bundle.main.bundleIdentifier
    else { return nil }
    return application.launchDate?.timeIntervalSince1970
  }

  private nonisolated static func liveOwnerFailure() -> SystemProxyFailure {
    SystemProxyFailure(
      stage: .liveOwner,
      message: "Another running Lens process owns the macOS system proxy",
    )
  }

  private nonisolated static func logHelperFailure(
    _ failure: SystemProxyFailure,
    timeout: TimeInterval,
    diagnosticContext: String,
  ) {
    logger.error(
      """
      Helper operation failed stage=\(failure.stage.rawValue, privacy: .public) \
      timeout=\(timeout, privacy: .public)s \(diagnosticContext, privacy: .public) \
      message=\(failure.message, privacy: .public)
      """
    )
  }

  nonisolated static func cleanLegacyOrphan(
    client: any SystemProxyClient,
    expectedPort: Int,
    localAddresses: Set<String>,
    usingLegacySelectors: Bool = false,
    isCurrent: SystemProxyOperationFence = .alwaysCurrent,
  ) -> Result<Bool, SystemProxyFailure> {
    do {
      guard isCurrent() else {
        return .failure(SystemProxyFailure(
          stage: .helperCommunication,
          message: "The system proxy operation was superseded after its helper call timed out",
        ))
      }
      let services = try client.networkServices(usingLegacySelector: usingLegacySelectors)
      var foundOrphan = false
      for service in services {
        guard isCurrent() else {
          return .failure(SystemProxyFailure(
            stage: .helperCommunication,
            service: service,
            message: "The system proxy operation was superseded after its helper call timed out",
          ))
        }
        let web = try client.webProxyState(for: service, usingLegacySelector: usingLegacySelectors)
        let secureWeb = try client.secureWebProxyState(for: service, usingLegacySelector: usingLegacySelectors)
        let ownsWeb = web.isEnabled && localAddresses.contains(web.host) && web.port == expectedPort
        let ownsSecureWeb = secureWeb.isEnabled && localAddresses.contains(secureWeb.host)
          && secureWeb.port == expectedPort
        if ownsWeb {
          guard isCurrent() else {
            return .failure(SystemProxyFailure(
              stage: .helperCommunication,
              service: service,
              message: "The system proxy operation was superseded after its helper call timed out",
            ))
          }
          try client.setWebProxyState(service: service, enabled: false)
          foundOrphan = true
        }
        if ownsSecureWeb {
          guard isCurrent() else {
            return .failure(SystemProxyFailure(
              stage: .helperCommunication,
              service: service,
              message: "The system proxy operation was superseded after its helper call timed out",
            ))
          }
          try client.setSecureWebProxyState(service: service, enabled: false)
          foundOrphan = true
        }
      }
      guard foundOrphan else { return .success(false) }
      guard isCurrent() else {
        return .failure(SystemProxyFailure(
          stage: .helperCommunication,
          message: "The system proxy operation was superseded after its helper call timed out",
        ))
      }
      try client.stopWatchingProcess()
      return .success(true)
    } catch {
      return .failure(SystemProxyFailure(
        stage: .disableLegacyProxy,
        message: error.localizedDescription,
      ))
    }
  }

  private nonisolated static func localInterfaceAddresses() -> Set<String> {
    var addresses: Set = ["127.0.0.1", "localhost", "::1"]
    var firstAddress: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&firstAddress) == 0, let firstAddress else { return addresses }
    defer { freeifaddrs(firstAddress) }

    for pointer in sequence(first: firstAddress, next: { $0.pointee.ifa_next }) {
      guard let socketAddress = pointer.pointee.ifa_addr else { continue }
      let family = Int32(socketAddress.pointee.sa_family)
      guard family == AF_INET || family == AF_INET6 else { continue }

      var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      let result = getnameinfo(
        socketAddress,
        socklen_t(socketAddress.pointee.sa_len),
        &host,
        socklen_t(host.count),
        nil,
        0,
        NI_NUMERICHOST,
      )
      if result == 0 {
        let length = host.firstIndex(of: 0) ?? host.endIndex
        addresses.insert(String(decoding: host[..<length].map(UInt8.init(bitPattern:)), as: UTF8.self))
      }
    }
    return addresses
  }

  private nonisolated func isCurrentOperation(_ generation: UInt) -> Bool {
    currentOperationGeneration.withLock { $0 == generation }
  }

  private nonisolated static let defaultBypassDomains = [
    "localhost",
    "127.0.0.1",
    "*.local",
    "169.254/16",
    "apple.com",
    "icloud.com",
    "icloud-content.com",
    "mzstatic.com",
    "apple-dns.net",
    "appleiphonecell.com",
    "cdn-apple.com",
  ]
}
