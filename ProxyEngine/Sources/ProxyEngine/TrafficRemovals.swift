import Foundation

public struct TrafficRemovalResult: Sendable, Codable, Equatable {
  public let requests: Int
  public let connections: Int
  public let restorable: [UUID]

  public init(requests: Int, connections: Int = 0, restorable: [UUID]) {
    self.requests = requests
    self.connections = connections
    self.restorable = restorable
  }
}

@MainActor
struct RemovedTraffic {
  struct Removal {
    let id: UUID
    let emptiedCapture: Bool
    let rows: [HttpTransaction]
    fileprivate(set) var nextSequenceNumber: Int
    let duplicateDetector: DuplicateCallDetector
    let nPlusOneDetector: NPlusOneDetector

    private let index: [UUID: Int]
    fileprivate var bodyBytes: Int
    fileprivate var expires: ContinuousClock.Instant = .now

    init(
      id: UUID,
      emptiedCapture: Bool,
      rows: [HttpTransaction],
      nextSequenceNumber: Int,
      duplicateDetector: DuplicateCallDetector,
      nPlusOneDetector: NPlusOneDetector,
    ) {
      self.id = id
      self.emptiedCapture = emptiedCapture
      self.rows = rows
      self.nextSequenceNumber = nextSequenceNumber
      self.duplicateDetector = duplicateDetector
      self.nPlusOneDetector = nPlusOneDetector
      index = Dictionary(rows.enumerated().map { ($1.id, $0) }) { _, last in last }
      bodyBytes = rows.reduce(0) { total, row in
        total + row.httpBodyBytes + row.webSocketMessages.reduce(0) { $0 + $1.payload.count }
      }
    }

    fileprivate func row(_ id: UUID) -> HttpTransaction? {
      index[id].map { rows[$0] }
    }
  }

  var lifetime: Duration = TrafficStore.removedLifetime
  var byteLimit = 200 * 1024 * 1024

  private(set) var removals: [Removal] = []

  var nextExpiry: ContinuousClock.Instant? {
    removals.first?.expires
  }

  private var bodyBytes: Int {
    removals.reduce(0) { $0 + $1.bodyBytes }
  }

  mutating func keep(_ removal: Removal) {
    guard !removal.rows.isEmpty else { return }
    var removal = removal
    removal.expires = .now + lifetime
    removals.append(removal)
    makeRoom()
  }

  mutating func take(_ id: UUID) -> Removal? {
    forgetExpired()
    guard let index = removals.firstIndex(where: { $0.id == id }) else { return nil }
    return removals.remove(at: index)
  }

  mutating func update(_ id: UUID, _ change: (HttpTransaction) -> Void) {
    for index in removals.indices {
      guard let row = removals[index].row(id) else { continue }
      let bytes = row.httpBodyBytes
      let messageCount = row.webSocketMessages.count
      change(row)
      let messages = row.webSocketMessages.dropFirst(messageCount)
      removals[index].bodyBytes += row.httpBodyBytes - bytes + messages.reduce(0) { $0 + $1.payload.count }
      makeRoom()
      return
    }
  }

  mutating func renumber(by offset: Int) {
    for index in removals.indices {
      removals[index].nextSequenceNumber += offset
      for row in removals[index].rows {
        row.sequenceNumber += offset
      }
    }
  }

  mutating func forgetAll() {
    removals.removeAll()
  }

  mutating func forgetExpired() {
    let now = ContinuousClock.now
    removals.removeAll { $0.expires <= now }
  }

  private mutating func makeRoom() {
    while bodyBytes > byteLimit {
      removals.removeFirst()
    }
  }
}

extension HttpTransaction {
  fileprivate var httpBodyBytes: Int {
    (requestBody?.count ?? 0) + (responseBody?.count ?? 0) + (modifiedResponse?.body?.count ?? 0)
  }
}

extension TrafficStore {
  public nonisolated static let removedLifetime: Duration = .seconds(10 * 60)

  @discardableResult
  public func clear(_ ids: Set<UUID>? = nil, removal: UUID) -> TrafficRemovalResult {
    forgetRemoved()
    return remove(ids, as: removal)
  }

  @discardableResult
  public func delete(_ ids: Set<UUID>, removal: UUID) -> TrafficRemovalResult {
    remove(ids, as: removal)
  }

  @discardableResult
  public func restore(_ removal: UUID) -> Bool {
    guard let removal = removed.take(removal) else { return false }
    if removal.emptiedCapture {
      let offset = removal.nextSequenceNumber - 1
      for transaction in transactions {
        transaction.sequenceNumber += offset
      }
      removed.renumber(by: offset)
      nextSequenceNumber += offset
    }
    let rows = removal.rows.filter { transactionIndex[$0.id] == nil }
    transactions = (rows + transactions).sorted { $0.sequenceNumber < $1.sequenceNumber }
    rebuildLookups()
    markCallsAgain(since: removal)
    recordTrafficListChange(requiresFullReload: true)
    scheduleRemovedExpiry()
    return true
  }

  public func forgetRemoved() {
    guard !removed.removals.isEmpty else { return }
    removed.forgetAll()
    didForgetRemoved()
  }

  private func didForgetRemoved() {
    let now = Date()
    duplicateDetector.prune(before: now)
    nPlusOneDetector.prune(before: now)
    scheduleRemovedExpiry()
  }

  func updateRemoved(_ id: UUID, _ change: (HttpTransaction) -> Void) {
    removed.update(id, change)
  }

  private func remove(_ ids: Set<UUID>?, as id: UUID) -> TrafficRemovalResult {
    let removal = RemovedTraffic.Removal(
      id: id,
      emptiedCapture: ids == nil,
      rows: ids.map { ids in transactions.filter { ids.contains($0.id) } } ?? transactions,
      nextSequenceNumber: nextSequenceNumber,
      duplicateDetector: duplicateDetector,
      nPlusOneDetector: nPlusOneDetector,
    )
    if let ids {
      deleteTransactions(ids: ids)
    } else {
      clearAll()
    }
    removed.keep(removal)
    scheduleRemovedExpiry()
    let connections = removal.rows.count(where: \.isUninspectedTunnel)
    return TrafficRemovalResult(
      requests: removal.rows.count - connections,
      connections: connections,
      restorable: removed.removals.map(\.id),
    )
  }

  private func markCallsAgain(since removal: RemovedTraffic.Removal) {
    var duplicates = removal.duplicateDetector
    var nPlusOnes = removal.nPlusOneDetector
    for call in transactions where call.sequenceNumber >= removal.nextSequenceNumber {
      let original = duplicates.duplicate(of: call, asOf: call.startTime) { transaction(byId: $0) }
      if let original, !call.isWebSocket {
        call.duplicateOf = original
      }
      guard let mark = nPlusOnes.mark(for: call) else { continue }
      for member in mark.ids.compactMap({ transaction(byId: $0) }) where !member.isWebSocket {
        member.nPlusOneGroup = mark.group
      }
    }
    duplicateDetector = duplicates
    nPlusOneDetector = nPlusOnes
  }

  private func scheduleRemovedExpiry() {
    removedExpiry?.cancel()
    guard let expiry = removed.nextExpiry else {
      removedExpiry = nil
      return
    }
    removedExpiry = Task { [weak self] in
      try? await Task.sleep(until: expiry, clock: .continuous)
      guard !Task.isCancelled, let self else { return }
      removed.forgetExpired()
      didForgetRemoved()
    }
  }
}
