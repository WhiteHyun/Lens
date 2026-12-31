import CloudKit
import Dependencies
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import SQLiteData
import StructuredQueries
import SyncClient
import Synchronization
import Testing
@testable import LensSync

@MainActor
struct RemoteChangeTests {
  private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0 ..< 400 where !condition() {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  private func makeUserDefaults() -> UserDefaults {
    let suiteName = "Lens.RemoteChangeTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    return defaults
  }

  private func makeSyncEngine(database: any DatabaseWriter, delegate: any SyncEngineDelegate) throws -> SyncEngine {
    try withDependencies {
      $0.context = .test
    } operation: {
      try PersonalSyncEngine.make(database: database, delegate: delegate)
    }
  }

  private nonisolated static func applyServerRecord(to database: any DatabaseWriter) async throws {
    try await database.write { db in
      let recordName = try #require(
        try #sql(
          """
          SELECT "recordName" FROM sqlitedata_icloud.sqlitedata_icloud_metadata
          WHERE "recordType" = \(bind: SpaceRecord.tableName)
          """,
          as: String.self,
        )
        .fetchOne(db)
      )
      let record = CKRecord(
        recordType: SpaceRecord.tableName,
        recordID: CKRecord.ID(
          recordName: recordName,
          zoneID: CKRecordZone.ID(
            zoneName: PersonalSyncEngine.defaultZoneName,
            ownerName: CKCurrentUserDefaultName,
          ),
        ),
      )
      let coder = NSKeyedArchiver(requiringSecureCoding: true)
      record.encodeSystemFields(with: coder)
      coder.encode(UUID().uuidString, forKey: "lens.test.tag")
      coder.finishEncoding()
      try #sql("""
        UPDATE sqlitedata_icloud.sqlitedata_icloud_metadata
        SET "lastKnownServerRecord" = \(bind: coder.encodedData)
        WHERE "recordName" = \(bind: recordName)
        """)
      .execute(db)
    }
  }

  @Test
  func `a quiet fetch that brings nothing leaves the app alone`() async throws {
    let database = try LensDatabase.makeTemporary()
    PersistenceManager(database: database).ensureDefaultSpace()
    var fetches = 0
    var sends = 0
    let syncedAt = Date(timeIntervalSince1970: 1_700_000_000)
    let later = Date(timeIntervalSince1970: 1_700_000_100)
    let clock = Mutex(syncedAt)
    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      now: { clock.withLock { $0 } },
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in },
      fetchChanges: { _ in fetches += 1 },
      sendChanges: { _ in sends += 1 },
    )
    let syncEngine = try makeSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    var runs = [String]()
    manager.configureCallbacks(
      onWillSynchronize: { runs.append("will") },
      onDidSynchronize: { runs.append("did") },
    )
    await manager.setEnabled(true)
    #expect(manager.isRunning)
    runs = []
    fetches = 0
    sends = 0
    clock.withLock { $0 = later }

    #expect(await !manager.fetchRemoteChanges())
    #expect(fetches == 1)
    #expect(sends == 0)
    #expect(runs.isEmpty)
    #expect(!manager.isSynchronizing)
    #expect(manager.lastSyncActivityDate == syncedAt)
    #expect(manager.lastError == nil)
  }

  @Test
  func `a quiet fetch that brings rows has the app read again`() async throws {
    let database = try LensDatabase.makeTemporary()
    PersistenceManager(database: database).ensureDefaultSpace()
    var arrives = false
    let later = Date(timeIntervalSince1970: 1_700_000_100)
    let clock = Mutex(Date(timeIntervalSince1970: 1_700_000_000))
    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      now: { clock.withLock { $0 } },
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in },
      fetchChanges: { _ in
        guard arrives else { return }
        arrives = false
        try await Self.applyServerRecord(to: database)
      },
      sendChanges: { _ in },
    )
    let syncEngine = try makeSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    var runs = [String]()
    manager.configureCallbacks(
      onWillSynchronize: { runs.append("will") },
      onDidSynchronize: { runs.append("did") },
    )
    await manager.setEnabled(true)
    runs = []
    clock.withLock { $0 = later }

    arrives = true
    #expect(await manager.fetchRemoteChanges())
    #expect(runs == ["did"])
    #expect(manager.lastSyncActivityDate == later)

    #expect(await !manager.fetchRemoteChanges())
    #expect(runs == ["did"])
  }

  @Test
  func `a failed quiet fetch isn't reported`() async throws {
    struct Offline: Error {
    }
    let database = try LensDatabase.makeTemporary()
    PersistenceManager(database: database).ensureDefaultSpace()
    var isOffline = false
    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in },
      fetchChanges: { _ in
        if isOffline {
          throw Offline()
        }
      },
      sendChanges: { _ in },
    )
    let syncEngine = try makeSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    var reads = 0
    manager.configureCallbacks(onWillSynchronize: {
    }, onDidSynchronize: { reads += 1 })
    await manager.setEnabled(true)
    reads = 0
    isOffline = true

    #expect(await !manager.fetchRemoteChanges())
    #expect(reads == 0)
    #expect(manager.lastError == nil)
  }

  @Test
  func `nothing is fetched while sync is off`() async throws {
    let database = try LensDatabase.makeTemporary()
    PersistenceManager(database: database).ensureDefaultSpace()
    var fetches = 0
    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in },
      fetchChanges: { _ in fetches += 1 },
    )
    let syncEngine = try makeSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)

    #expect(await !manager.fetchRemoteChanges())
    #expect(fetches == 0)
  }

  @Test
  func `a manager that follows the core asks the core, and reads again only when rows arrived`() async {
    let manager = PersonalSyncManager(userDefaults: makeUserDefaults(), accountStatusProvider: { .noAccount })
    manager.attach(syncEngine: nil)
    var runs = [String]()
    manager.configureCallbacks(
      onWillSynchronize: { runs.append("will") },
      onDidSynchronize: { runs.append("did") },
    )
    var databaseChanges = 0
    let arrives = Mutex(false)
    let (states, _) = AsyncStream.makeStream(of: SpacesSync.self)
    let core = SyncClient(
      states: { states },
      setEnabled: { $0 },
      syncNow: { true },
      fetchRemoteChanges: { arrives.withLock { $0 } },
      refreshAccountStatus: {
      },
      refreshSharing: { false },
      dismissAccountChange: {
      },
      dismissError: {
      },
    )
    await manager.follow(core) { databaseChanges += 1 }

    #expect(await !manager.fetchRemoteChanges())
    #expect(runs.isEmpty)
    #expect(databaseChanges == 0)

    arrives.withLock { $0 = true }
    #expect(await manager.fetchRemoteChanges())
    #expect(runs == ["did"])
    #expect(databaseChanges == 1)
  }

  @Test
  func `the probe tells a server record from a local edit`() async throws {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let manager = PersonalSyncManager(
      userDefaults: makeUserDefaults(),
      accountStatusProvider: { .available },
      synchronizeChanges: { _ in },
      fetchChanges: { _ in },
      sendChanges: { _ in },
    )
    let syncEngine = try makeSyncEngine(database: database, delegate: manager)
    manager.attach(syncEngine: syncEngine, database: database)
    await manager.setEnabled(true)

    let start = try await RemoteChangeProbe.read(database)
    #expect(try await RemoteChangeProbe.read(database, since: start) == start)

    try persistence.persistMutedHosts(["example.com"], forSpace: Space.defaultID)
    let edited = try await RemoteChangeProbe.read(database, since: start)
    #expect(edited != start)
    #expect(!edited.differs(from: start))

    try await Self.applyServerRecord(to: database)
    let fetched = try await RemoteChangeProbe.read(database, since: edited)
    #expect(fetched.differs(from: edited))
  }

  private final class Sleeper: Sendable {
    private struct State {
      var asked: [Duration] = []
      var waiting: [Int: CheckedContinuation<Void, any Error>] = [:]
    }

    private let state: Mutex = .init(State())

    var asked: [Duration] {
      state.withLock { $0.asked }
    }

    func sleep(_ duration: Duration) async throws {
      let id = state.withLock { state in
        state.asked.append(duration)
        return state.asked.count
      }
      try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          let isCancelled = state.withLock { state in
            guard !Task.isCancelled else { return true }
            state.waiting[id] = continuation
            return false
          }
          if isCancelled {
            continuation.resume(throwing: CancellationError())
          }
        }
      } onCancel: {
        state.withLock { $0.waiting.removeValue(forKey: id) }?.resume(throwing: CancellationError())
      }
    }

    func wake() {
      let waiting = state.withLock { state in
        defer { state.waiting.removeAll() }
        return Array(state.waiting.values)
      }
      for continuation in waiting {
        continuation.resume()
      }
    }
  }

  @Test
  func `the watch fetches at the interval the app gives, and not while there is nothing to watch`() async {
    let sleeper = Sleeper()
    var interval: Duration? = .seconds(10)
    var fetches = 0
    let watch = RemoteChangeWatch(
      interval: { interval },
      fetch: { fetches += 1 },
      sleep: { try await sleeper.sleep($0) },
    )
    defer { watch.stop() }

    watch.restart(fetchingNow: false)
    await waitUntil { sleeper.asked.count == 1 }
    #expect(sleeper.asked == [.seconds(10)])
    #expect(fetches == 0)

    sleeper.wake()
    await waitUntil { sleeper.asked.count == 2 }
    #expect(fetches == 1)

    interval = nil
    sleeper.wake()
    await waitUntil { sleeper.asked.count == 3 }
    #expect(fetches == 1)
    #expect(sleeper.asked.last == RemoteChangeWatch.frontInterval)

    interval = RemoteChangeWatch.backInterval
    sleeper.wake()
    await waitUntil { sleeper.asked.count == 4 }
    #expect(fetches == 2)
    #expect(sleeper.asked.last == RemoteChangeWatch.backInterval)
  }

  @Test
  func `restarting the watch can fetch at once, whatever is on screen`() async {
    let sleeper = Sleeper()
    var fetches = 0
    let watch = RemoteChangeWatch(
      interval: { nil },
      fetch: { fetches += 1 },
      sleep: { try await sleeper.sleep($0) },
    )
    defer { watch.stop() }

    watch.restart(fetchingNow: false)
    await waitUntil { sleeper.asked.count == 1 }
    #expect(fetches == 0)

    watch.restart(fetchingNow: true)
    await waitUntil { sleeper.asked.count == 2 }
    #expect(fetches == 1)

    watch.stop()
    sleeper.wake()
    try? await Task.sleep(for: .milliseconds(50))
    #expect(sleeper.asked.count == 2)
    #expect(fetches == 1)
  }
}
