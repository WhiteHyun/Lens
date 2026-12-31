import Foundation
import LensDatabase
import LensFoundation
import LensMCPProtocol
import LensMCPServer
import LensPersistence
import ProxyEngine
import SQLiteData
import Testing
import WorkspaceStoreClient
@testable import LensCoreKit

@MainActor
struct CoreTrafficVariablesTests {
  private let path = NSTemporaryDirectory() + "vars-\(UUID().uuidString.prefix(8)).sock"
  private let database: any DatabaseWriter
  private let source: TrafficVariableSource = .init(
    id: UUID(),
    variable: "token",
    host: "api.acme.test",
    kind: .requestHeader,
    expression: "Authorization",
    scheme: "Bearer",
  )

  init() throws {
    database = try LensDatabase.makeTemporary()
    PersistenceManager(database: database).ensureDefaultSpace()
  }

  private func saveSource(_ value: String = "old", inSpace space: UUID = Space.defaultID) async throws {
    try await database.write { [source] db in
      _ = try WorkspaceWrites.apply(
        .saveTrafficVariable(TrafficVariableSave(
          spaceID: space,
          name: "token",
          value: value,
          host: source.host,
          source: source,
          referenceTime: 100,
          newID: UUID(),
        )),
        db: db,
      )
    }
  }

