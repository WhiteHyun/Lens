import Foundation
import Synchronization

public struct ListenerActivity: Sendable, Codable, Equatable {
  public var connections = 0
  public var clientTLSFailures = 0
  public var captures = 0

  public init() {
  }
}

@MainActor
public protocol TrafficRecordingObserver: AnyObject {
  func trafficStore(_ store: TrafficStore, didRecordRequest transaction: HttpTransaction)
  func trafficStore(_ store: TrafficStore, didUpdateResponse transaction: HttpTransaction)
  func trafficStore(_ store: TrafficStore, didFail transaction: HttpTransaction)
  func trafficStore(_ store: TrafficStore, didUpgradeWebSocket transaction: HttpTransaction)
  func trafficStore(
    _ store: TrafficStore,
    didAppendWebSocketMessage message: WebSocketMessage,
    sortOrder: Int,
    to transaction: HttpTransaction,
  )
  func trafficStore(_ store: TrafficStore, didApplyRule rule: AppliedRule, toTransactionID id: UUID)
  func trafficStore(_ store: TrafficStore, didRecordModifiedResponse transaction: HttpTransaction)
  func trafficStore(_ store: TrafficStore, didMarkNPlusOne transactions: [HttpTransaction])
}

extension TrafficRecordingObserver {
  public func trafficStore(_: TrafficStore, didApplyRule _: AppliedRule, toTransactionID _: UUID) {
  }

  public func trafficStore(_: TrafficStore, didRecordModifiedResponse _: HttpTransaction) {
  }

  public func trafficStore(_: TrafficStore, didMarkNPlusOne _: [HttpTransaction]) {
  }
}

public struct TrafficVerificationRequest: Sendable {
  public let url: URL
  public let isHTTPS: Bool
  public let startTime: Date
  public let clientAddress: String?

  public init(
    url: URL,
    isHTTPS: Bool,
    startTime: Date,
    clientAddress: String?,
  ) {
    self.url = url
    self.isHTTPS = isHTTPS
    self.startTime = startTime
    self.clientAddress = clientAddress
  }
}

public struct TrafficListChangeBatch: Sendable, Equatable {
  public let version: Int
  public let changedTransactionIDs: Set<UUID>
  public let requiresFullReload: Bool
}

@MainActor
public protocol TrafficVerificationObserver: AnyObject, Sendable {
  nonisolated func trafficStoreShouldObserve(_ request: TrafficVerificationRequest) -> Bool
  func trafficStore(_ store: TrafficStore, shouldObserve transaction: HttpTransaction) -> Bool
  func trafficStore(_ store: TrafficStore, didChange transaction: HttpTransaction)
}

@Observable
@MainActor
public final class TrafficStore {
  private nonisolated let activity: Mutex<ListenerActivity?> = .init(nil)
  @ObservationIgnored private var listenerCaptures = 0
  @ObservationIgnored private var listenerStarted: Date?

  public func beginListenerActivity() {
    listenerCaptures = 0
    listenerStarted = .now
    activity.withLock { $0 = ListenerActivity() }
  }

  public func endListenerActivity() -> ListenerActivity? {
    var summary = activity.withLock { value in
      defer { value = nil }
      return value
    }
    listenerStarted = nil
    summary?.captures = listenerCaptures
    listenerCaptures = 0
    return summary
  }

  nonisolated func acceptedConnection() {
    activity.withLock { $0?.connections += 1 }
  }

  nonisolated func clientHandshakeFailed() {
    activity.withLock { $0?.clientTLSFailures += 1 }
  }

  @ObservationIgnored var duplicateDetector: DuplicateCallDetector = .init()
  @ObservationIgnored var nPlusOneDetector: NPlusOneDetector = .init()
  @ObservationIgnored var removed: RemovedTraffic = .init()
  @ObservationIgnored var removedExpiry: Task<Void, Never>?
  @ObservationIgnored var cancelledAhead: [UUID] = []

  struct TrafficListChangeRecord {
    let version: Int
    let changedTransactionIDs: [UUID]
    let requiresFullReload: Bool
  }

