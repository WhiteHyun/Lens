import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import ProxyEngine

@Observable
@MainActor
public final class CaptureRecorder {
  public private(set) var activeRunId: UUID?
  public private(set) var startedAt: Date?
  public private(set) var activeMetadata: CaptureMetadata = .init()

  public private(set) var activeSpaceId: UUID = Space.defaultID

  public private(set) var recordedTransactions: [HttpTransaction] = []
  @ObservationIgnored private var recordedByID: [UUID: HttpTransaction] = [:]
  @ObservationIgnored private var subscription: RecordingSubscription?
  @ObservationIgnored private var listening: Task<Void, Never>?
  @ObservationIgnored public var onRecordingChange: (@MainActor (Bool) -> Void)?
  @ObservationIgnored private var isStopping = false

  public var isRecording: Bool {
    activeRunId != nil
  }

  public var recordedRequestCount: Int {
    recordedTransactions.count
  }

  public var recordedByteCount: Int {
    recordedTransactions.reduce(0) { $0 + ($1.responseSize ?? $1.requestSize) }
  }

  @ObservationIgnored private let captureStore: CaptureStore?
  @ObservationIgnored private var runByTransaction: [UUID: UUID] = [:]
  @ObservationIgnored private var writeTail = Task<Void, Never> {
  }

  public init(captureStore: CaptureStore?) {
    self.captureStore = captureStore
  }

  public func start(
    metadata: CaptureMetadata,
    spaceId: UUID,
    ruleSnapshot: CapturedRuleSet? = nil,
    events: @autoclosure () -> RecordingSubscription? = nil,
  ) {
    guard captureStore != nil, !isRecording else { return }
    let runId = UUID()
    let now = Date()
    let run = CaptureRunRecord(
      id: runId,
      spaceId: spaceId,
      name: metadata.resolvedName,
      startedAt: now,
      completedAt: nil,
      tags: metadata.normalizedTags,
      environment: metadata.normalizedEnvironment,
      deviceLabel: metadata.normalizedDeviceLabel,
      notes: metadata.normalizedNotes,
      sessionType: .recorded,
      ruleSnapshot: ruleSnapshot,
    )
    activeRunId = runId
    startedAt = now
    activeMetadata = metadata
    activeSpaceId = spaceId
    recordedTransactions = []
    recordedByID = [:]
    enqueueWrite { try $0.saveRun(run) }
    onRecordingChange?(true)
    if let events = events() {
      subscription = events
      listening = Task { [weak self] in
        for await event in events.events {
          self?.handle(event)
        }
      }
    }
  }

  @discardableResult
  public func stop() async -> UUID? {
    guard let runId = activeRunId, !isStopping else { return nil }
    isStopping = true
    defer { isStopping = false }
    await subscription?.finish()
    await listening?.value
    subscription = nil
    listening = nil
    let clientSummary = CaptureClientDigest.summary(from: recordedTransactions)
    enqueueWrite { try $0.markRunCompleted(id: runId, completedAt: Date(), clientSummary: clientSummary) }
    let tail = writeTail
    activeRunId = nil
    startedAt = nil
    recordedTransactions = []
    recordedByID = [:]
    onRecordingChange?(false)
    await tail.value
    return runId
  }

  public func recoverDanglingRuns() {
    try? captureStore?.finalizeDanglingRecordedRuns(completedAt: Date())
  }

  private func enqueueWrite(_ work: @escaping @Sendable (CaptureStore) throws -> Void) {
    guard let captureStore else { return }
    let previous = writeTail
    writeTail = Task.detached(priority: .utility) {
      _ = await previous.value
      do {
        try work(captureStore)
      } catch {
      }
    }
  }

  private enum Claim {
    case current(isNew: Bool)
    case foreign
  }

  private func claim(_ row: TrafficRow) -> Claim {
    guard let runId = activeRunId else { return .foreign }
    if let owner = runByTransaction[row.id] {
      guard owner == runId else { return .foreign }
      recordedByID[row.id]?.update(from: row)
      return .current(isNew: false)
    }
    runByTransaction[row.id] = runId
    let transaction = HttpTransaction(mirroring: row)
    recordedByID[row.id] = transaction
    recordedTransactions.append(transaction)
    return .current(isNew: true)
  }

  @discardableResult
  private func persistTransaction(_ row: TrafficRow, requestBody: Data?) -> UUID? {
    guard
      let runId = activeRunId,
      case let .current(isNew) = claim(row),
      let transaction = recordedByID[row.id]
    else { return nil }
    let record = HttpTransactionRecord(from: transaction, captureRunId: runId)
    let requestBody = isNew ? requestBody : nil
    enqueueWrite {
      try $0.saveTransaction(record)
      if let requestBody {
        try $0.saveBody(transactionId: record.id, captureRunId: runId, phase: .request, payloadData: requestBody, limit: nil)
      }
    }
    return runId
  }
}

extension CaptureRecorder {
  public func handle(_ event: RecordingEvent) {
    switch event {
    case let .request(row, requestBody),
         let .failure(row, requestBody),
         let .webSocketUpgrade(row, requestBody):
      persistTransaction(row, requestBody: requestBody)

    case let .response(row, requestBody, responseBody):
      guard let runId = persistTransaction(row, requestBody: requestBody), let responseBody else { return }
      let transactionId = row.id
      enqueueWrite {
        try $0.saveBody(
          transactionId: transactionId,
          captureRunId: runId,
          phase: .response,
          payloadData: responseBody,
          limit: nil,
        )
      }

    case let .modifiedResponse(row, requestBody, modifiedBody):
      guard let runId = persistTransaction(row, requestBody: requestBody), let modifiedBody else { return }
      let transactionId = row.id
      enqueueWrite {
        try $0.saveBody(
          transactionId: transactionId,
          captureRunId: runId,
          phase: .modifiedResponse,
          payloadData: modifiedBody,
          limit: nil,
        )
      }

    case let .webSocketMessage(row, requestBody, message, sortOrder):
      guard let runId = persistTransaction(row, requestBody: requestBody) else { return }
      let transactionId = row.id
      enqueueWrite {
        try $0.saveWebSocketMessage(
          transactionId: transactionId,
          captureRunId: runId,
          message: message,
          sortOrder: sortOrder,
          payloadLimit: nil,
        )
      }

    case let .ruleApplied(row):
      guard
        let runId = activeRunId,
        runByTransaction[row.id] == runId,
        let transaction = recordedByID[row.id]
      else { return }
      transaction.update(from: row)
      let record = HttpTransactionRecord(from: transaction, captureRunId: runId)
      enqueueWrite { try $0.saveTransaction(record) }
    }
  }
}