  private func makeHost(
    writer: (@MainActor () -> (any DatabaseWriter)?)?,
    writes: (@MainActor () async -> PersistenceManager?)? = nil,
  ) throws -> CoreHost {
    let host = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      writes: writes,
      variableWrites: writer,
    )
    try host.start()
    return host
  }

  @discardableResult
  private func capture(_ token: String, in host: CoreHost, host name: String = "api.acme.test") async throws -> UUID {
    let id = UUID()
    let store = host.coordinator.trafficStore
    try store.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://\(name)/v1/me")),
      host: name,
      headers: [("Authorization", "Bearer \(token)")],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    try await wait { store.transaction(byId: id) != nil }
    store.recordResponse(transactionId: id, statusCode: 200, statusMessage: "OK", headers: [], body: Data())
    try await wait { store.transaction(byId: id)?.completionTime != nil }
    return id
  }

  private func token(inSpace space: UUID = Space.defaultID) async throws -> String? {
    try await database.read { db in
      try RequestVariableStore.values(inSpace: space, environment: nil, db: db)["token"]
    }
  }

  private func wait(_ condition: @MainActor () async throws -> Bool) async throws {
    for _ in 0 ..< 2000 {
      if try await condition() {
        return
      }
      try await Task.sleep(for: .milliseconds(5))
    }
  }

  private func settle(_ host: CoreHost) async throws {
    try await Task.sleep(for: .milliseconds(250))
    await host.variableUpdatesIdle()
  }

  @Test
  func `with no app attached the core writes the value traffic carries`() async throws {
    try await saveSource()
    let host = try makeHost(writer: { [database] in database })
    defer { host.stop() }

    try await capture("fresh", in: host)

    try await wait { try await token() == "fresh" }
    #expect(try await token() == "fresh")
    let variable = try await database.read { db in
      try RequestVariableStore.variables(inSpace: Space.defaultID, environment: nil, db: db).first
    }
    #expect(variable?.sourceHost == "api.acme.test")
    #expect(host.activity.entries.isEmpty)
  }

  @Test
  func `the rules are the app's: another host's traffic and a source that is off change nothing`() async throws {
    try await saveSource()
    let host = try makeHost(writer: { [database] in database })
    defer { host.stop() }

    try await capture("elsewhere", in: host, host: "other.acme.test")
    try await settle(host)
    #expect(try await token() == "old")

    try await database.write { [source] db in
      _ = try WorkspaceWrites.apply(.setTrafficSourceOn(id: source.id, isOn: false), db: db)
    }
    try await settle(host)
    try await capture("ignored", in: host)
    try await settle(host)
    #expect(try await token() == "old")
  }

  @Test
  func `it doesn't wait for the stores agents write through, which a shared Space or a core that can't sync leaves closed`(
  ) async throws {
    try await saveSource()
    let host = try makeHost(writer: { [database] in database }, writes: { nil })
    defer { host.stop() }

    try await capture("fresh", in: host)

    try await wait { try await token() == "fresh" }
    #expect(try await token() == "fresh")
  }

  @Test
  func `a core that may not write the database updates nothing`() async throws {
    try await saveSource()
    var asked = 0
    let host = try makeHost(writer: {
      asked += 1
      return nil
    })
    defer { host.stop() }

    try await capture("fresh", in: host)
    try await settle(host)

    #expect(try await token() == "old")
    #expect(asked > 0)

    host.stop()
    let plain = try makeHost(writer: nil)
    defer { plain.stop() }
    try await capture("fresh", in: plain)
    try await settle(plain)
    #expect(try await token() == "old")
  }

  @Test
  func `the connection for writes isn't opened for a Space without a source that is on`() async throws {
    var asked = 0
    let host = try makeHost(writer: { [database] in
      asked += 1
      return database
    })
    defer { host.stop() }

    try await capture("fresh", in: host)
    try await settle(host)

    #expect(asked == 0)
  }

  @Test
  func `while an app is attached the core leaves the updating to it, and takes over when it goes`() async throws {
    try await saveSource()
    let host = try makeHost(writer: { [database] in database })
    defer { host.stop() }
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    try await wait { host.coordinator.isAttended }
    #expect(host.coordinator.isAttended)

    try await capture("while-attached", in: host)
    try await settle(host)
    #expect(try await token() == "old")

    remote.disconnect()
    try await wait { !host.coordinator.isAttended }

    try await wait { try await token() == "while-attached" }
    #expect(try await token() == "while-attached")

    try await capture("after", in: host)
    try await wait { try await token() == "after" }
    #expect(try await token() == "after")
  }

  @Test
  func `a core that was stopped doesn't take the updating back when its app's session ends`() async throws {
    try await saveSource()
    let host = try makeHost(writer: { [database] in database })
    let remote = try await RemoteCoreClient.connect(socketPath: path, appVersion: "test")
    try await wait { host.coordinator.isAttended }
    try await capture("while-attached", in: host)

    host.stop()
    remote.disconnect()
    try await settle(host)

    #expect(try await token() == "old")
  }

  @Test
  func `the capture held when the core starts is swept for the latest value`() async throws {
    try await saveSource()
    let host = try makeHost(writer: nil)
    try await capture("first", in: host)
    try await capture("second", in: host)
    host.stop()

    let updating = CoreHost(
      socketPath: path,
      databasePath: database.path,
      appVersion: "test",
      appSignature: PeerSignature(requirement: "always"),
      variableWrites: { [database] in database },
      coordinator: host.coordinator,
    )
    try updating.start()
    defer { updating.stop() }

    try await wait { try await token() == "second" }
    #expect(try await token() == "second")
  }

  @Test
  func `an update changes the value's row and leaves the source's row, which syncs, as it was`() async throws {
    try await saveSource()
    let before = try await database.read { db in try RequestVariableSourceRecord.fetchAll(db) }

    try await database.write { [source] db in
      _ = try WorkspaceWrites.apply(
        .updateVariableFromTraffic(TrafficVariableUpdateWrite(
          sourceID: source.id,
          value: "fresh",
          completedAt: 200,
          newID: UUID(),
        )),
        db: db,
      )
    }

    #expect(try await token() == "fresh")
    #expect(try await database.read { db in try RequestVariableSourceRecord.fetchAll(db) } == before)
    #expect(before.count == 1)
  }

  @Test
  func `a value a response saved later isn't put back by a transaction that ended before it`() async throws {
    try await saveSource()
    let host = try makeHost(writer: { [database] in database })
    defer { host.stop() }
    let early = try await capture("from-traffic", in: host)
    try await wait { try await token() == "from-traffic" }
    let ended = try #require(host.coordinator.trafficStore.transaction(byId: early)?.completionTime)

    let stored = try #require(try await database.read { db in
      try RequestVariableStore.variables(inSpace: Space.defaultID, environment: nil, db: db).first
    })
    try await database.write { db in
      _ = try WorkspaceWrites.apply(
        .setRequestVariable(RequestVariableWrite(
          id: stored.id,
          spaceID: Space.defaultID,
          name: "token",
          value: "from-response",
          isSecret: true,
          updatedAt: ended.timeIntervalSinceReferenceDate + 60,
        )),
        db: db,
      )
    }
    try await database.write { [source] db in
      _ = try WorkspaceWrites.apply(.setTrafficSourceOn(id: source.id, isOn: false), db: db)
      _ = try WorkspaceWrites.apply(.setTrafficSourceOn(id: source.id, isOn: true), db: db)
    }
    try await settle(host)

    #expect(try await token() == "from-response")
  }
}
