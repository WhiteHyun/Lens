import Foundation
import LensDatabase
import ProxyEngine
import SQLiteData

public nonisolated struct CaptureStore: Sendable {
  private let database: any DatabaseWriter
  private let route: StoreRoute?

  public init(database: any DatabaseWriter, route: StoreRoute? = nil) {
    self.database = database
    self.route = route
  }

  public func saveRun(_ run: CaptureRunRecord) throws {
    if let remote = route?.current {
      return try remote(.captureSaveRun(run)).checked()
    }
    try database.write { db in
      try CaptureRunRecord.upsert { run }.execute(db)
    }
  }

  public func markRunCompleted(id: UUID, completedAt: Date, clientSummary: String?) throws {
    if let remote = route?.current {
      return try remote(.captureMarkRunCompleted(id: id, completedAt: completedAt, clientSummary: clientSummary)).checked()
    }
    try database.write { db in
      guard var run = try CaptureRunRecord.find(id).fetchOne(db) else { return }
      run.completedAtTimeInterval = completedAt.timeIntervalSinceReferenceDate
      if let clientSummary {
        run.clientSummary = clientSummary
      }
      try CaptureRunRecord.upsert { run }.execute(db)
    }
  }

  public func updateRunMetadata(
    id: UUID,
    name: String,
    tags: [String],
    environment: String?,
    deviceLabel: String?,
    notes: String?,
  ) throws {
    if let remote = route?.current {
      return try remote(.captureUpdateRunMetadata(
        id: id,
        name: name,
        tags: tags,
        environment: environment,
        deviceLabel: deviceLabel,
        notes: notes,
      )).checked()
    }
    try database.write { db in
      guard var run = try CaptureRunRecord.find(id).fetchOne(db) else { return }
      run.name = name
      run.tagsData = CaptureRunRecord.encodeTags(tags)
      run.environment = environment
      run.deviceLabel = deviceLabel
      run.notes = notes
      try CaptureRunRecord.upsert { run }.execute(db)
    }
  }

  public func finalizeDanglingRecordedRuns(completedAt: Date) throws {
    if let remote = route?.current {
      return try remote(.captureFinalizeDanglingRuns(completedAt: completedAt)).checked()
    }
    try database.write { db in
      let recorded = try CaptureRunRecord
        .where { $0.sessionTypeRawValue.eq(SessionType.recorded.rawValue) }
        .fetchAll(db)
      for var run in recorded where run.completedAtTimeInterval == nil {
        run.completedAtTimeInterval = completedAt.timeIntervalSinceReferenceDate
        try Self.recomputeCounters(&run, db: db)
        try CaptureRunRecord.upsert { run }.execute(db)
      }
    }
  }

  public func loadRuns(limit: Int = 50, offset: Int = 0) throws -> [CaptureRunSummary] {
    try database.read { db in
      try CaptureRunRecord
        .order { $0.startedAtTimeInterval.desc() }
        .limit(limit, offset: offset)
        .fetchAll(db)
        .map(CaptureRunSummary.init)
    }
  }

  public func loadRuns(forSpace spaceId: UUID) throws -> [CaptureRunSummary] {
    try database.read { db in
      try CaptureRunRecord
        .where { $0.spaceId.eq(spaceId) }
        .order { $0.completedAtTimeInterval.desc() }
        .fetchAll(db)
        .map(CaptureRunSummary.init)
    }
  }

  public func saveSnapshot(run: CaptureRunRecord, transactions: [HttpTransaction], bodyLimit: Int? = nil) throws {
    if let remote = route?.current {
      let captured = transactions.map { transaction in
        TrafficBodies(
          version: 0,
          row: TrafficRow(transaction),
          requestBody: transaction.requestBody,
          responseBody: transaction.responseBody,
          modifiedResponseBody: transaction.modifiedResponse?.body,
          webSocketMessages: transaction.webSocketMessages,
        )
      }
      var pages = StoreCommand.snapshotPages(captured)
      let last = pages.popLast() ?? []
      for page in pages {
        try remote(.captureStageSnapshot(run: run.id, transactions: page)).checked()
      }
      return try remote(.captureSaveSnapshot(
        run: run,
        transactions: last,
        bodyLimit: bodyLimit,
        staged: captured.count - last.count,
      )).checked()
    }
    var run = run
    var transactionRecords = [HttpTransactionRecord]()
    var bodyRecords = [HttpBodyRecord]()
    var messageRecords = [WebSocketMessageRecord]()
    var payloadRecords = [WebSocketPayloadRecord]()

    for transaction in transactions {
      let transactionId = UUID()
      transactionRecords.append(HttpTransactionRecord(from: transaction, captureRunId: run.id, id: transactionId))

      let bodiesByPhase: [(HTTPBodyPhase, Data?)] = [
        (.request, transaction.requestBody),
        (.response, transaction.responseBody),
        (.modifiedResponse, transaction.modifiedResponse?.body),
      ]
      for (phase, body) in bodiesByPhase {
        guard let body else { continue }
        let payload = Self.limitedPayload(body, limit: bodyLimit)
        bodyRecords.append(HttpBodyRecord(
          id: UUID(),
          captureRunId: run.id,
          transactionId: transactionId,
          phaseRawValue: phase.rawValue,
          originalByteCount: body.count,
          storedByteCount: payload.data.count,
          isTruncated: payload.isTruncated,
          compressionRawValue: nil,
          sha256Hex: nil,
          payloadData: payload.data,
        ))
      }

      for (order, message) in transaction.webSocketMessages.enumerated() {
        let messageId = UUID()
        let payload = Self.limitedPayload(message.payload, limit: bodyLimit)
        messageRecords.append(WebSocketMessageRecord(
          id: messageId,
          captureRunId: run.id,
          transactionId: transactionId,
          sortOrder: order,
          timestamp: message.timestamp,
          directionRawValue: message.direction.rawValue,
          opcodeRawValue: message.opcode.rawValue,
          originalByteCount: message.payload.count,
          storedByteCount: payload.data.count,
          isTruncated: payload.isTruncated,
        ))
        payloadRecords.append(WebSocketPayloadRecord(
          id: messageId,
          captureRunId: run.id,
          messageId: messageId,
          compressionRawValue: nil,
          sha256Hex: nil,
          payloadData: payload.data,
        ))
      }
    }

    run.transactionCount = transactionRecords.count
    run.webSocketMessageCount = messageRecords.count
    run.storedPayloadByteCount = bodyRecords.reduce(0) { $0 + $1.storedByteCount }
      + messageRecords.reduce(0) { $0 + $1.storedByteCount }

    try database.write { db in
      try CaptureRunRecord.upsert { run }.execute(db)
      for record in transactionRecords {
        try HttpTransactionRecord.upsert { record }.execute(db)
      }
      for record in bodyRecords {
        try HttpBodyRecord.upsert { record }.execute(db)
      }
      for record in messageRecords {
        try WebSocketMessageRecord.upsert { record }.execute(db)
      }
      for record in payloadRecords {
        try WebSocketPayloadRecord.upsert { record }.execute(db)
      }
    }
  }

  public func saveTransaction(_ transaction: HttpTransactionRecord) throws {
    if let remote = route?.current {
      return try remote(.captureSaveTransaction(transaction)).checked()
    }
    try database.write { db in
      try HttpTransactionRecord.upsert { transaction }.execute(db)
    }
    try updateRunCounters(captureRunId: transaction.captureRunId)
  }

  public func updateResponse(
    transactionId: UUID,
    statusCode: Int,
    statusMessage: String,
    headers: [(String, String)],
    responseSize: Int,
    contentType: ContentType,
    firstByteTime: Date?,
    completionTime: Date,
  ) throws {
    if let remote = route?.current {
      return try remote(.captureUpdateResponse(
        transactionId: transactionId,
        statusCode: statusCode,
        statusMessage: statusMessage,
        headers: headers.map { [$0.0, $0.1] },
        responseSize: responseSize,
        contentType: contentType,
        firstByteTime: firstByteTime,
        completionTime: completionTime,
      )).checked()
    }
    var captureRunId: UUID?
    try database.write { db in
      guard var transaction = try HttpTransactionRecord.find(transactionId).fetchOne(db) else { return }
      captureRunId = transaction.captureRunId
      transaction.statusCode = statusCode
      transaction.statusMessage = statusMessage
      transaction.responseHeadersData = HttpTransactionRecord.encodeHeaders(headers)
      transaction.responseSize = responseSize
      transaction.contentTypeRawValue = contentType.captureRawValue
      transaction.connectionStateRawValue = ConnectionState.completed.rawValue
      transaction.firstByteTimeInterval = firstByteTime?.timeIntervalSinceReferenceDate
      transaction.completionTimeInterval = completionTime.timeIntervalSinceReferenceDate
      try HttpTransactionRecord.upsert { transaction }.execute(db)
    }
    if let captureRunId {
      try updateRunCounters(captureRunId: captureRunId)
    }
  }

  public func markTransactionFailed(transactionId: UUID, completionTime: Date) throws {
    if let remote = route?.current {
      return try remote(.captureMarkTransactionFailed(transactionId: transactionId, completionTime: completionTime)).checked()
    }
    try database.write { db in
      guard var transaction = try HttpTransactionRecord.find(transactionId).fetchOne(db) else { return }
      transaction.connectionStateRawValue = ConnectionState.failed.rawValue
      transaction.completionTimeInterval = completionTime.timeIntervalSinceReferenceDate
      try HttpTransactionRecord.upsert { transaction }.execute(db)
    }
  }

  public func markWebSocketUpgrade(transactionId: UUID) throws {
    if let remote = route?.current {
      return try remote(.captureMarkWebSocketUpgrade(transactionId: transactionId)).checked()
    }
    var captureRunId: UUID?
    try database.write { db in
      guard var transaction = try HttpTransactionRecord.find(transactionId).fetchOne(db) else { return }
      captureRunId = transaction.captureRunId
      transaction.isWebSocket = true
      transaction.connectionStateRawValue = ConnectionState.webSocket.rawValue
      transaction.webSocketMessageCount = try WebSocketMessageRecord
        .where { $0.transactionId.eq(transactionId) }
        .fetchCount(db)
      try HttpTransactionRecord.upsert { transaction }.execute(db)
    }
    if let captureRunId {
      try updateRunCounters(captureRunId: captureRunId)
    }
  }

  public func saveBody(
    transactionId: UUID,
    captureRunId: UUID,
    phase: HTTPBodyPhase,
    payloadData: Data?,
    limit: Int?,
    compressionRawValue: String? = nil,
    sha256Hex: String? = nil,
  ) throws {
    if let remote = route?.current {
      return try remote(.captureSaveBody(
        transactionId: transactionId,
        captureRunId: captureRunId,
        phase: phase,
        payloadData: payloadData,
        limit: limit,
        compressionRawValue: compressionRawValue,
        sha256Hex: sha256Hex,
      )).checked()
    }
    try database.write { db in
      try HttpBodyRecord
        .where { $0.transactionId.eq(transactionId) }
        .where { $0.phaseRawValue.eq(phase.rawValue) }
        .delete()
        .execute(db)

      if let payloadData {
        let payload = Self.limitedPayload(payloadData, limit: limit)
        try HttpBodyRecord.upsert {
          HttpBodyRecord(
            id: UUID(),
            captureRunId: captureRunId,
            transactionId: transactionId,
            phaseRawValue: phase.rawValue,
            originalByteCount: payloadData.count,
            storedByteCount: payload.data.count,
            isTruncated: payload.isTruncated,
            compressionRawValue: compressionRawValue,
            sha256Hex: sha256Hex,
            payloadData: payload.data,
          )
        }
        .execute(db)
      }
    }
    try updateRunCounters(captureRunId: captureRunId)
  }

  public func loadRuleSnapshot(runID: UUID) throws -> CapturedRuleSet? {
    try database.read { db in
      try CaptureRunRecord.find(runID).fetchOne(db)?.ruleSnapshot
    }
  }

  public func loadTransactionRecords(runId: UUID) throws -> [HttpTransactionRecord] {
    try database.read { db in
      try HttpTransactionRecord
        .where { $0.captureRunId.eq(runId) }
        .order(by: \.sequenceNumber)
        .fetchAll(db)
    }
  }

  public func loadTransactions(runId: UUID, limit: Int = 200, offset: Int = 0) throws -> [PersistedTransactionRow] {
    try database.read { db in
      try HttpTransactionRecord
        .where { $0.captureRunId.eq(runId) }
        .order(by: \.sequenceNumber)
        .limit(limit, offset: offset)
        .fetchAll(db)
        .map(PersistedTransactionRow.init)
    }
  }

  public func loadBody(transactionId: UUID, phase: HTTPBodyPhase) throws -> PersistedPayload? {
    try database.read { db in
      try HttpBodyRecord
        .where { $0.transactionId.eq(transactionId) }
        .where { $0.phaseRawValue.eq(phase.rawValue) }
        .fetchOne(db)
        .map(PersistedPayload.init)
    }
  }

  public func saveWebSocketMessage(
    transactionId: UUID,
    captureRunId: UUID,
    message: WebSocketMessage,
    sortOrder: Int,
    payloadLimit: Int?,
    compressionRawValue: String? = nil,
    sha256Hex: String? = nil,
  ) throws {
    if let remote = route?.current {
      return try remote(.captureSaveWebSocketMessage(
        transactionId: transactionId,
        captureRunId: captureRunId,
        message: message,
        sortOrder: sortOrder,
        payloadLimit: payloadLimit,
        compressionRawValue: compressionRawValue,
        sha256Hex: sha256Hex,
      )).checked()
    }
    let payload = Self.limitedPayload(message.payload, limit: payloadLimit)
    try database.write { db in
      let record = WebSocketMessageRecord(
        id: message.id,
        captureRunId: captureRunId,
        transactionId: transactionId,
        sortOrder: sortOrder,
        timestamp: message.timestamp,
        directionRawValue: message.direction.rawValue,
        opcodeRawValue: message.opcode.rawValue,
        originalByteCount: message.payload.count,
        storedByteCount: payload.data.count,
        isTruncated: payload.isTruncated,
      )
      try WebSocketMessageRecord.upsert { record }.execute(db)

      try WebSocketPayloadRecord
        .where { $0.messageId.eq(message.id) }
        .delete()
        .execute(db)
      try WebSocketPayloadRecord.upsert {
        WebSocketPayloadRecord(
          id: message.id,
          captureRunId: captureRunId,
          messageId: message.id,
          compressionRawValue: compressionRawValue,
          sha256Hex: sha256Hex,
          payloadData: payload.data,
        )
      }
      .execute(db)
    }
    try markWebSocketUpgrade(transactionId: transactionId)
  }

  public func loadWebSocketMessages(
    transactionId: UUID,
    limit: Int = 200,
    offset: Int = 0,
  ) throws -> [PersistedWebSocketMessageRow] {
    try database.read { db in
      try WebSocketMessageRecord
        .where { $0.transactionId.eq(transactionId) }
        .order(by: \.sortOrder)
        .limit(limit, offset: offset)
        .fetchAll(db)
        .map(PersistedWebSocketMessageRow.init)
    }
  }

  public func loadWebSocketPayload(messageId: UUID) throws -> PersistedPayload? {
    try database.read { db in
      let payload = try WebSocketPayloadRecord
        .where { $0.messageId.eq(messageId) }
        .fetchOne(db)
      let message = try WebSocketMessageRecord.find(messageId).fetchOne(db)
      guard let payload, let message else {
        return nil
      }
      return PersistedPayload(payloadRecord: payload, messageRecord: message)
    }
  }

  public func deleteRun(id: UUID) throws {
    if let remote = route?.current {
      return try remote(.captureDeleteRun(id: id)).checked()
    }
    try database.write { db in
      try Self.deleteRun(id: id, db: db)
    }
  }

  private static func deleteRun(id: UUID, db: Database) throws {
    try CaptureRunStore.deleteRun(id: id, db: db)
  }

  public func setArchived(id: UUID, archivedAt: Date?) throws {
    if let remote = route?.current {
      return try remote(.captureSetArchived(id: id, archivedAt: archivedAt)).checked()
    }
    _ = try database.write { db in try CaptureRunStore.setArchived(id: id, archivedAt: archivedAt, db: db) }
  }

  public func setPinned(id: UUID, isPinned: Bool) throws {
    if let remote = route?.current {
      return try remote(.captureSetPinned(id: id, isPinned: isPinned)).checked()
    }
    try database.write { db in try CaptureRunStore.setPinned(id: id, isPinned: isPinned, db: db) }
  }

  public func activeRunCountsBySpace() throws -> [UUID: Int] {
    try database.read { db in
      let rows: [(UUID, Int)] = try #sql(
        """
        SELECT \(CaptureRunRecord.columns.spaceId), count(*)
        FROM \(CaptureRunRecord.self)
        WHERE \(CaptureRunRecord.columns.archivedAtTimeInterval) IS NULL
        GROUP BY \(CaptureRunRecord.columns.spaceId)
        """,
        as: (UUID, Int).self,
      )
      .fetchAll(db)
      return rows.reduce(into: [:]) { counts, row in
        counts[row.0] = row.1
      }
    }
  }

  public func loadArchivedRuns() throws -> [CaptureRunSummary] {
    try database.read { db in
      try CaptureRunRecord
        .fetchAll(db)
        .filter { $0.archivedAtTimeInterval != nil }
        .sorted { ($0.archivedAtTimeInterval ?? 0) > ($1.archivedAtTimeInterval ?? 0) }
        .map(CaptureRunSummary.init)
    }
  }

  @discardableResult
  public func purgeArchivedRuns(before cutoff: Date) throws -> Int {
    if let remote = route?.current {
      guard case let .count(purged) = try remote(.capturePurgeArchivedRuns(before: cutoff)).checkedReply() else {
        return 0
      }
      return purged
    }
    let cutoffInterval = cutoff.timeIntervalSinceReferenceDate
    return try database.write { db in
      let expired = try CaptureRunRecord
        .fetchAll(db)
        .filter { ($0.archivedAtTimeInterval ?? .greatestFiniteMagnitude) < cutoffInterval }
      for run in expired {
        try Self.deleteRun(id: run.id, db: db)
      }
      return expired.count
    }
  }

  public func deletedRunIDs() throws -> [UUID] {
    try database.read { db in try DeletedCaptureRuns.ids(db) }
  }

  public func purgeDeletedRuns(_ ids: [UUID]) throws {
    if let remote = route?.current {
      return try remote(.capturePurgeDeletedRuns(ids)).checked()
    }
    try database.write { db in try DeletedCaptureRuns.purge(ids, db: db) }
  }

  private func updateRunCounters(captureRunId: UUID) throws {
    try database.write { db in
      guard var run = try CaptureRunRecord.find(captureRunId).fetchOne(db) else { return }
      try Self.recomputeCounters(&run, db: db)
      try CaptureRunRecord.upsert { run }.execute(db)
    }
  }

  private static func recomputeCounters(_ run: inout CaptureRunRecord, db: Database) throws {
    run.transactionCount = try HttpTransactionRecord
      .where { $0.captureRunId.eq(run.id) }
      .fetchCount(db)
    run.webSocketMessageCount = try WebSocketMessageRecord
      .where { $0.captureRunId.eq(run.id) }
      .fetchCount(db)
    let httpBodyBytes = try HttpBodyRecord
      .where { $0.captureRunId.eq(run.id) }
      .select { $0.storedByteCount.sum() }
      .fetchOne(db)
      .flatMap(\.self) ?? 0
    let webSocketPayloadBytes = try WebSocketMessageRecord
      .where { $0.captureRunId.eq(run.id) }
      .select { $0.storedByteCount.sum() }
      .fetchOne(db)
      .flatMap(\.self) ?? 0
    run.storedPayloadByteCount = httpBodyBytes + webSocketPayloadBytes
  }

  private static func limitedPayload(_ payloadData: Data, limit: Int?) -> (data: Data, isTruncated: Bool) {
    guard let limit else { return (payloadData, false) }
    let normalizedLimit = max(0, limit)
    guard payloadData.count > normalizedLimit else { return (payloadData, false) }
    return (Data(payloadData.prefix(normalizedLimit)), true)
  }
}

