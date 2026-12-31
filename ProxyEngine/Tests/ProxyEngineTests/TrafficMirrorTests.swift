import Foundation
import Synchronization
import Testing
@testable import ProxyEngine

@MainActor
struct TrafficMirrorTests {
  private let core: TrafficStore = .init()
  private let mirror: TrafficStore = .init()

  private func request(
    _ path: String,
    id: UUID = UUID(),
    host: String = "api.example.com",
    userAgent: String? = nil,
    clientAddress: String? = nil,
  ) async throws -> UUID {
    try core.recordNewRequest(
      id: id,
      method: "POST",
      url: #require(URL(string: "https://\(host)\(path)")),
      host: host,
      headers: [("Content-Type", "application/json")] + (userAgent.map { [("User-Agent", $0)] } ?? []),
      body: Data("{\"q\":1}".utf8),
      isHTTPS: true,
      requestSentTime: .now,
      clientAddress: clientAddress,
    )
    try await settle { core.transaction(byId: id) != nil }
    return id
  }

  private func respond(_ id: UUID, body: String = "{\"ok\":true}") async throws {
    core.recordResponse(
      transactionId: id,
      statusCode: 200,
      statusMessage: "OK",
      headers: [("Content-Type", "application/json")],
      body: Data(body.utf8),
    )
    try await settle { core.transaction(byId: id)?.responseBody == Data(body.utf8) }
  }

  private func settle(_ done: () -> Bool) async throws {
    for _ in 0 ..< 200 where !done() {
      await Task.yield()
    }
    #expect(done())
  }

  @discardableResult
  private func sync(from version: Int) -> Int {
    let batch = core.mirrorChanges(since: version)
    mirror.apply(batch)
    return batch.version
  }

  private func expectInStep() {
    #expect(mirror.transactions.map(\.id) == core.transactions.map(\.id))
    #expect(mirror.transactions.map(\.statusCode) == core.transactions.map(\.statusCode))
    #expect(mirror.transactions.map(\.highlightColor) == core.transactions.map(\.highlightColor))
    #expect(mirror.uniqueHosts == core.uniqueHosts)
    #expect(mirror.clientRoster == core.clientRoster)
    #expect(mirror.isPaused == core.isPaused)
  }

