import Combine
import Foundation
import LensDatabase
import SQLiteData
import Synchronization
import Testing

@Suite(.timeLimit(.minutes(1)))
struct LatestValuesTests {
  @Test
  func `a loop that was busy goes on with the last of the changes`() async throws {
    let database = try LensDatabase.makeTemporary()
    let runs = Fetch(wrappedValue: [], RunNames(), database: database)
    try await runs.load()
    var values = runs.latestValues.makeAsyncIterator()
    #expect(await values.next(isolation: #isolation) == [])

    for (count, name) in zip(1..., ["One", "Three", "Two"]) {
      try await database.write { db in
        try CaptureRunRecord.insert { CaptureRunRecord(name: name) }.execute(db)
      }
      try await Self.wait { runs.wrappedValue.count == count }
    }
    #expect(await values.next(isolation: #isolation) == ["One", "Three", "Two"])
  }

  @Test
  func `a loop that waits gets each change once`() async throws {
    let database = try LensDatabase.makeTemporary()
    let runs = Fetch(wrappedValue: [], RunNames(), database: database)
    try await runs.load()
    var values = runs.latestValues.makeAsyncIterator()
    #expect(await values.next(isolation: #isolation) == [])
    let arrived = Mutex<[[String]]>([])
    let arrivals = runs.publisher.sink { value in arrived.withLock { $0.append(value) } }
    defer { arrivals.cancel() }

    var run = CaptureRunRecord(name: "One")
    try await database.write { [run] db in try CaptureRunRecord.insert { run }.execute(db) }
    #expect(await values.next(isolation: #isolation) == ["One"])
    try await database.write { [run] db in try CaptureRunRecord.upsert { run }.execute(db) }
    try await Self.wait { arrived.withLock { $0.count { $0 == ["One"] } } == 2 }
    run.name = "Two"
    async let second: Void = database.write { [run] db in try CaptureRunRecord.upsert { run }.execute(db) }
    #expect(await values.next(isolation: #isolation) == ["Two"])
    try await second
  }

  private static func wait(until isDone: () -> Bool) async throws {
    for _ in 0 ..< 500 where !isDone() {
      try await Task.sleep(for: .milliseconds(4))
    }
    try #require(isDone())
  }
}

private struct RunNames: FetchKeyRequest {
  func fetch(_ db: Database) throws -> [String] {
    try CaptureRunRecord.order { $0.name }.fetchAll(db).map(\.name)
  }
}
