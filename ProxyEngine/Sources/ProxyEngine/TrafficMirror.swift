import Foundation

public struct TrafficRow: Sendable {
  public let id: UUID
  public let sequenceNumber: Int
  public let startTime: Date
  public let method: String
  public let url: URL
  public let host: String
  public let requestHeaders: [(String, String)]
  public let requestSize: Int
  public let hasRequestBody: Bool
  public let statusCode: Int?
  public let statusMessage: String?
  public let responseHeaders: [(String, String)]?
  public let responseSize: Int?
  public let hasResponseBody: Bool
  public let requestSentTime: Date?
  public let firstByteTime: Date?
  public let completionTime: Date?
  public let isHTTPS: Bool
  public let connectionState: ConnectionState
  public let contentType: ContentType
  public let clientAddress: String?
  public let clientApp: TrafficClientApp?
  public let isSentByLens: Bool
  public let isCancelled: Bool
  public let failureReason: FailureReason
  public let duplicateOf: UUID?
  public let nPlusOneGroup: UUID?
  public let isWebSocket: Bool
  public let webSocketMessageCount: Int
  public let isBreakpointed: Bool
  public let breakpointPhase: BreakpointPhase?
  public let highlightColor: HighlightColor?
  public let appliedRules: [AppliedRule]
  public let modifiedResponse: ModifiedResponse?

  public init(_ transaction: HttpTransaction) {
    id = transaction.id
    sequenceNumber = transaction.sequenceNumber
    startTime = transaction.startTime
    method = transaction.method
    url = transaction.url
    host = transaction.host
    requestHeaders = transaction.requestHeaders
    requestSize = transaction.requestSize
    hasRequestBody = transaction.hasRequestBody
    statusCode = transaction.statusCode
    statusMessage = transaction.statusMessage
    responseHeaders = transaction.responseHeaders
    responseSize = transaction.responseSize
    hasResponseBody = transaction.hasResponseBody
    requestSentTime = transaction.requestSentTime
    firstByteTime = transaction.firstByteTime
    completionTime = transaction.completionTime
    isHTTPS = transaction.isHTTPS
    connectionState = transaction.connectionState
    contentType = transaction.contentType
    clientAddress = transaction.clientAddress
    clientApp = transaction.clientApp
    isSentByLens = transaction.isSentByLens
    isCancelled = transaction.isCancelled
    failureReason = transaction.failureReason
    duplicateOf = transaction.duplicateOf
    nPlusOneGroup = transaction.nPlusOneGroup
    isWebSocket = transaction.isWebSocket
    webSocketMessageCount = transaction.webSocketMessageCount
    isBreakpointed = transaction.isBreakpointed
    breakpointPhase = transaction.breakpointPhase
    highlightColor = transaction.highlightColor
    appliedRules = transaction.appliedRules
    modifiedResponse = transaction.modifiedResponse.map {
      ModifiedResponse(statusCode: $0.statusCode, statusMessage: $0.statusMessage, headers: $0.headers, body: nil)
    }
  }
}

public struct TrafficBodies: Sendable, Codable {
  public let version: Int
  public let row: TrafficRow
  public let requestBody: Data?
  public let responseBody: Data?
  public let modifiedResponseBody: Data?
  public let webSocketMessages: [WebSocketMessage]

  public init(
    version: Int,
    row: TrafficRow,
    requestBody: Data?,
    responseBody: Data?,
    modifiedResponseBody: Data?,
    webSocketMessages: [WebSocketMessage],
  ) {
    self.version = version
    self.row = row
    self.requestBody = requestBody
    self.responseBody = responseBody
    self.modifiedResponseBody = modifiedResponseBody
    self.webSocketMessages = webSocketMessages
  }
}

extension TrafficBodies {
  public var byteCount: Int {
    (requestBody?.count ?? 0) + (responseBody?.count ?? 0) + (modifiedResponseBody?.count ?? 0)
      + webSocketMessages.reduce(0) { $0 + $1.payload.count }
  }
}

public struct TrafficMirrorBatch: Sendable, Codable {
  public let version: Int
  public let isFullSnapshot: Bool
  public let rows: [TrafficRow]
  public let removedIDs: Set<UUID>
  public let isPaused: Bool

  public init(version: Int, isFullSnapshot: Bool, rows: [TrafficRow], removedIDs: Set<UUID>, isPaused: Bool) {
    self.version = version
    self.isFullSnapshot = isFullSnapshot
    self.rows = rows
    self.removedIDs = removedIDs
    self.isPaused = isPaused
  }
}

extension TrafficStore {
  public static let mirrorBodyLimit = 20