  // swiftlint:disable:next no_unchecked_sendable
  private final class WeakVerificationObserver: @unchecked Sendable {
    weak var value: (any TrafficVerificationObserver)?

    init(_ value: any TrafficVerificationObserver) {
      self.value = value
    }
  }

  @ObservationIgnored public weak var recordingObserver: (any TrafficRecordingObserver)?
  @ObservationIgnored public var usageObserver: (@MainActor (TrafficUsage) -> Void)?
  @ObservationIgnored public weak var verificationObserver: (any TrafficVerificationObserver)? {
    didSet {
      verificationObserverAtIngress.withLock { observer in
        observer = verificationObserver.map(WeakVerificationObserver.init)
      }
    }
  }

  public internal(set) var transactions: [HttpTransaction] = []
  var transactionIndex: [UUID: Int] = [:]
  public private(set) var isEmpty = true
  private var removalVersion = 0
  @ObservationIgnored private var nPlusOneRuns: [UUID: NPlusOneRun] = [:]
  @ObservationIgnored private var nPlusOneGroupOfCall: [UUID: UUID] = [:]
  private var verificationOnlyTransactions: [UUID: HttpTransaction] = [:]
  var nextSequenceNumber: Int = 1

  public private(set) var isPaused = false

  private nonisolated let pausedAtIngress: Atomic<Bool> = .init(false)
  private nonisolated let verificationObserverAtIngress: Mutex<WeakVerificationObserver?> = .init(nil)

  public internal(set) var updateVersion: Int = 0

  public private(set) var listVersion: Int = 0

  @ObservationIgnored private var trafficListChangeRecords: [TrafficListChangeRecord] = []
  let retainedTrafficListChangeRecordCount = 1024

  @ObservationIgnored var mirrorChangeRecords: [TrafficListChangeRecord] = []
  @ObservationIgnored var loadedBodyIDs: [UUID] = []
  @ObservationIgnored var mirroredVersion = -1

  var hostCounts: [String: Int] = [:]

  public internal(set) var clientRoster: TrafficClientRoster = .init()

  public var uniqueHosts: [String] {
    hostCounts.keys.sorted()
  }

  public var hostsByActivity: [(host: String, count: Int)] {
    hostCounts
      .map { (host: $0.key, count: $0.value) }
      .sorted { lhs, rhs in
        if lhs.count != rhs.count {
          return lhs.count > rhs.count
        }
        return lhs.host < rhs.host
      }
  }

  public init() {
  }

  public func setPaused(_ paused: Bool) {
    guard paused != isPaused else { return }
    isPaused = paused
    pausedAtIngress.store(paused, ordering: .relaxed)
    recordRowChange(transactionIDs: [])
  }

  public nonisolated func recordNewRequest(
    id: UUID,
    method: String,
    url: URL,
    host: String,
    headers: [(String, String)],
    body: Data?,
    isHTTPS: Bool,
    requestSentTime: Date,
    clientAddress: String? = nil,
    clientApp: TrafficClientApp? = nil,
    isSentByLens: Bool = false,
  ) {
    let wasPausedAtIngress = !isSentByLens && pausedAtIngress.load(ordering: .relaxed)
    let startTime = Date()
    let shouldVerifyAtIngress: Bool
    if wasPausedAtIngress {
      let verificationRequest = TrafficVerificationRequest(
        url: url,
        isHTTPS: isHTTPS,
        startTime: startTime,
        clientAddress: clientAddress,
      )
      shouldVerifyAtIngress = verificationObserverAtIngress.withLock { observer in
        observer?.value?.trafficStoreShouldObserve(verificationRequest) == true
      }
      guard shouldVerifyAtIngress else { return }
    } else {
      shouldVerifyAtIngress = false
    }
    let requestSize = (body?.count ?? 0) + headers.reduce(0) { $0 + $1.0.count + $1.1.count + 4 }
    Task { @MainActor [self] in
      let transaction = HttpTransaction(
        id: id,
        sequenceNumber: nextSequenceNumber,
        startTime: startTime,
        method: method,
        url: url,
        host: host,
        requestHeaders: headers,
        requestBody: body,
        requestSize: requestSize,
        isHTTPS: isHTTPS,
        clientAddress: clientAddress,
        clientApp: clientApp,
      )
      transaction.requestSentTime = requestSentTime
      transaction.isSentByLens = isSentByLens
      let shouldVerify = wasPausedAtIngress
        ? shouldVerifyAtIngress
        : verificationObserver?.trafficStore(self, shouldObserve: transaction) == true
      if wasPausedAtIngress {
        if shouldVerify {
          verificationOnlyTransactions[id] = transaction
          verificationObserver?.trafficStore(self, didChange: transaction)
        }
        return
      }
      capture(transaction)
      endIfCancelledAhead(id)
      if shouldVerify {
        verificationObserver?.trafficStore(self, didChange: transaction)
      }
    }
  }