public nonisolated struct PersistedTransactionRow: Equatable {
  public let id: UUID
  public var captureRunId: UUID
  public var sequenceNumber: Int
  public var method: String
  public var urlString: String
  public var host: String
  public var statusCode: Int?
  public var statusMessage: String?
  public var requestSize: Int
  public var responseSize: Int?
  public var contentTypeRawValue: String
  public var connectionStateRawValue: String
  public var isHTTPS: Bool
  public var clientAddress: String?
  public var isWebSocket: Bool
  public var webSocketMessageCount: Int
  public var highlightColorRawValue: String?

  public init(record: HttpTransactionRecord) {
    id = record.id
    captureRunId = record.captureRunId
    sequenceNumber = record.sequenceNumber
    method = record.method
    urlString = record.urlString
    host = record.host
    statusCode = record.statusCode
    statusMessage = record.statusMessage
    requestSize = record.requestSize
    responseSize = record.responseSize
    contentTypeRawValue = record.contentTypeRawValue
    connectionStateRawValue = record.connectionStateRawValue
    isHTTPS = record.isHTTPS
    clientAddress = record.clientAddress
    isWebSocket = record.isWebSocket
    webSocketMessageCount = record.webSocketMessageCount
    highlightColorRawValue = record.highlightColorRawValue
  }
}