  public func mirrorChanges(since version: Int) -> TrafficMirrorBatch {
    let current = updateVersion
    func snapshot() -> TrafficMirrorBatch {
      TrafficMirrorBatch(
        version: current,
        isFullSnapshot: true,
        rows: transactions.map(TrafficRow.init),
        removedIDs: [],
        isPaused: isPaused,
      )
    }
    guard version >= 0, version <= current else { return snapshot() }
    guard version < current else {
      return TrafficMirrorBatch(version: current, isFullSnapshot: false, rows: [], removedIDs: [], isPaused: isPaused)
    }
    guard let first = mirrorChangeRecords.first, version >= first.version - 1 else { return snapshot() }

    var changed = Set<UUID>()
    for record in mirrorChangeRecords where record.version > version {
      if record.requiresFullReload {
        return snapshot()
      }
      changed.formUnion(record.changedTransactionIDs)
    }
    var rows = [TrafficRow]()
    var removed = Set<UUID>()
    for id in changed {
      if let transaction = transaction(byId: id) {
        rows.append(TrafficRow(transaction))
      } else {
        removed.insert(id)
      }
    }
    rows.sort { $0.sequenceNumber < $1.sequenceNumber }
    return TrafficMirrorBatch(version: current, isFullSnapshot: false, rows: rows, removedIDs: removed, isPaused: isPaused)
  }

  public func bodies(for id: UUID) -> TrafficBodies? {
    guard let transaction = transaction(byId: id) else { return nil }
    return TrafficBodies(
      version: updateVersion,
      row: TrafficRow(transaction),
      requestBody: transaction.requestBody,
      responseBody: transaction.responseBody,
      modifiedResponseBody: transaction.modifiedResponse?.body,
      webSocketMessages: transaction.webSocketMessages,
    )
  }

  public func apply(_ batch: TrafficMirrorBatch) {
    mirroredVersion = batch.version
    var changedIDs = batch.rows.map(\.id)
    if batch.isFullSnapshot {
      let existing = Dictionary(uniqueKeysWithValues: transactions.map { ($0.id, $0) })
      transactions = batch.rows.map { row in
        guard let transaction = existing[row.id] else { return HttpTransaction(mirroring: row) }
        update(transaction, from: row)
        return transaction
      }
      rebuildIndex()
      loadedBodyIDs.removeAll { transaction(byId: $0) == nil }
      setPausedFromMirror(batch.isPaused)
      recordTrafficListChange(requiresFullReload: true)
      return
    }

    if !batch.removedIDs.isEmpty {
      transactions.removeAll { batch.removedIDs.contains($0.id) }
      loadedBodyIDs.removeAll { batch.removedIDs.contains($0) }
      changedIDs.append(contentsOf: batch.removedIDs)
      rebuildIndex()
    }
    var needsIndexRebuild = false
    for row in batch.rows {
      if let transaction = transaction(byId: row.id) {
        needsIndexRebuild = needsIndexRebuild || transaction.host != row.host
        update(transaction, from: row)
      } else if let last = transactions.last, last.sequenceNumber > row.sequenceNumber {
        let position = transactions.firstIndex { $0.sequenceNumber > row.sequenceNumber } ?? transactions.endIndex
        transactions.insert(HttpTransaction(mirroring: row), at: position)
        rebuildIndex()
      } else {
        transactionIndex[row.id] = transactions.count
        let transaction = HttpTransaction(mirroring: row)
        transactions.append(transaction)
        hostCounts[row.host, default: 0] += 1
        clientRoster.add(transaction)
        nextSequenceNumber = max(nextSequenceNumber, row.sequenceNumber + 1)
      }
    }
    if needsIndexRebuild {
      rebuildIndex()
    }
    setPausedFromMirror(batch.isPaused)
    if !changedIDs.isEmpty {
      recordTrafficListChange(transactionIDs: changedIDs)
    }
  }

  private func update(_ transaction: HttpTransaction, from row: TrafficRow) {
    let bodiesStale = transaction.bodiesMayDiffer(from: row)
    transaction.update(from: row)
    if transaction.sequenceNumber != row.sequenceNumber {
      transaction.sequenceNumber = row.sequenceNumber
    }
    if bodiesStale, transaction.bodiesLoaded {
      transaction.bodiesLoaded = false
    }
  }

  @discardableResult
  public func attachBodies(_ bodies: TrafficBodies, to id: UUID) -> Bool {
    guard let transaction = transaction(byId: id) else { return false }
    if transaction.bodiesMayDiffer(from: bodies.row) {
      guard bodies.version >= mirroredVersion else { return false }
      transaction.update(from: bodies.row)
      syncNPlusOneRuns(of: [id])
    }
    transaction.requestBody = bodies.requestBody
    transaction.responseBody = bodies.responseBody
    transaction.webSocketMessages = bodies.webSocketMessages
    if var modified = transaction.modifiedResponse {
      modified.body = bodies.modifiedResponseBody
      transaction.modifiedResponse = modified
    }
    transaction.bodiesLoaded = true
    loadedBodyIDs.removeAll { $0 == id }
    loadedBodyIDs.append(id)
    while loadedBodyIDs.count > Self.mirrorBodyLimit {
      let evicted = loadedBodyIDs.removeFirst()
      if let old = self.transaction(byId: evicted) {
        releaseBodies(of: old)
      }
    }
    return true
  }