  func capture(_ transaction: HttpTransaction) {
    let id = transaction.id
    transaction.duplicateOf = duplicateDetector.duplicate(of: transaction) { [self] earlier in
      transactionIndex[earlier].map { transactions[$0] }
    }
    let nPlusOne = nPlusOneDetector.mark(for: transaction)
    transaction.nPlusOneGroup = nPlusOne?.group
    nextSequenceNumber += 1
    transactionIndex[id] = transactions.count
    transactions.append(transaction)
    hostCounts[transaction.host, default: 0] += 1
    clientRoster.add(transaction)
    let earlier = (nPlusOne?.ids ?? []).filter { $0 != id }.compactMap { earlierID -> HttpTransaction? in
      guard let call = transactionIndex[earlierID].map({ transactions[$0] }), !call.isWebSocket else { return nil }
      call.nPlusOneGroup = nPlusOne?.group
      return call
    }
    recordTrafficListChange(transactionIDs: [id] + earlier.map(\.id))
    recordingObserver?.trafficStore(self, didRecordRequest: transaction)
    if !transaction.isUninspectedTunnel {
      if let listenerStarted, transaction.startTime >= listenerStarted {
        listenerCaptures += 1
      }
      let foundSender = transaction.clientApp.map { !$0.missesSimulator } ?? false
      usageObserver?(.captured(from: transaction.clientID, foundSender: foundSender))
    }
    if !earlier.isEmpty {
      recordingObserver?.trafficStore(self, didMarkNPlusOne: earlier)
    }
  }

  public nonisolated func recordResponse(
    transactionId: UUID,
    statusCode: Int,
    statusMessage: String,
    headers: [(String, String)],
    body: Data?,
    firstByteTime: Date? = nil,
    isComplete: Bool = true,
  ) {
    Task { @MainActor [self] in
      @MainActor
      func respond(to transaction: HttpTransaction) {
        applyResponse(
          to: transaction,
          statusCode: statusCode,
          statusMessage: statusMessage,
          headers: headers,
          body: body,
          firstByteTime: firstByteTime,
          isComplete: isComplete,
        )
      }
      if let index = transactionIndex[transactionId] {
        let transaction = transactions[index]
        respond(to: transaction)
        recordTrafficListChange(transactionIDs: [transactionId])
        recordingObserver?.trafficStore(self, didUpdateResponse: transaction)
        if verificationObserver?.trafficStore(self, shouldObserve: transaction) == true {
          verificationObserver?.trafficStore(self, didChange: transaction)
        }
      } else if let transaction = verificationOnlyTransactions[transactionId] {
        respond(to: transaction)
        if verificationObserver?.trafficStore(self, shouldObserve: transaction) == true {
          verificationObserver?.trafficStore(self, didChange: transaction)
        }
        if isComplete {
          verificationOnlyTransactions.removeValue(forKey: transactionId)
        }
      } else {
        updateRemoved(transactionId, respond)
      }
    }
  }

