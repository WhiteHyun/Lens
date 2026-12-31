import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import Testing
import WorkspaceStoreClient

@MainActor
struct TrafficVariableUpdaterTests {
  @MainActor
  private final class Recorder {
    var bodies: [UUID: TrafficBodies] = [:]
    var bodyReads: [UUID] = []
    var writes: [TrafficVariableUpdateWrite] = []
    var refusesWrites = false

    func updater() -> TrafficVariableUpdater {
      TrafficVariableUpdater(
        bodies: { [self] id in
          bodyReads.append(id)
          return bodies[id]
        },
        write: { [self] write in
          guard !refusesWrites else { return false }
          writes.append(write)
          return true
        },
      )
    }
  }

  private func source(
    _ kind: TrafficVariableSource.Kind = .requestHeader,
    _ expression: String = "Authorization",
    path: String? = nil,
    scheme: String? = "Bearer",
  ) -> TrafficVariableSource {
    TrafficVariableSource(
      id: UUID(),
      variable: "token",
      host: "api.acme.test",
      path: path,
      kind: kind,
      expression: expression,
      scheme: kind.isHeader ? scheme : nil,
    )
  }

  private func row(
    _ sequence: Int,
    path: String = "/v1/me",
    token: String? = "abc",
    status: Int? = 200,
    endedAt: Double? = 100,
    host: String = "api.acme.test",
    isSentByLens: Bool = false,
  ) throws -> HttpTransaction {
    let transaction = try HttpTransaction(
      sequenceNumber: sequence,
      method: "GET",
      url: #require(URL(string: "https://\(host)\(path)")),
      host: host,
      requestHeaders: token.map { [("Authorization", "Bearer \($0)")] } ?? [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    transaction.statusCode = status
    transaction.completionTime = endedAt.map(Date.init(timeIntervalSinceReferenceDate:))
    transaction.connectionState = .completed
    transaction.isSentByLens = isSentByLens
    return transaction
  }

  private func bodies(of transaction: HttpTransaction, response: String) -> TrafficBodies {
    transaction.responseHeaders = [("Content-Type", "application/json")]
    return TrafficBodies(
      version: 1,
      row: TrafficRow(transaction),
      requestBody: nil,
      responseBody: Data(response.utf8),
      modifiedResponseBody: nil,
      webSocketMessages: [],
    )
  }

  @Test
  func `A transaction that ends gives the variable its value`() async throws {
    let recorder = Recorder()
    let updater = recorder.updater()
    let source = source()
    updater.setTargets([.init(source: source, current: nil)], rows: { [] })

    try updater.rowsChanged([TrafficRow(row(1, token: "abc", endedAt: 100))])
    await updater.idle()

    #expect(recorder.writes.map(\.value) == ["abc"])
    #expect(recorder.writes.first?.sourceID == source.id)
    #expect(recorder.writes.first?.completedAt == 100)
    #expect(recorder.bodyReads.isEmpty)
  }

  @Test
  func `Nothing is written for the same value, an older transaction or one still in flight`() async throws {
    let recorder = Recorder()
    let updater = recorder.updater()
    updater.setTargets(
      [.init(source: source(), current: .init(value: "abc", referenceTime: 100))],
      rows: { [] },
    )

    try updater.rowsChanged([
      TrafficRow(row(1, token: "abc", endedAt: 200)),
      TrafficRow(row(2, token: "old", endedAt: 50)),
      TrafficRow(row(3, token: "pending", endedAt: nil)),
      TrafficRow(row(4, token: "refused", status: 401, endedAt: 300)),
      TrafficRow(row(5, token: "lens", endedAt: 300, isSentByLens: true)),
      TrafficRow(row(6, token: "other", endedAt: 300, host: "other.acme.test")),
    ])
    await updater.idle()

    #expect(recorder.writes.isEmpty)
  }

  @Test
  func `A value written is the one the next transaction is compared with`() async throws {
    let recorder = Recorder()
    let updater = recorder.updater()
    updater.setTargets([.init(source: source(), current: nil)], rows: { [] })

    try updater.rowsChanged([TrafficRow(row(1, token: "abc", endedAt: 100))])
    try updater.rowsChanged([
      TrafficRow(row(2, token: "abc", endedAt: 200)),
      TrafficRow(row(3, token: "late", endedAt: 90)),
      TrafficRow(row(4, token: "new", endedAt: 300)),
    ])
    await updater.idle()

    #expect(recorder.writes.map(\.value) == ["abc", "new"])
  }

  @Test
  func `A write that fails leaves the variable as it was`() async throws {
    let recorder = Recorder()
    recorder.refusesWrites = true
    let updater = recorder.updater()
    updater.setTargets([.init(source: source(), current: nil)], rows: { [] })

    try updater.rowsChanged([TrafficRow(row(1, token: "abc", endedAt: 100))])
    await updater.idle()
    recorder.refusesWrites = false
    try updater.rowsChanged([TrafficRow(row(1, token: "abc", endedAt: 100))])
    await updater.idle()

    #expect(recorder.writes.map(\.value) == ["abc"])
  }

  @Test
  func `Bodies are read only for a transaction the source's host and path match`() async throws {
    let recorder = Recorder()
    let updater = recorder.updater()
    let login = try row(1, path: "/v1/auth/login", token: nil, endedAt: 100)
    let other = try row(2, path: "/v1/me", token: nil, endedAt: 110)
    recorder.bodies[login.id] = bodies(of: login, response: #"{"data":{"token":"from-body"}}"#)
    recorder.bodies[other.id] = bodies(of: other, response: #"{"data":{"token":"wrong"}}"#)
    updater.setTargets(
      [.init(source: source(.responseJSON, "data.token", path: "/v1/auth/login"), current: nil)],
      rows: { [] },
    )

    updater.rowsChanged([TrafficRow(login), TrafficRow(other)])
    await updater.idle()

    #expect(recorder.bodyReads == [login.id])
    #expect(recorder.writes.map(\.value) == ["from-body"])
  }

  @Test
  func `Without a source that is on nothing is read`() async throws {
    let recorder = Recorder()
    let updater = recorder.updater()
    try updater.rowsChanged([TrafficRow(row(1))])
    try updater.sweep([TrafficRow(row(1))])
    await updater.idle()
    #expect(recorder.writes.isEmpty)
  }

  @Test
  func `A source that comes on is filled from the latest transaction already captured`() async throws {
    let recorder = Recorder()
    let updater = recorder.updater()
    let captured = try [
      TrafficRow(row(1, token: "first", endedAt: 100)),
      TrafficRow(row(2, token: "latest", endedAt: 300)),
      TrafficRow(row(3, token: "middle", endedAt: 200)),
      TrafficRow(row(4, token: nil, endedAt: 400)),
    ]

    updater.setTargets([.init(source: source(), current: nil)], rows: { captured })
    await updater.idle()

    #expect(recorder.writes.map(\.value) == ["latest"])
    #expect(recorder.writes.first?.completedAt == 300)
  }

  @Test
  func `A sweep stops at a transaction with the value the variable already has`() async throws {
    let recorder = Recorder()
    let updater = recorder.updater()
    let captured = try [
      TrafficRow(row(1, token: "older", endedAt: 200)),
      TrafficRow(row(2, token: "abc", endedAt: 300)),
    ]

    updater.setTargets(
      [.init(source: source(), current: .init(value: "abc", referenceTime: 100))],
      rows: { captured },
    )
    await updater.idle()

    #expect(recorder.writes.isEmpty)
  }

  @Test
  func `A variable's new value alone doesn't sweep again, and a changed list does`() async throws {
    let recorder = Recorder()
    let updater = recorder.updater()
    let source = source()
    var sweeps = 0
    let captured = try [TrafficRow(row(1, token: "abc", endedAt: 100))]
    let rows: @MainActor () -> [TrafficRow] = {
      sweeps += 1
      return captured
    }

    updater.setTargets([.init(source: source, current: nil)], rows: rows)
    await updater.idle()
    updater.setTargets([.init(source: source, current: .init(value: "abc", referenceTime: 100))], rows: rows)
    await updater.idle()
    #expect(sweeps == 1)

    updater.setTargets([], rows: rows)
    updater.setTargets([.init(source: source, current: .init(value: "abc", referenceTime: 100))], rows: rows)
    await updater.idle()
    #expect(sweeps == 2)
    #expect(recorder.writes.map(\.value) == ["abc"])
  }

  @Test
  func `Following a Space sweeps for the sources that are on and writes through the store`() async throws {
    let database = try LensDatabase.makeTemporary()
    let space = Space.defaultID
    let source = source()
    try await database.write { db in
      _ = try WorkspaceWrites.apply(
        .saveTrafficVariable(TrafficVariableSave(
          spaceID: space,
          name: "token",
          value: "start",
          host: "api.acme.test",
          source: source,
          referenceTime: 50,
          newID: UUID(),
        )),
        db: db,
      )
    }
    let captured = try [TrafficRow(row(1, token: "fresh", endedAt: 100))]
    let updater = TrafficVariableUpdater(
      bodies: { _ in nil },
      write: { write in
        await (try? database.write { db in try WorkspaceWrites.apply(.updateVariableFromTraffic(write), db: db) })
          != nil
      },
    )

    let following = Task { await updater.follow(spaceID: space, database: database, rows: { captured }) }
    defer { following.cancel() }
    var value: String?
    for _ in 0 ..< 200 where value != "fresh" {
      try await Task.sleep(for: .milliseconds(10))
      value = try await database.read { db in
        try RequestVariableStore.values(inSpace: space, environment: nil, db: db)["token"]
      }
    }

    #expect(value == "fresh")
  }

  @Test
  func `An environment's source fills that environment, whichever one is picked (E9)`() async throws {
    let database = try LensDatabase.makeTemporary()
    let space = Space.defaultID
    let dev = UUID()
    let prod = UUID()
    let source = source()
    try await database.write { db in
      try RequestEnvironmentStore.save(id: dev, name: "Dev", inSpace: space, db: db)
      try RequestEnvironmentStore.save(id: prod, name: "Prod", inSpace: space, db: db)
      try RequestVariableStore.set(
        id: UUID(),
        name: "token",
        value: "shared",
        isSecret: true,
        inSpace: space,
        environment: nil,
        at: 500,
        db: db,
      )
      _ = try WorkspaceWrites.apply(
        .saveTrafficVariable(TrafficVariableSave(
          spaceID: space,
          name: "token",
          value: "start",
          host: "api.acme.test",
          source: source,
          referenceTime: 50,
          newID: UUID(),
          environmentID: dev,
        )),
        db: db,
      )
      try RequestEnvironmentStore.select(prod, inSpace: space, db: db)
    }
    let captured = try [TrafficRow(row(1, token: "fresh", endedAt: 100))]
    let updater = TrafficVariableUpdater(
      bodies: { _ in nil },
      write: { write in
        await (try? database.write { db in try WorkspaceWrites.apply(.updateVariableFromTraffic(write), db: db) })
          != nil
      },
    )

    let following = Task { await updater.follow(spaceID: space, database: database, rows: { captured }) }
    defer { following.cancel() }
    var value: String?
    for _ in 0 ..< 200 where value != "fresh" {
      try await Task.sleep(for: .milliseconds(10))
      value = try await database.read { db in
        try RequestVariableStore.variables(inSpace: space, environment: dev, db: db).first?.value
      }
    }

    #expect(value == "fresh")
    let others = try await database.read { db in
      try (
        RequestVariableStore.variables(inSpace: space, environment: nil, db: db).map(\.value),
        RequestVariableStore.variables(inSpace: space, environment: prod, db: db).map(\.value),
      )
    }
    #expect(others.0 == ["shared"])
    #expect(others.1.isEmpty)
  }
}
