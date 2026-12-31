import Foundation
import Testing
@testable import ProxyEngine

@MainActor
struct TrafficRemovalTests {
  private let store: TrafficStore = .init()
  private let base: Date = .init(timeIntervalSince1970: 1_764_000_000)

  @discardableResult
  private func capture(
    _ path: String,
    at offset: TimeInterval = 0,
    host: String = "api.example.com",
    body: String? = nil,
    clientAddress: String? = "127.0.0.1",
    method: String = "GET",
    in store: TrafficStore? = nil,
  ) -> HttpTransaction {
    let store = store ?? self.store
    let transaction = HttpTransaction(
      sequenceNumber: store.nextSequenceNumber,
      startTime: base.addingTimeInterval(offset),
      method: method,
      url: URL(string: "https://\(host)\(path)")!,
      host: host,
      requestHeaders: [],
      requestBody: body.map { Data($0.utf8) },
      requestSize: body?.utf8.count ?? 0,
      isHTTPS: true,
      clientAddress: clientAddress,
    )
    store.capture(transaction)
    return transaction
  }

  private func waitUntil(_ description: String, _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(30)
    while !condition() {
      guard ContinuousClock.now < deadline else {
        Issue.record("Timed out waiting for \(description)")
        return
      }
      try await Task.sleep(for: .milliseconds(5))
    }
  }

  private var paths: [String] {
    store.transactions.map(\.url.path)
  }

  private var numbers: [Int] {
    store.transactions.map(\.sequenceNumber)
  }

  @Test
  func `a cleared capture comes back in front of what was captured since`() {
    let old = (1 ... 3).map { capture("/old/\($0)", at: Double($0) * 5, body: "old \($0)") }
    old[1].highlightColor = .green
    let removal = UUID()
    let cleared = store.clear(removal: removal)
    #expect(cleared == TrafficRemovalResult(requests: 3, restorable: [removal]))
    #expect(store.transactions.isEmpty)
    #expect(store.isEmpty)
    #expect(store.transaction(byId: old[0].id) == nil)

    let new = [capture("/new/1", at: 30, host: "cdn.example.com"), capture("/new/2", at: 40)]
    #expect(numbers == [1, 2])

    #expect(store.restore(removal))
    #expect(store.transactions.map(\.id) == (old + new).map(\.id))
    #expect(numbers == [1, 2, 3, 4, 5])
    #expect(store.transactions[1].highlightColor == .green)
    #expect(store.transactions[1].requestBody == Data("old 2".utf8))
    #expect(!store.isEmpty)

    capture("/new/3", at: 50)
    #expect(numbers == [1, 2, 3, 4, 5, 6])
    #expect(store.transactions.allSatisfy { store.transaction(byId: $0.id) === $0 })
    #expect(store.hostCounts == ["api.example.com": 5, "cdn.example.com": 1])
    #expect(store.clientRoster == TrafficClientRoster(store.transactions))
  }

  @Test
  func `bringing requests back is a full reload for the list and for a mirror`() {
    capture("/a")
    let removal = UUID()
    store.clear(removal: removal)
    let listVersion = store.listVersion
    let updateVersion = store.updateVersion

    store.restore(removal)

    #expect(store.trafficListChanges(since: listVersion).requiresFullReload)
    #expect(store.mirrorChanges(since: updateVersion).isFullSnapshot)
  }

  @Test
  func `the capture is only brought back once`() {
    capture("/a")
    let removal = UUID()
    store.clear(removal: removal)
    #expect(store.restore(removal))
    let version = store.updateVersion

    #expect(!store.restore(removal))
    #expect(!store.restore(UUID()))
    #expect(store.updateVersion == version)
    #expect(paths == ["/a"])
  }

  @Test
  func `a second clear lets go of the first`() {
    capture("/secret")
    let first = UUID()
    store.clear(removal: first)
    capture("/new")

    let second = UUID()
    #expect(store.clear(removal: second) == TrafficRemovalResult(requests: 1, restorable: [second]))

    #expect(!store.restore(first))
    #expect(store.restore(second))
    #expect(paths == ["/new"])
  }

  @Test
  func `clearing an empty capture lets go of what was cleared before`() {
    weak var secret = capture("/secret", body: "token")
    #expect(secret != nil)
    let first = UUID()
    store.clear(removal: first)
    #expect(secret != nil)

    #expect(store.clear(removal: UUID()) == TrafficRemovalResult(requests: 0, restorable: []))

    #expect(!store.restore(first))
    #expect(secret == nil)
    #expect(store.removedExpiry == nil)
  }