  public nonisolated func recordFailure(transactionId: UUID, reason: FailureReason = .unknown) {
    Task { @MainActor [self] in
      let transaction: HttpTransaction
      let isCaptured: Bool
      if let index = transactionIndex[transactionId] {
        transaction = transactions[index]
        isCaptured = true
      } else if let verificationTransaction = verificationOnlyTransactions.removeValue(forKey: transactionId) {
        transaction = verificationTransaction
        isCaptured = false
      } else {
        updateRemoved(transactionId) { applyFailure(reason, to: $0) }
        return
      }
      applyFailure(reason, to: transaction)
      if isCaptured {
        recordTrafficListChange(transactionIDs: [transactionId])
        recordingObserver?.trafficStore(self, didFail: transaction)
      }
      if verificationObserver?.trafficStore(self, shouldObserve: transaction) == true {
        verificationObserver?.trafficStore(self, didChange: transaction)
      }
    }
  }

  private func applyFailure(_ reason: FailureReason, to transaction: HttpTransaction) {
    guard !transaction.isCancelled, transaction.connectionState != .failed else { return }
    transaction.connectionState = .failed
    transaction.completionTime = Date()
    let isLate = reason == .clientClosed && transaction.isSentByLens
    transaction.failureReason = isLate ? (transaction.statusCode == nil ? .timedOut : .unknown) : reason
  }

  private func applyResponse(
    to transaction: HttpTransaction,
    statusCode: Int,
    statusMessage: String,
    headers: [(String, String)],
    body: Data?,
    firstByteTime: Date?,
    isComplete: Bool,
  ) {
    guard !transaction.isCancelled else { return }
    transaction.statusCode = statusCode
    transaction.statusMessage = statusMessage
    transaction.responseHeaders = headers
    transaction.responseBody = body
    let headerSize = headers.reduce(0) { total, header in
      total + header.0.count + header.1.count + 4
    }
    transaction.responseSize = (body?.count ?? 0) + headerSize
    if transaction.connectionState != .failed {
      transaction.completionTime = isComplete ? Date() : nil
      transaction.connectionState = isComplete ? .completed : .responseHeaderReceived
    }
    transaction.contentType = ContentType(
      from: headers.first { name, _ in name.lowercased() == "content-type" }?.1
    )
    transaction.firstByteTime = firstByteTime
    transaction.hasResponseBody = body != nil
  }

  public nonisolated func recordWebSocketUpgrade(transactionId: UUID) {
    Task { @MainActor [self] in
      guard let index = transactionIndex[transactionId] else {
        updateRemoved(transactionId, applyWebSocketUpgrade)
        return
      }
      let transaction = transactions[index]
      applyWebSocketUpgrade(to: transaction)
      recordTrafficListChange(transactionIDs: [transactionId])
      recordingObserver?.trafficStore(self, didUpgradeWebSocket: transaction)
    }
  }

  private func applyWebSocketUpgrade(to transaction: HttpTransaction) {
    guard !transaction.isCancelled else { return }
    transaction.isWebSocket = true
    transaction.connectionState = .webSocket
    transaction.duplicateOf = nil
    transaction.nPlusOneGroup = nil
  }

  public nonisolated func recordWebSocketMessage(transactionId: UUID, message: WebSocketMessage) {
    Task { @MainActor [self] in
      @MainActor
      func append(to transaction: HttpTransaction) {
        transaction.webSocketMessages.append(message)
        transaction.webSocketMessageCount += 1
      }
      guard let index = transactionIndex[transactionId] else {
        updateRemoved(transactionId, append)
        return
      }
      let transaction = transactions[index]
      append(to: transaction)
      recordRowChange(transactionIDs: [transactionId])
      recordingObserver?.trafficStore(
        self,
        didAppendWebSocketMessage: message,
        sortOrder: transaction.webSocketMessages.count - 1,
        to: transaction,
      )
    }
  }

  public func transaction(byId id: UUID) -> HttpTransaction? {
    guard let index = transactionIndex[id] else { return nil }
    return transactions[index]
  }

  public func untrackedTransaction(byId id: UUID) -> HttpTransaction? {
    guard let index = _transactionIndex[id] else { return nil }
    return _transactions[index]
  }

  public func existingTransaction(byId id: UUID) -> HttpTransaction? {
    _ = removalVersion
    return untrackedTransaction(byId: id)
  }

  public func awaitedTransaction(byId id: UUID) -> HttpTransaction? {
    existingTransaction(byId: id) ?? transaction(byId: id)
  }

