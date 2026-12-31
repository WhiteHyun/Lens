import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine

@MainActor
struct TrafficListProjection {
  struct Configuration {
    var page: TrafficPage = .wholeCapture
    let filter: TrafficFilter
    let revealsMutedHosts: Bool
    let mutedHosts: Set<String>
    var foldsUninspectedConnections = false
    var search: TrafficSearchAnswers = .init()
    let sortColumn: TrafficTableColumnID?
    let sortAscending: Bool
  }

  static func sameRows(_ lhs: [HttpTransaction], _ rhs: [HttpTransaction]) -> Bool {
    lhs.elementsEqual(rhs, by: { $0 === $1 })
  }

  static func rebuild(
    transactions: [HttpTransaction],
    configuration: Configuration,
  ) -> [HttpTransaction] {
    sort(
      transactions.filter { matches($0, configuration: configuration) },
      configuration: configuration,
    )
  }

  static func applying(
    changedTransactionIDs: Set<UUID>,
    to current: [HttpTransaction],
    transactionByID: (UUID) -> HttpTransaction?,
    configuration: Configuration,
  ) -> [HttpTransaction] {
    guard !changedTransactionIDs.isEmpty else { return current }

    let retained = current.filter { !changedTransactionIDs.contains($0.id) }
    let changed = changedTransactionIDs
      .compactMap(transactionByID)
      .filter { matches($0, configuration: configuration) }
    let sortedChanges = sort(changed, configuration: configuration)
    return merge(retained, sortedChanges, configuration: configuration)
  }

  private static func matches(
    _ transaction: HttpTransaction,
    configuration: Configuration,
  ) -> Bool {
    if configuration.foldsUninspectedConnections, transaction.isUninspectedTunnel {
      return false
    }
    return matchesFilter(transaction, configuration: configuration)
  }

  private static func matchesFilter(
    _ transaction: HttpTransaction,
    configuration: Configuration,
  ) -> Bool {
    let search = configuration.search
    let id = transaction.id
    guard configuration.filter.matches(transaction, searchMatch: { search.answer($0, for: id) }) else { return false }
    guard !configuration.revealsMutedHosts else { return true }
    return !configuration.mutedHosts.contains(MutedHostRecord.normalizedHost(transaction.host))
  }

  struct UninspectedConnections: Equatable {
    fileprivate(set) var ids: Set<UUID> = []
    fileprivate(set) var matchingHosts: [UUID: String] = [:]

    var totalCount: Int {
      ids.count
    }

    var matchingCount: Int {
      matchingHosts.count
    }

    func busiestHosts(limit: Int) -> [(host: String, count: Int)] {
      var counts = [String: Int]()
      for host in matchingHosts.values {
        counts[host, default: 0] += 1
      }
      return counts
        .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        .prefix(limit)
        .map { (host: $0.key, count: $0.value) }
    }
  }

  static func uninspectedConnections(
    in transactions: [HttpTransaction],
    configuration: Configuration,
  ) -> UninspectedConnections {
    var connections = UninspectedConnections()
    for transaction in transactions where transaction.isUninspectedTunnel {
      note(transaction, in: &connections, configuration: configuration)
    }
    return connections
  }

  static func applying(
    changedTransactionIDs: Set<UUID>,
    to current: UninspectedConnections,
    transactionByID: (UUID) -> HttpTransaction?,
    configuration: Configuration,
  ) -> UninspectedConnections {
    var connections = current
    for id in changedTransactionIDs {
      connections.ids.remove(id)
      connections.matchingHosts[id] = nil
      if let transaction = transactionByID(id), transaction.isUninspectedTunnel {
        note(transaction, in: &connections, configuration: configuration)
      }
    }
    return connections
  }

  private static func note(
    _ transaction: HttpTransaction,
    in connections: inout UninspectedConnections,
    configuration: Configuration,
  ) {
    guard configuration.page.holds(transaction) else { return }
    connections.ids.insert(transaction.id)
    if matchesFilter(transaction, configuration: configuration) {
      connections.matchingHosts[transaction.id] = transaction.url.host(percentEncoded: false) ?? transaction.host
    }
  }

  struct UncheckedRows: Equatable {
    fileprivate(set) var ids: Set<UUID> = []

    var count: Int {
      ids.count
    }
  }

  static func uncheckedRows(
    transactionByID: (UUID) -> HttpTransaction?,
    configuration: Configuration,
  ) -> UncheckedRows {
    var rows = UncheckedRows()
    for id in configuration.search.unfinishedIDs {
      if let transaction = transactionByID(id), isUnchecked(transaction, configuration: configuration) {
        rows.ids.insert(id)
      }
    }
    return rows
  }