  private func releaseBodies(of transaction: HttpTransaction) {
    transaction.requestBody = nil
    transaction.responseBody = nil
    transaction.webSocketMessages = []
    if var modified = transaction.modifiedResponse, modified.body != nil {
      modified.body = nil
      transaction.modifiedResponse = modified
    }
    transaction.bodiesLoaded = false
    loadedBodyIDs.removeAll { $0 == transaction.id }
  }

  private func rebuildIndex() {
    rebuildLookups()
    nextSequenceNumber = (transactions.map(\.sequenceNumber).max() ?? 0) + 1
  }

  private func setPausedFromMirror(_ paused: Bool) {
    guard paused != isPaused else { return }
    setPaused(paused)
  }
}

extension HttpTransaction {
  public convenience init(mirroring row: TrafficRow) {
    self.init(
      id: row.id,
      sequenceNumber: row.sequenceNumber,
      startTime: row.startTime,
      method: row.method,
      url: row.url,
      host: row.host,
      requestHeaders: row.requestHeaders,
      requestBody: nil,
      requestSize: row.requestSize,
      isHTTPS: row.isHTTPS,
      connectionState: row.connectionState,
      clientAddress: row.clientAddress,
      clientApp: row.clientApp,
    )
    bodiesLoaded = false
    update(from: row)
  }

  public convenience init(copying bodies: TrafficBodies) {
    self.init(mirroring: bodies.row)
    requestBody = bodies.requestBody
    responseBody = bodies.responseBody
    webSocketMessages = bodies.webSocketMessages
    if var modified = modifiedResponse {
      modified.body = bodies.modifiedResponseBody
      modifiedResponse = modified
    }
    bodiesLoaded = true
  }

  func bodiesMayDiffer(from row: TrafficRow) -> Bool {
    requestSize != row.requestSize
      || responseSize != row.responseSize
      || hasResponseBody != row.hasResponseBody
      || statusCode != row.statusCode
      || completionTime != row.completionTime
      || webSocketMessageCount != row.webSocketMessageCount
      || (modifiedResponse == nil) != (row.modifiedResponse == nil)
      || modifiedResponse?.statusCode != row.modifiedResponse?.statusCode
  }

  @discardableResult
  public func update(from row: TrafficRow) -> Bool {
    var changed = false
    func set<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<HttpTransaction, Value>, _ value: Value) {
      guard self[keyPath: keyPath] != value else { return }
      self[keyPath: keyPath] = value
      changed = true
    }
    set(\.method, row.method)
    set(\.url, row.url)
    set(\.host, row.host)
    if !Self.same(requestHeaders, row.requestHeaders) {
      requestHeaders = row.requestHeaders
      changed = true
    }
    set(\.requestSize, row.requestSize)
    set(\.hasRequestBody, row.hasRequestBody)
    set(\.statusCode, row.statusCode)
    set(\.statusMessage, row.statusMessage)
    if !Self.same(responseHeaders, row.responseHeaders) {
      responseHeaders = row.responseHeaders
      changed = true
    }
    set(\.responseSize, row.responseSize)
    set(\.hasResponseBody, row.hasResponseBody)
    set(\.requestSentTime, row.requestSentTime)
    set(\.firstByteTime, row.firstByteTime)
    set(\.completionTime, row.completionTime)
    set(\.isHTTPS, row.isHTTPS)
    set(\.connectionState, row.connectionState)
    set(\.contentType, row.contentType)
    set(\.clientAddress, row.clientAddress)
    set(\.clientApp, row.clientApp)
    set(\.isSentByLens, row.isSentByLens)
    set(\.isCancelled, row.isCancelled)
    set(\.failureReason, row.failureReason)
    set(\.duplicateOf, row.duplicateOf)
    set(\.nPlusOneGroup, row.nPlusOneGroup)
    set(\.isWebSocket, row.isWebSocket)
    set(\.webSocketMessageCount, row.webSocketMessageCount)
    set(\.isBreakpointed, row.isBreakpointed)
    set(\.breakpointPhase, row.breakpointPhase)
    set(\.highlightColor, row.highlightColor)
    set(\.appliedRules, row.appliedRules)
    let modified = row.modifiedResponse
    let current = modifiedResponse
    let sameModified = current?.statusCode == modified?.statusCode
      && current?.statusMessage == modified?.statusMessage
      && Self.same(current?.headers, modified?.headers)
    if !sameModified {
      modifiedResponse = modified.map {
        ModifiedResponse(
          statusCode: $0.statusCode,
          statusMessage: $0.statusMessage,
          headers: $0.headers,
          body: current?.body,
        )
      }
      changed = true
    }
    return changed
  }

  private static func same(_ lhs: [(String, String)]?, _ rhs: [(String, String)]?) -> Bool {
    switch (lhs, rhs) {
    case (nil, nil): true
    case let (lhs?, rhs?): lhs.elementsEqual(rhs) { $0.0 == $1.0 && $0.1 == $1.1 }
    default: false
    }
  }
}