  @Test
  func `the core and its mirror count the same devices, through a delete and a clear`() async throws {
    let iPhone = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) AppleWebKit/605.1.15"
    let first = try await request("/a", userAgent: iPhone, clientAddress: "192.168.0.12")
    _ = try await request("/b", userAgent: iPhone, clientAddress: "192.168.0.12")
    _ = try await request("/c", userAgent: "curl/8.7.1", clientAddress: "127.0.0.1")
    var version = sync(from: 0)
    expectInStep()
    #expect(core.clientRoster.clients == [
      TrafficClient(id: .device("192.168.0.12"), platform: .iPhone, requestCount: 2),
      TrafficClient(id: .thisMac, requestCount: 1),
    ])
    #expect(core.clientRoster.hasOtherDevices)
    #expect(core.clientRoster.hasSeveralDevices)

    core.deleteTransactions(ids: [first])
    version = sync(from: version)
    expectInStep()
    #expect(mirror.clientRoster.client(.device("192.168.0.12"))?.requestCount == 1)

    core.clearAll()
    sync(from: version)
    #expect(core.clientRoster.isEmpty)
    #expect(mirror.clientRoster.isEmpty)
    #expect(!mirror.clientRoster.hasOtherDevices)
  }

  @Test
  func `a new mirror gets the whole capture without bodies`() async throws {
    let id = try await request("/a")
    try await respond(id)

    let batch = core.mirrorChanges(since: 0)
    mirror.apply(batch)

    expectInStep()
    let row = try #require(mirror.transaction(byId: id))
    #expect(!row.bodiesLoaded)
    #expect(row.requestBody == nil && row.responseBody == nil)
    #expect(row.hasRequestBody)
    #expect(row.hasResponseBody)
    #expect(row.requestHeaders.first?.0 == "Content-Type")
  }

  @Test
  func `later batches carry only what changed`() async throws {
    let first = try await request("/a")
    var version = sync(from: 0)

    let second = try await request("/b", host: "cdn.example.com")
    try await respond(first)
    let batch = core.mirrorChanges(since: version)
    #expect(!batch.isFullSnapshot)
    #expect(Set(batch.rows.map(\.id)) == [first, second])
    mirror.apply(batch)
    version = batch.version
    expectInStep()

    core.setHighlightColor(id: second, color: .green)
    core.setPaused(true)
    version = sync(from: version)
    expectInStep()

    core.deleteTransactions(ids: [first])
    let deletion = core.mirrorChanges(since: version)
    #expect(deletion.removedIDs == [first])
    mirror.apply(deletion)
    expectInStep()
  }

  @Test
  func `a clear sends the whole capture again`() async throws {
    _ = try await request("/a")
    let version = sync(from: 0)
    core.clearAll()
    let fresh = try await request("/b")

    let batch = core.mirrorChanges(since: version)
    #expect(batch.isFullSnapshot)
    mirror.apply(batch)
    #expect(mirror.transactions.map(\.id) == [fresh])
  }

  @Test
  func `the mirror's own list journal reports the rows it changed`() async throws {
    let id = try await request("/a")
    sync(from: 0)
    let listVersion = mirror.listVersion

    try await respond(id)
    sync(from: core.updateVersion - 1)
    let changes = mirror.trafficListChanges(since: listVersion)
    #expect(changes.changedTransactionIDs.contains(id) || changes.requiresFullReload)
  }

  @Test
  func `fetched bodies attach until the row changes`() async throws {
    let id = try await request("/a")
    try await respond(id, body: "first")
    var version = sync(from: 0)

    let bodies = try #require(core.bodies(for: id))
    mirror.attachBodies(bodies, to: id)
    let row = try #require(mirror.transaction(byId: id))
    #expect(row.bodiesLoaded)
    #expect(row.responseBody == Data("first".utf8))
    #expect(row.requestBody == Data("{\"q\":1}".utf8))

    try await respond(id, body: "second")
    version = sync(from: version)
    #expect(!row.bodiesLoaded)
    #expect(row.responseBody == Data("first".utf8))
    #expect(try mirror.attachBodies(#require(core.bodies(for: id)), to: id))
    #expect(row.responseBody == Data("second".utf8))
  }

  @Test
  func `the mirror keeps bodies for only the most recent rows`() async throws {
    var ids = [UUID]()
    for index in 0 ... TrafficStore.mirrorBodyLimit {
      try await ids.append(request("/\(index)"))
    }
    sync(from: 0)
    for id in ids {
      try mirror.attachBodies(#require(core.bodies(for: id)), to: id)
    }

    #expect(mirror.transaction(byId: ids[0])?.bodiesLoaded == false)
    #expect(mirror.transaction(byId: ids[0])?.requestBody == nil)
    #expect(mirror.transactions.count { $0.bodiesLoaded } == TrafficStore.mirrorBodyLimit)
  }

  @Test
  func `a caller from the future or behind the journal gets a snapshot`() async throws {
    _ = try await request("/a")
    #expect(core.mirrorChanges(since: core.updateVersion + 5).isFullSnapshot)
    #expect(core.mirrorChanges(since: -1).isFullSnapshot)
    let current = core.mirrorChanges(since: core.updateVersion)
    #expect(!current.isFullSnapshot && current.rows.isEmpty)
  }

  @Test
  func `a highlight keeps attached bodies`() async throws {
    let id = try await request("/a")
    try await respond(id)
    let version = sync(from: 0)
    #expect(try mirror.attachBodies(#require(core.bodies(for: id)), to: id))

    core.setHighlightColor(id: id, color: .blue)
    sync(from: version)
    #expect(mirror.transaction(byId: id)?.highlightColor == .blue)
    #expect(mirror.transaction(byId: id)?.bodiesLoaded == true)
  }

  @Test
  func `bodies read ahead of the mirror bring the row along`() async throws {
    let id = try await request("/a")
    let version = sync(from: 0)
    try await respond(id, body: "late")

    let bodies = try #require(core.bodies(for: id))
    #expect(mirror.attachBodies(bodies, to: id))
    #expect(mirror.transaction(byId: id)?.statusCode == 200)
    #expect(mirror.transaction(byId: id)?.responseBody == Data("late".utf8))

    sync(from: version)
    #expect(mirror.transaction(byId: id)?.bodiesLoaded == true)
  }

  @Test
  func `WebSocket messages reach the mirror and mark its messages stale`() async throws {
    let id = try await request("/socket")
    core.recordWebSocketUpgrade(transactionId: id)
    core.recordWebSocketMessage(
      transactionId: id,
      message: WebSocketMessage(direction: .received, opcode: .text, payload: Data("hello".utf8)),
    )
    try await settle { core.transaction(byId: id)?.webSocketMessageCount == 1 }
    var version = sync(from: 0)
    #expect(try mirror.attachBodies(#require(core.bodies(for: id)), to: id))
    let row = try #require(mirror.transaction(byId: id))
    #expect(row.isWebSocket && row.webSocketMessages.count == 1)

    core.recordWebSocketMessage(
      transactionId: id,
      message: WebSocketMessage(direction: .sent, opcode: .text, payload: Data("again".utf8)),
    )
    try await settle { core.transaction(byId: id)?.webSocketMessageCount == 2 }
    version = sync(from: version)
    #expect(row.webSocketMessageCount == 2)
    #expect(!row.bodiesLoaded)
    #expect(row.webSocketMessages.count == 1)
  }

  @Test
  func `bodies older than the mirror's row are ignored`() async throws {
    let id = try await request("/a")
    try await respond(id, body: "old")
    sync(from: 0)
    let stale = try #require(core.bodies(for: id))

    try await respond(id, body: "newer")
    sync(from: 0)
    #expect(!mirror.attachBodies(stale, to: id))
    #expect(mirror.transaction(byId: id)?.bodiesLoaded == false)
  }

  private func redraws(
    reading read: @escaping @MainActor () -> Void,
    when change: () async throws -> Void,
  ) async rethrows -> Bool {
    let fired = Mutex(false)
    withObservationTracking(read) {
      fired.withLock { $0 = true }
    }
    try await change()
    return fired.withLock { $0 }
  }

  @Test
  func `isEmpty follows the rows and changes only when they come or go`() async throws {
    #expect(core.isEmpty && mirror.isEmpty)
    _ = try await request("/a")
    var version = sync(from: 0)
    #expect(!core.isEmpty && !mirror.isEmpty)

    let redrawn = try await redraws(reading: { _ = mirror.isEmpty }, when: {
      _ = try await request("/b")
      version = sync(from: version)
    })
    #expect(!redrawn)
    #expect(mirror.transactions.count == 2)

    core.clearAll()
    sync(from: version)
    #expect(core.isEmpty && mirror.isEmpty)
  }

  @Test
  func `untrackedTransaction finds a row without the reader depending on the rows`() async throws {
    let id = try await request("/a")
    var version = sync(from: 0)
    #expect(mirror.untrackedTransaction(byId: id) === mirror.transaction(byId: id))
    #expect(mirror.untrackedTransaction(byId: UUID()) == nil)

    let untracked = try await redraws(reading: { _ = mirror.untrackedTransaction(byId: id) }, when: {
      _ = try await request("/b")
      version = sync(from: version)
    })
    #expect(!untracked)

    let tracked = try await redraws(reading: { _ = mirror.transaction(byId: id) }, when: {
      _ = try await request("/c")
      sync(from: version)
    })
    #expect(tracked)
  }

  @Test
  func `awaitedTransaction depends on the rows until its row is there, and not after`() async throws {
    let id = UUID()
    var version = sync(from: 0)
    #expect(mirror.awaitedTransaction(byId: id) == nil)

    let waiting = try await redraws(reading: { _ = mirror.awaitedTransaction(byId: id) }, when: {
      _ = try await request("/a", id: id)
      version = sync(from: version)
    })
    #expect(waiting)
    #expect(mirror.awaitedTransaction(byId: id) === mirror.transaction(byId: id))

    let found = try await redraws(reading: { _ = mirror.awaitedTransaction(byId: id) }, when: {
      _ = try await request("/b")
      version = sync(from: version)
    })
    #expect(!found)

    let cleared = await redraws(reading: { _ = mirror.awaitedTransaction(byId: id) }, when: {
      core.clearAll()
      sync(from: version)
    })
    #expect(cleared)
    #expect(mirror.awaitedTransaction(byId: id) == nil)
  }

  @Test
  func `existingTransaction redraws its reader when rows leave, not as they come`() async throws {
    let id = try await request("/a")
    let other = try await request("/b")
    var version = sync(from: 0)
    #expect(mirror.existingTransaction(byId: id) === mirror.transaction(byId: id))

    let recorded = try await redraws(reading: { _ = mirror.existingTransaction(byId: id) }, when: {
      try await respond(other)
      _ = try await request("/c")
      version = sync(from: version)
    })
    #expect(!recorded)

    let deleted = await redraws(reading: { _ = mirror.existingTransaction(byId: id) }, when: {
      core.deleteTransactions(ids: [id])
      sync(from: version)
    })
    #expect(deleted)
    #expect(mirror.existingTransaction(byId: id) == nil)
  }

  private func capture(_ path: String, at offset: TimeInterval) throws -> UUID {
    let transaction = try HttpTransaction(
      sequenceNumber: core.nextSequenceNumber,
      startTime: Date(timeIntervalSinceReferenceDate: offset),
      method: "POST",
      url: #require(URL(string: "https://api.example.com\(path)")),
      host: "api.example.com",
      requestHeaders: [("Content-Type", "application/json")],
      requestBody: Data("{\"q\":1}".utf8),
      requestSize: 7,
      isHTTPS: true,
    )
    core.capture(transaction)
    return transaction.id
  }

  private func expectRun(_ group: UUID, _ ids: [UUID]) {
    for store in [core, mirror] {
      #expect(store.nPlusOneCalls(in: group).map(\.id) == ids)
      #expect(store.transactions.filter { $0.nPlusOneGroup == group }.map(\.id) == ids)
    }
  }

  @Test
  func `an N+1 run is kept as calls join and leave, and redraws only its readers`() async throws {
    var users = [UUID]()
    for item in 1 ... 4 {
      try users.append(capture("/users/\(item)", at: Double(item) / 10))
    }
    var version = sync(from: 0)
    let group = users[0]
    expectRun(group, [])

    let marked = try await redraws(reading: { _ = mirror.nPlusOneCalls(in: group) }, when: {
      try users.append(capture("/users/5", at: 0.5))
      version = sync(from: version)
    })
    #expect(marked)
    expectRun(group, users)

    let other = try await redraws(reading: { _ = mirror.nPlusOneCalls(in: group) }, when: {
      _ = try capture("/orders", at: 0.5)
      version = sync(from: version)
    })
    #expect(!other)

    let joined = try await redraws(reading: { _ = mirror.nPlusOneCalls(in: group) }, when: {
      try users.append(capture("/users/6", at: 0.6))
      version = sync(from: version)
    })
    #expect(joined)
    expectRun(group, users)

    core.deleteTransactions(ids: [users[2]])
    version = sync(from: version)
    users.remove(at: 2)
    expectRun(group, users)

    let fresh = TrafficStore()
    fresh.apply(core.mirrorChanges(since: -1))
    #expect(fresh.nPlusOneCalls(in: group).map(\.id) == users)

    core.clearAll()
    sync(from: version)
    expectRun(group, [])
  }

  private func nPlusOneRun() throws -> [UUID] {
    var users = [UUID]()
    for item in 1 ... 5 {
      try users.append(capture("/users/\(item)", at: Double(item) / 10))
    }
    return users
  }

  @Test
  func `a call after its run's calls were all deleted begins a run`() throws {
    let users = try nPlusOneRun()
    core.deleteTransactions(ids: Set(users))

    let next = try capture("/users/6", at: 0.6)
    sync(from: 0)
    #expect(core.transaction(byId: next)?.nPlusOneGroup == nil)
    expectRun(users[0], [])
  }

  @Test
  func `a call upgraded to a WebSocket leaves its run`() async throws {
    let users = try nPlusOneRun()
    let version = sync(from: 0)
    expectRun(users[0], users)

    core.recordWebSocketUpgrade(transactionId: users[3])
    try await settle { core.transaction(byId: users[3])?.isWebSocket == true }
    sync(from: version)
    expectRun(users[0], users.filter { $0 != users[3] })
  }

  @Test
  func `a row whose bodies come ahead of its batch joins its run with them`() async throws {
    var users = [UUID]()
    for item in 1 ... 4 {
      try users.append(capture("/users/\(item)", at: Double(item) / 10))
    }
    let version = sync(from: 0)
    try users.append(capture("/users/5", at: 0.5))
    try await respond(users[1])

    let bodies = try #require(core.bodies(for: users[1]))
    #expect(mirror.attachBodies(bodies, to: users[1]))
    #expect(mirror.nPlusOneCalls(in: users[0]).map(\.id) == [users[1]])
    #expect(mirror.transactions.filter { $0.nPlusOneGroup == users[0] }.map(\.id) == [users[1]])

    sync(from: version)
    expectRun(users[0], users)
  }
}