  @Test
  func `clearing one page's requests lets go of what was removed before, even when it has none`() {
    let deleted = capture("/deleted")
    let device = capture("/device", clientAddress: "192.168.0.12")
    capture("/mac")
    let delete = UUID()
    store.delete([deleted.id], removal: delete)

    let clear = UUID()
    let cleared = store.clear([device.id], removal: clear)
    #expect(cleared == TrafficRemovalResult(requests: 1, restorable: [clear]))
    #expect(!store.restore(delete))
    #expect(paths == ["/mac"])
    #expect(store.nextSequenceNumber == 4)

    #expect(store.clear([], removal: UUID()) == TrafficRemovalResult(requests: 0, restorable: []))
    #expect(!store.restore(clear))
    #expect(paths == ["/mac"])
  }

  @Test
  func `connections Lens did not inspect are counted apart from requests`() {
    capture("/a")
    let tunnels = (1 ... 2).map { capture("", host: "\($0).example.com", method: "CONNECT") }
    let delete = UUID()
    let deleted = store.delete([tunnels[0].id], removal: delete)
    #expect(deleted == TrafficRemovalResult(requests: 0, connections: 1, restorable: [delete]))

    let clear = UUID()
    #expect(store.clear(removal: clear) == TrafficRemovalResult(requests: 1, connections: 1, restorable: [clear]))
  }

  @Test
  func `deleted requests come back to their places`() {
    let rows = (1 ... 6).map { capture("/\($0)", at: Double($0) * 5) }
    let removal = UUID()
    let deleted = store.delete([rows[1].id, rows[2].id, rows[5].id], removal: removal)
    #expect(deleted == TrafficRemovalResult(requests: 3, restorable: [removal]))
    #expect(paths == ["/1", "/4", "/5"])

    capture("/7", at: 60)
    #expect(numbers == [1, 4, 5, 7])

    #expect(store.restore(removal))
    #expect(paths == ["/1", "/2", "/3", "/4", "/5", "/6", "/7"])
    #expect(numbers == [1, 2, 3, 4, 5, 6, 7])
    #expect(store.hostCounts == ["api.example.com": 7])
    #expect(store.nextSequenceNumber == 8)
  }

  @Test
  func `deleting requests that are gone already keeps what can still come back`() {
    let row = capture("/a")
    let first = UUID()
    store.delete([row.id], removal: first)

    #expect(store.delete([row.id], removal: UUID()) == TrafficRemovalResult(requests: 0, restorable: [first]))
    #expect(store.restore(first))
  }

  @Test
  func `a clear and the deletes after it come back one by one, in any order`() {
    capture("/1")
    capture("/2")
    let clear = UUID()
    store.clear(removal: clear)
    let new = (3 ... 5).map { capture("/\($0)", at: 20) }
    let delete = UUID()
    #expect(store.delete([new[1].id], removal: delete).restorable == [clear, delete])
    capture("/6", at: 25)
    #expect(numbers == [1, 3, 4])

    #expect(store.restore(clear))
    #expect(paths == ["/1", "/2", "/3", "/5", "/6"])
    #expect(numbers == [1, 2, 3, 5, 6])

    #expect(store.restore(delete))
    #expect(paths == ["/1", "/2", "/3", "/4", "/5", "/6"])
    #expect(numbers == [1, 2, 3, 4, 5, 6])
    #expect(store.nextSequenceNumber == 7)
  }