  public func nPlusOneCalls(in group: UUID) -> [HttpTransaction] {
    nPlusOneRun(group).calls
  }

  private func nPlusOneRun(_ group: UUID) -> NPlusOneRun {
    if let run = nPlusOneRuns[group] {
      return run
    }
    let run = NPlusOneRun()
    nPlusOneRuns[group] = run
    return run
  }

  func syncNPlusOneRuns(of ids: [UUID]) {
    var leaving = [UUID: Set<UUID>]()
    for id in ids {
      let call = _transactionIndex[id].map { _transactions[$0] }
      let group = call?.nPlusOneGroup
      let previous = nPlusOneGroupOfCall[id]
      guard group != previous else { continue }
      if let previous {
        leaving[previous, default: []].insert(id)
      }
      nPlusOneGroupOfCall[id] = group
      if let group, let call {
        nPlusOneRun(group).insert(call)
      }
    }
    for (group, ids) in leaving {
      guard let run = nPlusOneRuns[group] else { continue }
      run.calls.removeAll { ids.contains($0.id) }
      if run.calls.isEmpty {
        nPlusOneRuns[group] = nil
      }
    }
  }

  private func rebuildNPlusOneRuns() {
    var calls = [UUID: [HttpTransaction]]()
    nPlusOneGroupOfCall.removeAll(keepingCapacity: true)
    for call in _transactions {
      guard let group = call.nPlusOneGroup else { continue }
      calls[group, default: []].append(call)
      nPlusOneGroupOfCall[call.id] = group
    }
    for (group, run) in nPlusOneRuns where calls[group] == nil {
      if !run.calls.isEmpty {
        run.calls = []
      }
      nPlusOneRuns[group] = nil
    }
    for (group, members) in calls {
      let run = nPlusOneRun(group)
      if !run.calls.elementsEqual(members, by: ===) {
        run.calls = members
      }
    }
  }

  public func trafficListChanges(since version: Int) -> TrafficListChangeBatch {
    let currentVersion = listVersion
    guard version <= currentVersion else {
      return TrafficListChangeBatch(
        version: currentVersion,
        changedTransactionIDs: [],
        requiresFullReload: true,
      )
    }
    guard version < currentVersion else {
      return TrafficListChangeBatch(
        version: currentVersion,
        changedTransactionIDs: [],
        requiresFullReload: false,
      )
    }
    guard
      version >= 0,
      let firstRecord = trafficListChangeRecords.first,
      version >= firstRecord.version - 1
    else {
      return TrafficListChangeBatch(
        version: currentVersion,
        changedTransactionIDs: [],
        requiresFullReload: true,
      )
    }

    var changedTransactionIDs = Set<UUID>()
    for record in trafficListChangeRecords where record.version > version {
      if record.requiresFullReload {
        return TrafficListChangeBatch(
          version: currentVersion,
          changedTransactionIDs: [],
          requiresFullReload: true,
        )
      }
      changedTransactionIDs.formUnion(record.changedTransactionIDs)
    }

    return TrafficListChangeBatch(
      version: currentVersion,
      changedTransactionIDs: changedTransactionIDs,
      requiresFullReload: false,
    )
  }

  public func transactionCount(forHost host: String) -> Int {
    hostCounts[host] ?? 0
  }

  public nonisolated func recordAppliedRule(transactionID: UUID, rule: AppliedRule) {
    Task { @MainActor [self] in
      guard let index = transactionIndex[transactionID] else {
        updateRemoved(transactionID) { $0.noteAppliedRule(rule) }
        return
      }
      let transaction = transactions[index]
      guard transaction.noteAppliedRule(rule) else { return }
      usageObserver?(.ruleApplied(rule))
      if rule.kind == .breakpoint {
        recordTrafficListChange(transactionIDs: [transactionID])
      } else {
        recordRowChange(transactionIDs: [transactionID])
      }
      recordingObserver?.trafficStore(self, didApplyRule: rule, toTransactionID: transactionID)
    }
  }