@MainActor
struct BreakpointQueueMirrorTests {
  private let mirror: BreakpointEngine = .init()
  private let first: BreakpointInterception = .waiting()
  private let second: BreakpointInterception = .waiting()

  private func apply(_ interceptions: BreakpointInterception...) {
    mirror.applyMirror(BreakpointQueueSnapshot(isArmed: true, interceptions: interceptions))
  }

  private var shown: [UUID] {
    mirror.activeInterceptions.map(\.id)
  }

  @Test
  func `a mirror shows the core's paused items and armed switch`() {
    apply(first)
    #expect(mirror.isArmed)
    #expect(shown == [first.id])

    apply()
    #expect(shown.isEmpty)
  }

  @Test
  func `an answered item leaves the mirror at once`() {
    apply(first, second)
    mirror.mirrorAnswered([first.id])
    #expect(shown == [second.id])
  }

  @Test
  func `a snapshot from before the answer doesn't bring the item back`() {
    apply(first)
    mirror.mirrorAnswered([first.id])
    apply(first, second)
    #expect(shown == [second.id])

    apply(second)
    #expect(shown == [second.id])
  }

  @Test
  func `another core's queue is shown whole`() {
    apply(first, second)
    mirror.mirrorAnswered([first.id])
    mirror.clearMirror()
    #expect(shown.isEmpty)

    apply(first, second)
    #expect(shown == [first.id, second.id])
  }
}

extension BreakpointInterception {
  fileprivate static func waiting() -> Self {
    Self(
      id: UUID(),
      transactionId: UUID(),
      phase: .request,
      matchedRule: BreakpointRule(name: "Pause", interceptRequest: true, interceptResponse: false),
      method: "GET",
      url: "https://api.example.com/items",
      headers: [],
      body: nil,
      statusCode: nil,
      statusMessage: nil,
      requestHeaders: nil,
      requestBody: nil,
    )
  }
}