  static func applying(
    changedTransactionIDs: Set<UUID>,
    to current: UncheckedRows,
    transactionByID: (UUID) -> HttpTransaction?,
    configuration: Configuration,
  ) -> UncheckedRows {
    var rows = current
    let unfinished = configuration.search.unfinishedIDs
    for id in changedTransactionIDs {
      rows.ids.remove(id)
      if
        unfinished.contains(id),
        let transaction = transactionByID(id),
        isUnchecked(transaction, configuration: configuration) {
        rows.ids.insert(id)
      }
    }
    return rows
  }

  private static func isUnchecked(_ transaction: HttpTransaction, configuration: Configuration) -> Bool {
    if configuration.foldsUninspectedConnections, transaction.isUninspectedTunnel {
      return false
    }
    if
      !configuration.revealsMutedHosts,
      configuration.mutedHosts.contains(MutedHostRecord.normalizedHost(transaction.host)) {
      return false
    }
    let search = configuration.search
    let id = transaction.id
    return configuration.filter.answer(for: transaction) { search.answer($0, for: id) } == .unfinished
  }

  static func sorted(
    _ transactions: [HttpTransaction],
    by column: TrafficTableColumnID,
    ascending: Bool,
  ) -> [HttpTransaction] {
    let configuration = Configuration(
      filter: TrafficFilter(),
      revealsMutedHosts: true,
      mutedHosts: [],
      sortColumn: column,
      sortAscending: ascending,
    )
    return sort(transactions, configuration: configuration)
  }

  private static func sort(
    _ transactions: [HttpTransaction],
    configuration: Configuration,
  ) -> [HttpTransaction] {
    transactions.sorted {
      isOrderedBefore($0, $1, configuration: configuration)
    }
  }

  private static func merge(
    _ lhs: [HttpTransaction],
    _ rhs: [HttpTransaction],
    configuration: Configuration,
  ) -> [HttpTransaction] {
    var merged = [HttpTransaction]()
    merged.reserveCapacity(lhs.count + rhs.count)
    var lhsIndex = 0
    var rhsIndex = 0

    while lhsIndex < lhs.count, rhsIndex < rhs.count {
      if isOrderedBefore(rhs[rhsIndex], lhs[lhsIndex], configuration: configuration) {
        merged.append(rhs[rhsIndex])
        rhsIndex += 1
      } else {
        merged.append(lhs[lhsIndex])
        lhsIndex += 1
      }
    }

    if lhsIndex < lhs.count {
      merged.append(contentsOf: lhs[lhsIndex...])
    }
    if rhsIndex < rhs.count {
      merged.append(contentsOf: rhs[rhsIndex...])
    }
    return merged
  }

  private static func isOrderedBefore(
    _ lhs: HttpTransaction,
    _ rhs: HttpTransaction,
    configuration: Configuration,
  ) -> Bool {
    if let column = configuration.sortColumn {
      let lhsBeforeRhs = compare(column: column, lhs: lhs, rhs: rhs)
      let rhsBeforeLhs = compare(column: column, lhs: rhs, rhs: lhs)
      if lhsBeforeRhs != rhsBeforeLhs {
        return configuration.sortAscending ? lhsBeforeRhs : rhsBeforeLhs
      }
    }

    if lhs.sequenceNumber != rhs.sequenceNumber {
      return lhs.sequenceNumber < rhs.sequenceNumber
    }
    return lhs.id.uuidString < rhs.id.uuidString
  }

  private static func compare(
    column: TrafficTableColumnID,
    lhs: HttpTransaction,
    rhs: HttpTransaction,
  ) -> Bool {
    switch column {
    case .sequenceNumber:
      lhs.sequenceNumber < rhs.sequenceNumber

    case .method:
      lhs.method < rhs.method

    case .status:
      (lhs.statusCode ?? -1) < (rhs.statusCode ?? -1)

    case .origin:
      originLabel(for: lhs) < originLabel(for: rhs)

    case .device:
      (lhs.clientApp?.titleWithSimulator ?? lhs.clientAddress ?? "")
        < (rhs.clientApp?.titleWithSimulator ?? rhs.clientAddress ?? "")

    case .host:
      lhs.host < rhs.host

    case .path:
      lhs.url.path < rhs.url.path

    case .time:
      lhs.startTime < rhs.startTime

    case .size:
      (lhs.responseSize ?? lhs.requestSize) < (rhs.responseSize ?? rhs.requestSize)

    case .duration:
      (lhs.duration ?? 0) < (rhs.duration ?? 0)

    case .requestSize:
      lhs.requestSize < rhs.requestSize
    }
  }

  private static func originLabel(for transaction: HttpTransaction) -> String {
    TrafficOrigin.classify(transaction).displayName
  }
}