  @Test
  func `a request sent again under its id while it was away is listed once`() {
    let row = capture("/repeat")
    let removal = UUID()
    store.clear(removal: removal)
    let again = HttpTransaction(
      id: row.id,
      sequenceNumber: store.nextSequenceNumber,
      startTime: base,
      method: "GET",
      url: row.url,
      host: row.host,
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    store.capture(again)

    store.restore(removal)

    #expect(store.transactions.map(\.id) == [row.id])
    #expect(store.transaction(byId: row.id) === again)
  }

  @Test
  func `requests with more bodies than the limit aren't kept, nor what was removed before them`() {
    store.removed.byteLimit = 10
    let small = capture("/small", body: "1234")
    let big = capture("/big", body: "12345678901")
    store.delete([small.id], removal: UUID())

    #expect(store.delete([big.id], removal: UUID()) == TrafficRemovalResult(requests: 1, restorable: []))
    #expect(store.removed.removals.isEmpty)
  }

  @Test
  func `the oldest removal goes when all of them take too much`() {
    store.removed.byteLimit = 10
    let rows = (1 ... 3).map { capture("/\($0)", body: "1234") }
    let removals = rows.map { _ in UUID() }
    #expect(store.delete([rows[0].id], removal: removals[0]).restorable == [removals[0]])
    #expect(store.delete([rows[1].id], removal: removals[1]).restorable == [removals[0], removals[1]])
    #expect(store.delete([rows[2].id], removal: removals[2]).restorable == [removals[1], removals[2]])
    #expect(!store.restore(removals[0]))
  }

  @Test
  func `WebSocket messages and modified responses count toward the limit`() {
    store.removed.byteLimit = 10
    let socket = capture("/socket")
    socket.webSocketMessages = [WebSocketMessage(direction: .sent, opcode: .text, payload: Data(count: 11))]
    #expect(store.delete([socket.id], removal: UUID()).restorable.isEmpty)

    let rewritten = capture("/rewritten")
    rewritten.modifiedResponse = ModifiedResponse(statusCode: 200, statusMessage: "", headers: [], body: Data(count: 11))
    #expect(store.delete([rewritten.id], removal: UUID()).restorable.isEmpty)
  }

  @Test
  func `what was removed is let go when its time is up`() async throws {
    weak var secret = capture("/secret")
    store.removed.lifetime = .milliseconds(1)
    let removal = UUID()
    store.clear(removal: removal)

    try await waitUntil("the removal to expire") { store.removed.removals.isEmpty }
    #expect(secret == nil)
    #expect(!store.restore(removal))
  }

  @Test
  func `a removal whose time is up isn't brought back, even before the timer fires`() {
    capture("/a")
    store.removed.lifetime = .zero
    let removal = UUID()
    store.clear(removal: removal)
    #expect(!store.restore(removal))
  }

  @Test
  func `when the app leaves, nothing can come back`() {
    weak var secret = capture("/secret")
    let removal = UUID()
    store.clear(removal: removal)

    store.forgetRemoved()

    #expect(secret == nil)
    #expect(store.removedExpiry == nil)
    #expect(!store.restore(removal))
  }

  @Test
  func `a deleted request's body isn't kept by the duplicate detector`() {
    let row = capture("/a", body: "secret")
    let removal = UUID()
    store.delete([row.id], removal: removal)
    store.forgetRemoved()

    var asked = 0
    let again = HttpTransaction(
      sequenceNumber: 9,
      startTime: base.addingTimeInterval(1),
      method: "GET",
      url: row.url,
      host: row.host,
      requestHeaders: [],
      requestBody: Data("secret".utf8),
      requestSize: 6,
      isHTTPS: true,
      clientAddress: "127.0.0.1",
    )
    var detector = store.duplicateDetector
    let original = detector.duplicate(of: again) { _ in
      asked += 1
      return nil
    }
    #expect(original == nil)
    #expect(asked == 0)
  }

  @Test
  func `a response that arrives while its request is away is there when it comes back`() async throws {
    let observer = QuietObserver()
    store.recordingObserver = observer
    var counted = [TrafficUsage]()
    let row = capture("/slow")
    store.usageObserver = { counted.append($0) }
    observer.events = 0
    let removal = UUID()
    store.clear(removal: removal)
    let version = store.updateVersion

    store.recordResponse(
      transactionId: row.id,
      statusCode: 201,
      statusMessage: "Created",
      headers: [("Content-Type", "application/json")],
      body: Data("{}".utf8),
    )
    store.recordModifiedResponse(
      transactionID: row.id,
      modified: ModifiedResponse(statusCode: 500, statusMessage: "", headers: [], body: Data("changed".utf8)),
    )
    store.recordAppliedRule(
      transactionID: row.id,
      rule: AppliedRule(ruleID: UUID(), ruleName: "Rewrite", kind: .rewrite, phase: .response),
    )
    try await waitUntil("the late events") { row.appliedRules.count == 1 }

    #expect(store.updateVersion == version)
    #expect(observer.events == 0)
    #expect(counted.isEmpty)
    #expect(store.transactions.isEmpty)

    store.restore(removal)
    let restored = try #require(store.transaction(byId: row.id))
    #expect(restored.statusCode == 201)
    #expect(restored.connectionState == .completed)
    #expect(restored.completionTime != nil)
    #expect(restored.responseBody == Data("{}".utf8))
    #expect(restored.modifiedResponse?.statusCode == 500)
    #expect(restored.appliedRules.map(\.ruleName) == ["Rewrite"])
  }

  @Test
  func `a request that failed while it was away comes back failed`() async throws {
    let row = capture("/slow")
    let removal = UUID()
    store.delete([row.id], removal: removal)

    store.recordFailure(transactionId: row.id)
    try await waitUntil("the failure") { row.connectionState == .failed }

    store.restore(removal)
    #expect(store.transaction(byId: row.id)?.connectionState == .failed)
    #expect(store.transaction(byId: row.id)?.completionTime != nil)
  }

  @Test
  func `a WebSocket that went on while it was away comes back with its messages`() async throws {
    let row = capture("/socket")
    let removal = UUID()
    store.clear(removal: removal)

    store.recordWebSocketUpgrade(transactionId: row.id)
    for text in ["one", "two"] {
      let message = WebSocketMessage(direction: .received, opcode: .text, payload: Data(text.utf8))
      store.recordWebSocketMessage(transactionId: row.id, message: message)
    }
    try await waitUntil("the messages") { row.webSocketMessages.count == 2 }

    store.restore(removal)
    let restored = try #require(store.transaction(byId: row.id))
    #expect(restored.isWebSocket)
    #expect(restored.connectionState == .webSocket)
    #expect(restored.webSocketMessageCount == 2)
    #expect(restored.webSocketMessages.map(\.payload) == [Data("one".utf8), Data("two".utf8)])
  }

  @Test
  func `late bodies count toward the limit`() async throws {
    store.removed.byteLimit = 10
    let answered = capture("/answered")
    let socket = capture("/socket")
    let removal = UUID()
    #expect(store.clear(removal: removal).restorable == [removal])

    let response = Data("123456".utf8)
    store.recordResponse(transactionId: answered.id, statusCode: 200, statusMessage: "", headers: [], body: response)
    try await waitUntil("the response") { answered.responseBody == response }
    #expect(store.removed.removals.map(\.id) == [removal])

    let message = WebSocketMessage(direction: .received, opcode: .text, payload: Data("12345".utf8))
    store.recordWebSocketMessage(transactionId: socket.id, message: message)
    try await waitUntil("the removal to go") { store.removed.removals.isEmpty }
    #expect(!store.restore(removal))
  }

  @Test
  func `an answer for a request that was let go is dropped`() async throws {
    let row = capture("/slow")
    store.clear(removal: UUID())
    store.forgetRemoved()

    store.recordResponse(transactionId: row.id, statusCode: 200, statusMessage: "", headers: [], body: nil)
    let marker = UUID()
    store.recordNewRequest(
      id: marker,
      method: "GET",
      url: row.url,
      host: row.host,
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: base,
    )
    try await waitUntil("the next request") { store.transaction(byId: marker) != nil }
    #expect(row.statusCode == nil)
    #expect(store.transactions.map(\.id) == [marker])
  }

  @Test
  func `a call that repeats a cleared one is marked once that one is back`() {
    let first = capture("/orders", at: 0)
    let removal = UUID()
    store.clear(removal: removal)
    let second = capture("/orders", at: 1)
    #expect(second.duplicateOf == nil)

    store.restore(removal)
    #expect(second.duplicateOf == first.id)
    #expect(capture("/orders", at: 1.5).duplicateOf == first.id)
  }

  @Test
  func `a retry of a cleared call that failed isn't marked, but a call made before it failed is`() {
    let failed = capture("/orders", at: 0)
    failed.connectionState = .failed
    failed.completionTime = base.addingTimeInterval(1)
    let removal = UUID()
    store.clear(removal: removal)
    let whileWaiting = capture("/orders", at: 0.5)
    let retry = capture("/orders", at: 1.5)

    store.restore(removal)
    #expect(whileWaiting.duplicateOf == failed.id)
    #expect(retry.duplicateOf == failed.id)

    let alone = TrafficStore()
    let first = capture("/orders", at: 0, in: alone)
    first.statusCode = 503
    first.completionTime = base.addingTimeInterval(1)
    alone.clear(removal: removal)
    let second = capture("/orders", at: 1.5, in: alone)
    alone.restore(removal)
    #expect(second.duplicateOf == nil)
  }

  @Test
  func `an N+1 that began before the clear is marked whole once it is back`() {
    let before = (1 ... 3).map { capture("/users/\($0)", at: Double($0) * 0.1) }
    let removal = UUID()
    store.clear(removal: removal)
    let after = (4 ... 6).map { capture("/users/\($0)", at: Double($0) * 0.1) }
    #expect(after.allSatisfy { $0.nPlusOneGroup == nil })

    store.restore(removal)
    let group = before[0].id
    #expect((before + after).allSatisfy { $0.nPlusOneGroup == group })
    #expect(store.nPlusOneCalls(in: group).map(\.id) == (before + after).map(\.id))

    #expect(capture("/users/7", at: 0.7).nPlusOneGroup == group)
    #expect(store.nPlusOneCalls(in: group).count == 7)
  }

  @Test
  func `a WebSocket among the calls made since gets no mark`() {
    capture("/orders", at: 0)
    let removal = UUID()
    store.clear(removal: removal)
    let socket = capture("/orders", at: 0.5)
    socket.isWebSocket = true

    store.restore(removal)
    #expect(socket.duplicateOf == nil)
    #expect(socket.nPlusOneGroup == nil)
  }

  @Test(arguments: 0 ..< 40)
  func `an undone removal leaves no trace`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let untouched = TrafficStore()
    var pairs = [(plain: HttpTransaction, removable: HttpTransaction)]()
    var removals = [UUID]()
    var now = 0.0

    for _ in 0 ..< 120 {
      now += Double.random(in: 0 ... 0.6, using: &random)
      switch Int.random(in: 0 ..< 20, using: &random) {
      case 0:
        guard removals.isEmpty else { break }
        removals = store.clear(removal: UUID()).restorable

      case 1 ... 2:
        let ids = store.transactions.filter { _ in Bool.random(using: &random) }.map(\.id)
        let removal = UUID()
        removals = store.delete(Set(ids), removal: removal).restorable

      case 3 ... 5:
        if let removal = removals.popLast() {
          #expect(store.restore(removal))
        }

      case 6 ... 11:
        guard let pair = pairs.filter({ $0.plain.completionTime == nil }).randomElement(using: &random) else { break }
        let status = [200, 200, 404, 503].randomElement(using: &random)!
        let fails = Int.random(in: 0 ..< 5, using: &random) == 0
        let time = base.addingTimeInterval(now)
        for call in [pair.plain, pair.removable] {
          call.completionTime = time
          call.connectionState = fails ? .failed : .completed
          call.statusCode = fails ? nil : status
        }

      default:
        let path = Bool.random(using: &random)
          ? "/orders"
          : "/users/\(Int.random(in: 1 ... 12, using: &random))"
        let host = ["api.example.com", "cdn.example.com"].randomElement(using: &random)!
        let plain = capture(path, at: now, host: host, in: untouched)
        pairs.append((plain, capture(path, at: now, host: host)))
      }
    }
    while let removal = removals.popLast() {
      #expect(store.restore(removal))
    }

    let places = Dictionary(uniqueKeysWithValues: pairs.enumerated().flatMap { index, pair in
      [(pair.plain.id, index), (pair.removable.id, index)]
    })
    func summary(of store: TrafficStore) -> [[Int?]] {
      store.transactions.map { row in
        [
          places[row.id],
          row.sequenceNumber,
          row.duplicateOf.flatMap { places[$0] },
          row.nPlusOneGroup.flatMap { places[$0] },
        ]
      }
    }
    #expect(summary(of: store) == summary(of: untouched))
    #expect(store.nextSequenceNumber == untouched.nextSequenceNumber)
    #expect(store.hostCounts == untouched.hostCounts)
    #expect(store.clientRoster == untouched.clientRoster)
    #expect(store.transactions.count == pairs.count)
  }

