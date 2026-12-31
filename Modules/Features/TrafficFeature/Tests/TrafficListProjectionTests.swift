import Foundation
import Testing
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct TrafficListProjectionTests {
  @Test
  func `responses keep the same rows but reordering and replacement change the list`() {
    let rows = Self.makeTransactions(count: 2)
    rows[0].statusCode = 200
    #expect(TrafficListProjection.sameRows(rows, [rows[0], rows[1]]))
    #expect(!TrafficListProjection.sameRows(rows, [rows[1], rows[0]]))
    #expect(!TrafficListProjection.sameRows(rows, [rows[0]]))
    let replacement = Self.makeTransaction(index: 0)
    #expect(replacement.id == rows[0].id)
    #expect(!TrafficListProjection.sameRows(rows, [replacement, rows[1]]))
  }

  @Test
  func `row menus target selected requests in list order or just the clicked request`() {
    let rows = Self.makeTransactions(count: 3)
    var selection = TrafficListSelectionModel()
    let ids = rows.map(\.id)
    selection.select(ids[2], behavior: .replace, orderedIDs: ids)
    #expect(selection.multipleRows(in: rows).isEmpty)
    selection.select(ids[0], behavior: .toggle, orderedIDs: ids)
    let multiple = selection.multipleRows(in: rows)
    #expect(selection.menuTargets(for: rows[2], multiple: multiple).map(\.id) == [ids[0], ids[2]])
    #expect(selection.menuTargets(for: rows[1], multiple: multiple).map(\.id) == [ids[1]])
  }

  @Test
  func `incremental projection matches canonical rebuild for every sort`() throws {
    for column in TrafficTableColumnID.allCases {
      for ascending in [true, false] {
        let transactions = Self.makeTransactions(count: 48)
        let originalTransactions = Array(transactions.prefix(40))
        let configuration = Self.configuration(
          sortColumn: column,
          sortAscending: ascending,
        )
        let previous = TrafficListProjection.rebuild(
          transactions: originalTransactions,
          configuration: configuration,
        )

        let updated = [
          transactions[2],
          transactions[3],
          transactions[4],
          transactions[5],
          transactions[6],
          transactions[7],
        ]
        transactions[2].method = "PATCH"
        transactions[3].statusCode = 418
        transactions[4].requestHeaders = [("User-Agent", "CrawlerBot/1.0")]
        transactions[5].host = "changed.example.com"
        transactions[5].url = try #require(URL(string: "https://changed.example.com/reordered"))
        transactions[6].responseSize = 1
        transactions[7].completionTime = transactions[7].startTime.addingTimeInterval(99)

        let deleted = [transactions[10], transactions[11]]
        let appended = Array(transactions.suffix(8))
        let activeTransactions = transactions.filter { transaction in
          !deleted.contains { $0.id == transaction.id }
        }
        let transactionByID = Dictionary(
          uniqueKeysWithValues: activeTransactions.map { ($0.id, $0) }
        )
        let changedIDs = Set((updated + deleted + appended).map(\.id))

        let incremental = TrafficListProjection.applying(
          changedTransactionIDs: changedIDs,
          to: previous,
          transactionByID: { transactionByID[$0] },
          configuration: configuration,
        )
        let canonical = TrafficListProjection.rebuild(
          transactions: activeTransactions,
          configuration: configuration,
        )

        #expect(
          incremental.map(\.id) == canonical.map(\.id),
          "Incremental result diverged for \(column.rawValue), ascending=\(ascending)",
        )
      }
    }
  }

  @Test
  func `a device filter keeps only that device's rows, in a rebuild and as rows arrive`() {
    let transactions = Self.makeTransactions(count: 12)
    let phone = TrafficClientID.device("192.168.1.10")
    let configuration = Self.configuration(filter: TrafficFilter(clientFilter: phone))

    let rebuilt = TrafficListProjection.rebuild(transactions: transactions, configuration: configuration)
    #expect(rebuilt.count == 6)
    let onlyThePhone = rebuilt.allSatisfy { $0.clientID == phone }
    #expect(onlyThePhone)

    let arrived = Self.makeTransactions(count: 4, startingAt: 12)
    let byID = Dictionary(uniqueKeysWithValues: (transactions + arrived).map { ($0.id, $0) })
    let incremental = TrafficListProjection.applying(
      changedTransactionIDs: Set(arrived.map(\.id)),
      to: rebuilt,
      transactionByID: { byID[$0] },
      configuration: configuration,
    )
    let canonical = TrafficListProjection.rebuild(transactions: transactions + arrived, configuration: configuration)
    #expect(incremental.map(\.id) == canonical.map(\.id))
    #expect(incremental.count == 8)

    var hostOfDevice = TrafficFilter(clientFilter: phone)
    hostOfDevice.hostFilter = "api1.example.com"
    let narrowed = TrafficListProjection.rebuild(
      transactions: transactions,
      configuration: Self.configuration(
        filter: hostOfDevice,
        revealsMutedHosts: true,
        mutedHosts: ["api1.example.com"],
      ),
    )
    #expect(narrowed.map(\.id) == [Self.deterministicID(1)])
  }

  @Test
  func `folding leaves uninspected connections out of the rows and counts them`() {
    let request = Self.makeTransaction(index: 1, host: "api.example.com")
    let tunnels = [
      Self.makeTunnel(index: 2, host: "pinned.example.com"),
      Self.makeTunnel(index: 3, host: "pinned.example.com"),
      Self.makeTunnel(index: 4, host: "metrics.example.com"),
      Self.makeTunnel(index: 5, host: "muted.example.com"),
    ]
    let transactions = [request] + tunnels
    let folded = Self.configuration(mutedHosts: ["muted.example.com"], foldsUninspectedConnections: true)

    let rows = TrafficListProjection.rebuild(transactions: transactions, configuration: folded)
    #expect(rows.map(\.id) == [request.id])

    let connections = TrafficListProjection.uninspectedConnections(in: transactions, configuration: folded)
    #expect(connections.totalCount == 4)
    #expect(connections.matchingCount == 3)
    let busiest = connections.busiestHosts(limit: 5)
    #expect(busiest.map(\.host) == ["pinned.example.com", "metrics.example.com"])
    #expect(busiest.map(\.count) == [2, 1])
    #expect(connections.busiestHosts(limit: 1).map(\.host) == ["pinned.example.com"])

    let shown = Self.configuration(mutedHosts: ["muted.example.com"])
    #expect(TrafficListProjection.rebuild(transactions: transactions, configuration: shown).count == 4)
    #expect(TrafficListProjection.uninspectedConnections(in: transactions, configuration: shown) == connections)
  }

  @Test
  func `a search or a scope narrows the folded count as it narrows the rows`() {
    let transactions = [
      Self.makeTransaction(index: 1, host: "api.example.com"),
      Self.makeTunnel(index: 2, host: "pinned.example.com"),
      Self.makeTunnel(index: 3, host: "metrics.example.com"),
    ]

    let searched = TrafficListProjection.uninspectedConnections(
      in: transactions,
      configuration: Self.configuration(filter: TrafficFilter(searchText: "pinned"), foldsUninspectedConnections: true),
    )
    #expect(searched.totalCount == 2)
    #expect(searched.busiestHosts(limit: 5).map(\.host) == ["pinned.example.com"])

    let scoped = TrafficListProjection.uninspectedConnections(
      in: transactions,
      configuration: Self.configuration(filter: TrafficFilter(scope: .errors), foldsUninspectedConnections: true),
    )
    #expect(scoped.totalCount == 2)
    #expect(scoped.matchingCount == 0)
  }

  @Test
  func `a page counts only its own connections, as they arrive too`() {
    let ours = Self.makeTunnel(index: 1, host: "pinned.example.com")
    let other = Self.makeTunnel(index: 2, host: "metrics.example.com")
    let late = Self.makeTunnel(index: 3, host: "metrics.example.com")
    var configuration = Self.configuration(filter: TrafficFilter(hostFilter: "pinned.example.com"))
    configuration.page = TrafficPage(host: "pinned.example.com")

    let connections = TrafficListProjection.uninspectedConnections(in: [ours, other], configuration: configuration)
    #expect(connections.totalCount == 1)
    #expect(connections.matchingCount == 1)

    let later = TrafficListProjection.applying(
      changedTransactionIDs: [late.id],
      to: connections,
      transactionByID: { $0 == late.id ? late : nil },
      configuration: configuration,
    )
    #expect(later == connections)
  }

  @Test
  func `a connection off port 443 counts under its host without the port`() {
    let transactions = [
      Self.makeTunnel(index: 1, host: "pinned.example.com"),
      Self.makeTunnel(index: 2, host: "pinned.example.com:8443"),
    ]

    let connections = TrafficListProjection.uninspectedConnections(
      in: transactions,
      configuration: Self.configuration(foldsUninspectedConnections: true),
    )

    let busiest = connections.busiestHosts(limit: 5)
    #expect(busiest.map(\.host) == ["pinned.example.com"])
    #expect(busiest.map(\.count) == [2])
  }

  @Test
  func `the uninspected count follows rows as they arrive and go`() {
    let request = Self.makeTransaction(index: 1, host: "api.example.com")
    let first = Self.makeTunnel(index: 2, host: "pinned.example.com")
    let second = Self.makeTunnel(index: 3, host: "metrics.example.com")
    let configuration = Self.configuration(foldsUninspectedConnections: true)
    let previous = TrafficListProjection.uninspectedConnections(in: [request, first], configuration: configuration)

    let active = [request, second]
    let byID = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
    let incremental = TrafficListProjection.applying(
      changedTransactionIDs: [request.id, first.id, second.id],
      to: previous,
      transactionByID: { byID[$0] },
      configuration: configuration,
    )

    #expect(incremental == TrafficListProjection.uninspectedConnections(in: active, configuration: configuration))
    #expect(incremental.busiestHosts(limit: 5).map(\.host) == ["metrics.example.com"])

    let rows = TrafficListProjection.applying(
      changedTransactionIDs: [second.id],
      to: [request],
      transactionByID: { byID[$0] },
      configuration: configuration,
    )
    #expect(rows.map(\.id) == [request.id])
  }

  @Test
  func `status content type and muted host filtering remain correct`() {
    let matching = Self.makeTransaction(index: 1, host: "api.example.com")
    matching.statusCode = 200
    matching.contentType = .json

    let wrongStatus = Self.makeTransaction(index: 2, host: "api.example.com")
    wrongStatus.statusCode = 503
    wrongStatus.contentType = .json

    let wrongContent = Self.makeTransaction(index: 3, host: "api.example.com")
    wrongContent.statusCode = 201
    wrongContent.contentType = .html

    let muted = Self.makeTransaction(index: 4, host: "muted.example.com")
    muted.statusCode = 204
    muted.contentType = .json

    let pending = Self.makeTransaction(index: 5, host: "api.example.com")
    pending.statusCode = nil
    pending.contentType = .json

    let transactions = [matching, wrongStatus, wrongContent, muted, pending]
    let strictFilter = TrafficFilter(
      statusCodeFilter: .success,
      contentTypeFilter: .json,
    )
    let hiddenMutedConfiguration = Self.configuration(
      filter: strictFilter,
      revealsMutedHosts: false,
      mutedHosts: ["muted.example.com"],
    )

    let hiddenMuted = TrafficListProjection.rebuild(
      transactions: transactions,
      configuration: hiddenMutedConfiguration,
    )
    #expect(hiddenMuted.map(\.id) == [matching.id])

    var explicitHostFilter = strictFilter
    explicitHostFilter.hostFilter = "muted.example.com"
    let explicitHostConfiguration = Self.configuration(
      filter: explicitHostFilter,
      revealsMutedHosts: true,
      mutedHosts: ["muted.example.com"],
    )
    let explicitHost = TrafficListProjection.rebuild(
      transactions: transactions,
      configuration: explicitHostConfiguration,
    )
    #expect(explicitHost.map(\.id) == [muted.id])

    wrongStatus.statusCode = 202
    let transactionByID = Dictionary(
      uniqueKeysWithValues: transactions.map { ($0.id, $0) }
    )
    let incrementallyUpdated = TrafficListProjection.applying(
      changedTransactionIDs: [wrongStatus.id],
      to: hiddenMuted,
      transactionByID: { transactionByID[$0] },
      configuration: hiddenMutedConfiguration,
    )
    let canonical = TrafficListProjection.rebuild(
      transactions: transactions,
      configuration: hiddenMutedConfiguration,
    )
    #expect(incrementallyUpdated.map(\.id) == canonical.map(\.id))
    #expect(incrementallyUpdated.map(\.id) == [wrongStatus.id, matching.id])
  }

  @Test
  func `equal primary values use sequence number as a deterministic tie break`() {
    let transactions = [30, 10, 20].map { sequenceNumber in
      Self.makeTiedTransaction(sequenceNumber: sequenceNumber)
    }

    for column in TrafficTableColumnID.allCases where column != .sequenceNumber {
      for ascending in [true, false] {
        let projected = TrafficListProjection.rebuild(
          transactions: transactions,
          configuration: Self.configuration(
            sortColumn: column,
            sortAscending: ascending,
          ),
        )
        #expect(
          projected.map(\.sequenceNumber) == [10, 20, 30],
          "Tie order changed for \(column.rawValue), ascending=\(ascending)",
        )
      }
    }

    let ascendingSequence = TrafficListProjection.rebuild(
      transactions: transactions,
      configuration: Self.configuration(
        sortColumn: .sequenceNumber,
        sortAscending: true,
      ),
    )
    let descendingSequence = TrafficListProjection.rebuild(
      transactions: transactions,
      configuration: Self.configuration(
        sortColumn: .sequenceNumber,
        sortAscending: false,
      ),
    )
    #expect(ascendingSequence.map(\.sequenceNumber) == [10, 20, 30])
    #expect(descendingSequence.map(\.sequenceNumber) == [30, 20, 10])
  }

  @Test
  func `incremental projection preserves visible selection and invalidates removed selection`() {
    let transactions = Self.makeTransactions(count: 4)
    let configuration = Self.configuration()
    let previous = TrafficListProjection.rebuild(
      transactions: transactions,
      configuration: configuration,
    )
    let preservedSelection = transactions[1].id
    let removedSelection = transactions[2].id

    transactions[1].statusCode = 204
    let activeTransactions = transactions.filter { $0.id != removedSelection }
    let transactionByID = Dictionary(
      uniqueKeysWithValues: activeTransactions.map { ($0.id, $0) }
    )
    let projected = TrafficListProjection.applying(
      changedTransactionIDs: [preservedSelection, removedSelection],
      to: previous,
      transactionByID: { transactionByID[$0] },
      configuration: configuration,
    )

    #expect(TrafficSelection(row: preservedSelection).shown(in: projected.map(\.id)).row == preservedSelection)
    #expect(TrafficSelection(row: removedSelection).shown(in: projected.map(\.id)).isEmpty)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_LIST_BENCHMARK"] == "1"))
  func `benchmark full and incremental projections across capture sizes`() {
    Self.runBenchmark(rowCount: 50, iterations: 100)
    Self.runBenchmark(rowCount: 100, iterations: 100)
    Self.runBenchmark(rowCount: 1000, iterations: 30)
    Self.runBenchmark(rowCount: 10000, iterations: 15)
  }

  private static func runBenchmark(rowCount: Int, iterations: Int) {
    var transactions = makeTransactions(count: rowCount)
    let configuration = configuration(
      filter: TrafficFilter(searchText: "resource"),
      sortColumn: .duration,
      sortAscending: false,
    )
    let previous = TrafficListProjection.rebuild(
      transactions: transactions,
      configuration: configuration,
    )

    let updateCount = max(1, rowCount / 100)
    let updatedTransactions = stride(from: 0, to: updateCount * 7, by: 7).map { index in
      transactions[index]
    }
    for (offset, transaction) in updatedTransactions.enumerated() {
      transaction.statusCode = offset.isMultiple(of: 2) ? 200 : 503
      transaction.responseSize = 50000 + offset
      transaction.completionTime = transaction.startTime.addingTimeInterval(
        Double(updateCount - offset) / 10
      )
    }

    let deletedTransactions = Array(transactions.suffix(max(1, updateCount / 10)))
    let deletedIDs = Set(deletedTransactions.map(\.id))
    transactions.removeAll { deletedIDs.contains($0.id) }

    let appendedTransactions = makeTransactions(
      count: max(1, updateCount / 10),
      startingAt: rowCount,
    )
    transactions.append(contentsOf: appendedTransactions)

    let transactionByID = Dictionary(
      uniqueKeysWithValues: transactions.map { ($0.id, $0) }
    )
    let changedIDs = Set(
      (updatedTransactions + deletedTransactions + appendedTransactions).map(\.id)
    )

    let canonical = TrafficListProjection.rebuild(
      transactions: transactions,
      configuration: configuration,
    )
    let incremental = TrafficListProjection.applying(
      changedTransactionIDs: changedIDs,
      to: previous,
      transactionByID: { transactionByID[$0] },
      configuration: configuration,
    )
    #expect(incremental.map(\.id) == canonical.map(\.id))

    _ = TrafficListProjection.rebuild(
      transactions: transactions,
      configuration: configuration,
    )
    _ = TrafficListProjection.applying(
      changedTransactionIDs: changedIDs,
      to: previous,
      transactionByID: { transactionByID[$0] },
      configuration: configuration,
    )

    let fullSamples = measure(iterations: iterations) {
      TrafficListProjection.rebuild(
        transactions: transactions,
        configuration: configuration,
      )
    }
    let incrementalSamples = measure(iterations: iterations) {
      TrafficListProjection.applying(
        changedTransactionIDs: changedIDs,
        to: previous,
        transactionByID: { transactionByID[$0] },
        configuration: configuration,
      )
    }
    let fullMetrics = Metrics(samples: fullSamples)
    let incrementalMetrics = Metrics(samples: incrementalSamples)

    // swiftlint:disable:next no_direct_standard_out_logs
    print(
      String(
        format: """
          TRAFFIC_LIST_BENCHMARK rows=%d changed=%d iterations=%d \
          full_p50_ms=%.3f full_p95_ms=%.3f full_max_ms=%.3f \
          incremental_p50_ms=%.3f incremental_p95_ms=%.3f incremental_max_ms=%.3f \
          result_equal=true
          """,
        rowCount,
        changedIDs.count,
        iterations,
        fullMetrics.p50,
        fullMetrics.p95,
        fullMetrics.max,
        incrementalMetrics.p50,
        incrementalMetrics.p95,
        incrementalMetrics.max,
      )
    )
  }

  private static func measure(
    iterations: Int,
    operation: () -> [HttpTransaction],
  ) -> [Double] {
    (0 ..< iterations).map { _ in
      let start = ContinuousClock.now
      let result = operation()
      let duration = start.duration(to: ContinuousClock.now)
      precondition(!result.isEmpty)
      return milliseconds(duration)
    }
  }

  private static func milliseconds(_ duration: Duration) -> Double {
    let components = duration.components
    return Double(components.seconds) * 1000
      + Double(components.attoseconds) / 1_000_000_000_000_000
  }

  private struct Metrics {
    let p50: Double
    let p95: Double
    let max: Double

    init(samples: [Double]) {
      let sorted = samples.sorted()
      p50 = Self.percentile(0.50, in: sorted)
      p95 = Self.percentile(0.95, in: sorted)
      max = sorted.last ?? 0
    }

    private static func percentile(_ percentile: Double, in sorted: [Double]) -> Double {
      guard !sorted.isEmpty else { return 0 }
      let index = Swift.max(
        0,
        Swift.min(sorted.count - 1, Int(ceil(percentile * Double(sorted.count))) - 1),
      )
      return sorted[index]
    }
  }

  @Test
  func `a search condition is read from the answers, and a row without one stays out`() {
    let transactions = Self.makeTransactions(count: 4)
    for transaction in transactions {
      transaction.responseHeaders = [("Content-Type", "text/plain")]
      transaction.responseBody = Data("needle".utf8)
    }
    let rules = FilterQueryLanguage.parse("resp-body~needle OR url!=~/nothing/")
    let conditions = rules.searchConditions
    var answers = TrafficSearchAnswers(conditions: conditions)
    answers.record(
      [
        TrafficSearchMatch(id: transactions[0].id, answers: [.met, .notMet]),
        TrafficSearchMatch(id: transactions[1].id, answers: [.notMet, .notMet]),
        TrafficSearchMatch(id: transactions[2].id, answers: [.notMet, .met]),
      ],
      asked: conditions,
    )
    let configuration = Self.configuration(
      filter: TrafficFilter(rules: rules),
      search: answers,
      sortColumn: .sequenceNumber,
      sortAscending: true,
    )

    let rebuilt = TrafficListProjection.rebuild(transactions: transactions, configuration: configuration)

    #expect(rebuilt.map(\.id) == [transactions[0].id, transactions[2].id])

    answers.record([TrafficSearchMatch(id: transactions[3].id, answers: [.met, .met])], asked: conditions)
    let answered = Self.configuration(
      filter: TrafficFilter(rules: rules),
      search: answers,
      sortColumn: .sequenceNumber,
      sortAscending: true,
    )
    let incremental = TrafficListProjection.applying(
      changedTransactionIDs: [transactions[3].id],
      to: rebuilt,
      transactionByID: { id in transactions.first { $0.id == id } },
      configuration: answered,
    )

    #expect(incremental.map(\.id) == [transactions[0].id, transactions[2].id, transactions[3].id])
    #expect(
      incremental.map(\.id)
        == TrafficListProjection.rebuild(transactions: transactions, configuration: answered).map(\.id)
    )
  }

  @Test
  func `rows a comparison did not finish on are counted where the filter would keep them`() {
    let transactions = Self.makeTransactions(count: 4)
    let byID = Dictionary(uniqueKeysWithValues: transactions.map { ($0.id, $0) })
    let rules = FilterQueryLanguage.parse("resp-body=~x+ method:GET")
    let conditions = rules.searchConditions
    var answers = TrafficSearchAnswers(conditions: conditions)
    answers.record(
      [
        TrafficSearchMatch(id: transactions[0].id, answers: [.unfinished]),
        TrafficSearchMatch(id: transactions[1].id, answers: [.unfinished]),
        TrafficSearchMatch(id: transactions[2].id, answers: [.met]),
      ],
      asked: conditions,
    )
    let configuration = Self.configuration(filter: TrafficFilter(rules: rules), search: answers)

    let unchecked = TrafficListProjection.uncheckedRows(transactionByID: { byID[$0] }, configuration: configuration)

    #expect(TrafficListProjection.rebuild(transactions: transactions, configuration: configuration).isEmpty)
    #expect(unchecked.ids == [transactions[0].id])
    let muted = Self.configuration(filter: TrafficFilter(rules: rules), mutedHosts: ["api0.example.com"], search: answers)
    #expect(TrafficListProjection.uncheckedRows(transactionByID: { byID[$0] }, configuration: muted).count == 0)

    answers.record([TrafficSearchMatch(id: transactions[0].id, answers: [.met])], asked: conditions)
    let answered = Self.configuration(filter: TrafficFilter(rules: rules), search: answers)
    let incremental = TrafficListProjection.applying(
      changedTransactionIDs: [transactions[0].id],
      to: unchecked,
      transactionByID: { byID[$0] },
      configuration: answered,
    )

    #expect(incremental.count == 0)
    #expect(incremental == TrafficListProjection.uncheckedRows(transactionByID: { byID[$0] }, configuration: answered))
    #expect(TrafficListProjection.rebuild(transactions: transactions, configuration: answered).map(\.id) == [transactions[0].id])
  }

  private static func configuration(
    filter: TrafficFilter = .init(),
    revealsMutedHosts: Bool = false,
    mutedHosts: Set<String> = [],
    foldsUninspectedConnections: Bool = false,
    search: TrafficSearchAnswers = .init(),
    sortColumn: TrafficTableColumnID? = .time,
    sortAscending: Bool = false,
  ) -> TrafficListProjection.Configuration {
    TrafficListProjection.Configuration(
      filter: filter,
      revealsMutedHosts: revealsMutedHosts,
      mutedHosts: mutedHosts,
      foldsUninspectedConnections: foldsUninspectedConnections,
      search: search,
      sortColumn: sortColumn,
      sortAscending: sortAscending,
    )
  }

  private static func makeTransactions(
    count: Int,
    startingAt startIndex: Int = 0,
  ) -> [HttpTransaction] {
    (startIndex ..< startIndex + count).map { makeTransaction(index: $0) }
  }

  private static func makeTunnel(index: Int, host: String) -> HttpTransaction {
    HttpTransaction(
      id: deterministicID(index),
      sequenceNumber: index,
      startTime: Date(timeIntervalSinceReferenceDate: 1_000_000 + Double(index)),
      method: "CONNECT",
      url: URL(string: "https://\(host)")!,
      host: host,
      requestHeaders: [("Host", "\(host):443")],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
  }

  private static func makeTransaction(
    index: Int,
    host: String? = nil,
  ) -> HttpTransaction {
    let methods = ["GET", "POST", "PUT", "DELETE"]
    let statuses: [Int?] = [nil, 200, 201, 302, 404, 500]
    let contentTypes: [ContentType] = [.unknown, .json, .html, .plainText, .image("png"), .binary]
    let resolvedHost = host ?? "api\(index % 7).example.com"
    let startTime = Date(timeIntervalSinceReferenceDate: 1_000_000 + Double(index % 23))
    let transaction = HttpTransaction(
      id: deterministicID(index),
      sequenceNumber: index,
      startTime: startTime,
      method: methods[index % methods.count],
      url: URL(string: "https://\(resolvedHost)/resource/\(index % 19)?id=\(index)")!,
      host: resolvedHost,
      requestHeaders: requestHeaders(for: index),
      requestBody: nil,
      requestSize: 128 + index % 2048,
      isHTTPS: !index.isMultiple(of: 5),
      clientAddress: index.isMultiple(of: 2) ? "127.0.0.1" : "192.168.1.10",
    )
    transaction.statusCode = statuses[index % statuses.count]
    transaction.contentType = contentTypes[index % contentTypes.count]
    transaction.responseSize = index.isMultiple(of: 4) ? nil : 512 + index % 8192
    if !index.isMultiple(of: 5) {
      transaction.completionTime = startTime.addingTimeInterval(Double(index % 37) / 10)
    }
    return transaction
  }

  private static func makeTiedTransaction(sequenceNumber: Int) -> HttpTransaction {
    let startTime = Date(timeIntervalSinceReferenceDate: 2_000_000)
    let transaction = HttpTransaction(
      id: deterministicID(sequenceNumber + 20000),
      sequenceNumber: sequenceNumber,
      startTime: startTime,
      method: "GET",
      url: URL(string: "https://tie.example.com/same")!,
      host: "tie.example.com",
      requestHeaders: [("User-Agent", "CFNetwork/1498.700.2 Darwin/23.6.0")],
      requestBody: nil,
      requestSize: 128,
      isHTTPS: true,
      clientAddress: "127.0.0.1",
    )
    transaction.statusCode = 200
    transaction.contentType = .json
    transaction.responseSize = 512
    transaction.completionTime = startTime.addingTimeInterval(1)
    return transaction
  }

  private static func requestHeaders(for index: Int) -> [(String, String)] {
    switch index % 4 {
    case 0:
      [("User-Agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X) Version/18.0 Safari/605.1.15")]
    case 1:
      [("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Mobile/15E148")]
    case 2:
      [("User-Agent", "CrawlerBot/1.0")]
    default:
      []
    }
  }

  private static func deterministicID(_ value: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012llX", value))!
  }
}
