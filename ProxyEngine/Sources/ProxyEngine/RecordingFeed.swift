import Foundation

public enum RecordingEvent: Sendable, Codable {
  case request(TrafficRow, requestBody: Data?)
  case response(TrafficRow, requestBody: Data?, responseBody: Data?)
  case failure(TrafficRow, requestBody: Data?)
  case modifiedResponse(TrafficRow, requestBody: Data?, modifiedBody: Data?)
  case webSocketUpgrade(TrafficRow, requestBody: Data?)
  case webSocketMessage(TrafficRow, requestBody: Data?, message: WebSocketMessage, sortOrder: Int)
  case ruleApplied(TrafficRow)

  public var row: TrafficRow {
    switch self {
    case let .request(row, _), let .failure(row, _), let .webSocketUpgrade(row, _), let .ruleApplied(row):
      row
    case let .response(row, _, _), let .modifiedResponse(row, _, _):
      row
    case let .webSocketMessage(row, _, _, _):
      row
    }
  }
}

public struct RecordingSubscription: Sendable {
  public let events: AsyncStream<RecordingEvent>
  private let end: @MainActor @Sendable () async -> Void

  public init(events: AsyncStream<RecordingEvent>, end: @escaping @MainActor @Sendable () async -> Void) {
    self.events = events
    self.end = end
  }

  public static var none: RecordingSubscription {
    RecordingSubscription(events: AsyncStream { $0.finish() }, end: {
    })
  }

  @MainActor
  public func finish() async {
    await end()
  }
}

@MainActor
public final class RecordingFeed: TrafficRecordingObserver {
  private var listeners: [UUID: (RecordingEvent) -> Void] = [:]

  public init() {
  }

  @discardableResult
  public func listen(_ listener: @escaping (RecordingEvent) -> Void) -> UUID {
    let id = UUID()
    listeners[id] = listener
    return id
  }

  public func stopListening(_ id: UUID) {
    listeners[id] = nil
  }

  public func subscribe() -> RecordingSubscription {
    let (stream, continuation) = AsyncStream.makeStream(of: RecordingEvent.self)
    let id = listen { continuation.yield($0) }
    continuation.onTermination = { [weak self] _ in
      Task { @MainActor in self?.stopListening(id) }
    }
    return RecordingSubscription(events: stream) { [weak self] in
      self?.stopListening(id)
      continuation.finish()
    }
  }

  private func emit(_ event: @autoclosure () -> RecordingEvent) {
    guard !listeners.isEmpty else { return }
    let event = event()
    for listener in listeners.values {
      listener(event)
    }
  }

  public func trafficStore(_: TrafficStore, didRecordRequest transaction: HttpTransaction) {
    emit(.request(TrafficRow(transaction), requestBody: transaction.requestBody))
  }

  public func trafficStore(_: TrafficStore, didUpdateResponse transaction: HttpTransaction) {
    emit(.response(
      TrafficRow(transaction),
      requestBody: transaction.requestBody,
      responseBody: transaction.responseBody,
    ))
  }

  public func trafficStore(_: TrafficStore, didFail transaction: HttpTransaction) {
    emit(.failure(TrafficRow(transaction), requestBody: transaction.requestBody))
  }

  public func trafficStore(_: TrafficStore, didUpgradeWebSocket transaction: HttpTransaction) {
    emit(.webSocketUpgrade(TrafficRow(transaction), requestBody: transaction.requestBody))
  }

  public func trafficStore(
    _: TrafficStore,
    didAppendWebSocketMessage message: WebSocketMessage,
    sortOrder: Int,
    to transaction: HttpTransaction,
  ) {
    emit(.webSocketMessage(
      TrafficRow(transaction),
      requestBody: transaction.requestBody,
      message: message,
      sortOrder: sortOrder,
    ))
  }

  public func trafficStore(_ store: TrafficStore, didApplyRule _: AppliedRule, toTransactionID id: UUID) {
    guard !listeners.isEmpty, let transaction = store.transaction(byId: id) else { return }
    emit(.ruleApplied(TrafficRow(transaction)))
  }

  public func trafficStore(_: TrafficStore, didMarkNPlusOne transactions: [HttpTransaction]) {
    guard !listeners.isEmpty else { return }
    for transaction in transactions {
      emit(.ruleApplied(TrafficRow(transaction)))
    }
  }

  public func trafficStore(_: TrafficStore, didRecordModifiedResponse transaction: HttpTransaction) {
    emit(.modifiedResponse(
      TrafficRow(transaction),
      requestBody: transaction.requestBody,
      modifiedBody: transaction.modifiedResponse?.body,
    ))
  }
}