  public nonisolated func recordModifiedResponse(transactionID: UUID, modified: ModifiedResponse) {
    Task { @MainActor [self] in
      guard let index = transactionIndex[transactionID] else {
        updateRemoved(transactionID) { transaction in
          if !transaction.isCancelled {
            transaction.modifiedResponse = modified
          }
        }
        return
      }
      let transaction = transactions[index]
      guard !transaction.isCancelled else { return }
      transaction.modifiedResponse = modified
      recordRowChange(transactionIDs: [transactionID])
      recordingObserver?.trafficStore(self, didRecordModifiedResponse: transaction)
    }
  }

  public func setHighlightColor(id: UUID, color: HighlightColor?) {
    guard let index = transactionIndex[id] else { return }
    let storedHighlightColor = transactions[index].highlightColor
    transactions[index].highlightColor = storedHighlightColor == color ? nil : color
    recordRowChange(transactionIDs: [id])
  }

  public func deleteTransactions(ids: Set<UUID>) {
    duplicateDetector.forget(ids)
    nPlusOneDetector.forget(ids)
    transactions.removeAll { ids.contains($0.id) }
    rebuildLookups()
    recordTrafficListChange(transactionIDs: Array(ids))
  }

  func rebuildLookups() {
    var index = [UUID: Int](minimumCapacity: transactions.count)
    var counts = [String: Int]()
    for (position, transaction) in transactions.enumerated() {
      index[transaction.id] = position
      counts[transaction.host, default: 0] += 1
    }
    transactionIndex = index
    hostCounts = counts
    clientRoster = TrafficClientRoster(transactions)
  }

  public func clearAll() {
    forgetRemoved()
    duplicateDetector.removeAll()
    nPlusOneDetector.removeAll()
    transactions.removeAll()
    transactionIndex.removeAll()
    hostCounts.removeAll()
    clientRoster.removeAll()
    nextSequenceNumber = 1
    recordTrafficListChange(requiresFullReload: true)
  }

  func recordTrafficListChange(
    transactionIDs: [UUID] = [],
    requiresFullReload: Bool = false,
  ) {
    recordRowChange(transactionIDs: transactionIDs, requiresFullReload: requiresFullReload)
    if _isEmpty != _transactions.isEmpty {
      isEmpty = _transactions.isEmpty
    }
    if requiresFullReload {
      rebuildNPlusOneRuns()
    } else {
      syncNPlusOneRuns(of: transactionIDs)
    }
    if requiresFullReload || transactionIDs.contains(where: { _transactionIndex[$0] == nil }) {
      removalVersion &+= 1
    }
    listVersion += 1
    trafficListChangeRecords.append(
      TrafficListChangeRecord(
        version: listVersion,
        changedTransactionIDs: transactionIDs,
        requiresFullReload: requiresFullReload,
      )
    )

    if trafficListChangeRecords.count > retainedTrafficListChangeRecordCount * 2 {
      trafficListChangeRecords.removeFirst(retainedTrafficListChangeRecordCount)
    }
  }

  func recordRowChange(transactionIDs: [UUID], requiresFullReload: Bool = false) {
    updateVersion += 1
    mirrorChangeRecords.append(
      TrafficListChangeRecord(
        version: updateVersion,
        changedTransactionIDs: transactionIDs,
        requiresFullReload: requiresFullReload,
      )
    )
    if mirrorChangeRecords.count > retainedTrafficListChangeRecordCount * 2 {
      mirrorChangeRecords.removeFirst(retainedTrafficListChangeRecordCount)
    }
  }
}

public enum TrafficUsage: Sendable, Equatable {
  case captured(from: TrafficClientID, foundSender: Bool)
  case ruleApplied(AppliedRule)
}

@Observable
@MainActor
final class NPlusOneRun {
  var calls: [HttpTransaction] = []

  func insert(_ call: HttpTransaction) {
    guard let last = calls.last, last.sequenceNumber > call.sequenceNumber else {
      calls.append(call)
      return
    }
    let index = calls.firstIndex { $0.sequenceNumber > call.sequenceNumber } ?? calls.endIndex
    calls.insert(call, at: index)
  }
}