public nonisolated struct PersistedPayload: Equatable {
  public var originalByteCount: Int
  public var storedByteCount: Int
  public var isTruncated: Bool
  public var compressionRawValue: String?
  public var sha256Hex: String?
  public var payloadData: Data

  public init(record: HttpBodyRecord) {
    originalByteCount = record.originalByteCount
    storedByteCount = record.storedByteCount
    isTruncated = record.isTruncated
    compressionRawValue = record.compressionRawValue
    sha256Hex = record.sha256Hex
    payloadData = record.payloadData
  }

  public init(payloadRecord: WebSocketPayloadRecord, messageRecord: WebSocketMessageRecord) {
    originalByteCount = messageRecord.originalByteCount
    storedByteCount = messageRecord.storedByteCount
    isTruncated = messageRecord.isTruncated
    compressionRawValue = payloadRecord.compressionRawValue
    sha256Hex = payloadRecord.sha256Hex
    payloadData = payloadRecord.payloadData
  }
}

public nonisolated struct PersistedWebSocketMessageRow: Equatable {
  public let id: UUID
  public var captureRunId: UUID
  public var transactionId: UUID
  public var sortOrder: Int
  public var timestamp: Date
  public var directionRawValue: String
  public var opcodeRawValue: String
  public var originalByteCount: Int
  public var storedByteCount: Int
  public var isTruncated: Bool

  public init(record: WebSocketMessageRecord) {
    id = record.id
    captureRunId = record.captureRunId
    transactionId = record.transactionId
    sortOrder = record.sortOrder
    timestamp = record.timestamp
    directionRawValue = record.directionRawValue
    opcodeRawValue = record.opcodeRawValue
    originalByteCount = record.originalByteCount
    storedByteCount = record.storedByteCount
    isTruncated = record.isTruncated
  }
}