  @Test
  func `a mirror follows a clear, new requests and the way back, and its rows stay the same objects`() throws {
    let mirror = TrafficStore()
    var version = -1
    func sync() {
      let batch = store.mirrorChanges(since: version)
      mirror.apply(batch)
      version = batch.version
    }
    let old = [capture("/1"), capture("/2")]
    sync()
    let removal = UUID()
    store.clear(removal: removal)
    let new = capture("/3")
    sync()
    let row = try #require(mirror.transaction(byId: new.id))
    #expect(row.sequenceNumber == 1)

    store.restore(removal)
    sync()
    #expect(mirror.transactions.map(\.id) == [old[0].id, old[1].id, new.id])
    #expect(mirror.transactions.map(\.sequenceNumber) == [1, 2, 3])
    #expect(mirror.transaction(byId: new.id) === row)
    #expect(row.sequenceNumber == 3)

    let next = capture("/4")
    sync()
    #expect(mirror.transactions.last?.id == next.id)
    #expect(mirror.transactions.last?.sequenceNumber == 4)
  }

  @Test
  func `bodies that come ahead of what Undo brought back leave their row its number`() async throws {
    let mirror = TrafficStore()
    capture("/1")
    let removal = UUID()
    store.clear(removal: removal)
    let new = capture("/2")
    capture("/3")
    let batch = store.mirrorChanges(since: -1)
    mirror.apply(batch)

    store.restore(removal)
    store.recordResponse(transactionId: new.id, statusCode: 200, statusMessage: "OK", headers: [], body: Data("late".utf8))
    try await waitUntil("the response") { new.statusCode == 200 }
    let late = try #require(store.bodies(for: new.id))
    #expect(mirror.attachBodies(late, to: new.id))
    #expect(mirror.transaction(byId: new.id)?.statusCode == 200)
    #expect(mirror.transactions.map(\.sequenceNumber) == [1, 2])

    mirror.apply(store.mirrorChanges(since: batch.version))
    #expect(mirror.transactions.map(\.sequenceNumber) == [1, 2, 3])
    #expect(mirror.transactions.map(\.id) == store.transactions.map(\.id))
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_LIST_BENCHMARK"] == "1"))
  func `benchmark clearing and bringing back`() {
    for count in [1000, 10000] {
      let store = TrafficStore()
      for index in 0 ..< count {
        capture("/list\(index / 20)/items/\(index)", at: Double(index) * 0.1, body: "body", in: store)
      }
      let clock = ContinuousClock()
      let removal = UUID()
      let clear = clock.measure { store.clear(removal: removal) }
      for index in 0 ..< count {
        capture("/list\(index / 20)/items/\(index)", at: Double(count + index) * 0.1, body: "body", in: store)
      }
      let restore = clock.measure { #expect(store.restore(removal)) }
      let half = Set(store.transactions.enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element.id))
      let deletion = UUID()
      let delete = clock.measure { store.delete(half, removal: deletion) }
      let undelete = clock.measure { #expect(store.restore(deletion)) }
      // swiftlint:disable:next no_direct_standard_out_logs
      print("TRAFFIC_REMOVAL_BENCHMARK rows=\(count) clear=\(clear) restore=\(restore) delete=\(delete) undelete=\(undelete)")
    }
    let store = TrafficStore()
    for index in 0 ..< 10000 {
      capture("/items/\(index)", at: Double(index) * 0.1, body: "body", in: store)
    }
    let deletion = UUID()
    let clock = ContinuousClock()
    let delete = clock.measure { store.delete(Set(store.transactions.map(\.id)), removal: deletion) }
    let undelete = clock.measure { #expect(store.restore(deletion)) }
    // swiftlint:disable:next no_direct_standard_out_logs
    print("TRAFFIC_REMOVAL_BENCHMARK one run of 10000 delete=\(delete) undelete=\(undelete)")
  }
}

@MainActor
private final class QuietObserver: TrafficRecordingObserver {
  var events = 0

  func trafficStore(_: TrafficStore, didRecordRequest _: HttpTransaction) {
    events += 1
  }

  func trafficStore(_: TrafficStore, didUpdateResponse _: HttpTransaction) {
    events += 1
  }

  func trafficStore(_: TrafficStore, didFail _: HttpTransaction) {
    events += 1
  }

  func trafficStore(_: TrafficStore, didUpgradeWebSocket _: HttpTransaction) {
    events += 1
  }

  func trafficStore(
    _: TrafficStore,
    didAppendWebSocketMessage _: WebSocketMessage,
    sortOrder _: Int,
    to _: HttpTransaction,
  ) {
    events += 1
  }

  func trafficStore(_: TrafficStore, didApplyRule _: AppliedRule, toTransactionID _: UUID) {
    events += 1
  }

  func trafficStore(_: TrafficStore, didRecordModifiedResponse _: HttpTransaction) {
    events += 1
  }
}

private struct SeededGenerator: RandomNumberGenerator {
  private var state: UInt64

  init(seed: UInt64) {
    state = seed
  }

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var value = state
    value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
    value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
    return value ^ (value >> 31)
  }
}
