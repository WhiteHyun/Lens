import Foundation
import LensDatabase
import LensFoundation
import SQLiteData
import Testing
import WorkspaceStoreClient

struct TrafficVariableWritesTests {
  private let database: any DatabaseWriter
  private var space: UUID {
    Space.defaultID
  }

  init() throws {
    database = try LensDatabase.makeTemporary()
  }

  private func apply(_ change: WorkspaceWrite) throws {
    _ = try database.write { db in try WorkspaceWrites.apply(change, db: db) }
  }

  private func source(
    id: UUID = UUID(),
    _ name: String = "token",
    host: String = "api.acme.test",
    expression: String = "Authorization",
  ) -> TrafficVariableSource {
    TrafficVariableSource(
      id: id,
      variable: name,
      host: host,
      kind: .requestHeader,
      expression: expression,
      scheme: "Bearer",
    )
  }

  private func save(
    _ name: String = "token",
    _ value: String,
    host: String = "api.acme.test",
    source: TrafficVariableSource? = nil,
    at time: Double = 100,
  ) throws {
    try apply(.saveTrafficVariable(TrafficVariableSave(
      spaceID: space,
      name: name,
      value: value,
      host: host,
      source: source,
      referenceTime: time,
      newID: UUID(),
    )))
  }

  private func update(_ sourceID: UUID, _ value: String, at time: Double) throws {
    try apply(.updateVariableFromTraffic(TrafficVariableUpdateWrite(
      sourceID: sourceID,
      value: value,
      completedAt: time,
      newID: UUID(),
    )))
  }

  private func variables() throws -> [RequestVariableRecord] {
    try database.read { db in try RequestVariableStore.variables(inSpace: space, environment: nil, db: db) }
  }

  private func sources() throws -> [TrafficVariableSourceStore.Listed] {
    try database.read { db in try TrafficVariableSourceStore.sources(inSpace: space, db: db) }
  }

  private func sourceRows() throws -> [RequestVariableSourceRecord] {
    try database.read { db in try RequestVariableSourceRecord.fetchAll(db) }
  }

  @Test
  func `a value saved once becomes a secret variable that names its host`() throws {
    try save("token", "abc", at: 100)

    let variable = try #require(variables().first)
    #expect(variable.value == "abc")
    #expect(variable.isSecret)
    #expect(variable.sourceHost == "api.acme.test")
    #expect(variable.sourceRequestName == nil)
    #expect(variable.updatedAtTimeInterval == 100)
    #expect(try sources().isEmpty)
  }

  @Test
  func `saving over a variable keeps its id and its Secret setting`() throws {
    let id = UUID()
    try apply(.setRequestVariable(RequestVariableWrite(
      id: id,
      spaceID: space,
      name: "token",
      value: "typed",
      isSecret: false,
      updatedAt: 50,
    )))

    try save("token", "abc", at: 100)

    let variable = try #require(variables().first)
    #expect(variable.id == id)
    #expect(variable.value == "abc")
    #expect(!variable.isSecret)
    #expect(try variables().count == 1)
  }

  @Test
  func `a name that can't be a variable is refused`() throws {
    #expect(throws: RequestVariableError.invalidName("to ken")) {
      try save("to ken", "abc")
    }
    #expect(try variables().isEmpty)
  }

  @Test
  func `saving with a source keeps it, on, under the variable's name`() throws {
    let source = source("other")

    try save(" token ", "abc", source: source)

    let listed = try #require(sources().first)
    #expect(listed.isOn)
    #expect(listed.source.id == source.id)
    #expect(listed.source.variable == "token")
    #expect(listed.source.scheme == "Bearer")
    #expect(try variables().map(\.name) == ["token"])
  }

  @Test
  func `a source without something to read is refused and nothing is saved`() throws {
    #expect(throws: TrafficVariableSourceError.incompleteSource("token")) {
      try save("token", "abc", source: source(expression: " "))
    }
    #expect(try variables().isEmpty)
    #expect(try sourceRows().isEmpty)
  }

  @Test
  func `a new source replaces the one the name had`() throws {
    let first = source(host: "old.acme.test")
    let second = source(host: "api.acme.test")
    try save("token", "a", source: first)

    try save("token", "b", source: second)

    #expect(try sourceRows().map(\.id) == [second.id])
    #expect(try sources().map(\.isOn) == [true])
  }

  @Test
  func `saving once leaves the name's source as it is`() throws {
    let source = source()
    try save("token", "a", source: source)

    try save("token", "b")

    #expect(try sources().map(\.source) == [source])
  }

  @Test
  func `traffic that ended later changes the value and its time`() throws {
    let source = source()
    try save("token", "a", source: source, at: 100)

    try update(source.id, "b", at: 200)

    let variable = try #require(variables().first)
    #expect(variable.value == "b")
    #expect(variable.updatedAtTimeInterval == 200)
    #expect(variable.sourceHost == "api.acme.test")
  }

  @Test
  func `traffic that ended no later than the last change is ignored`() throws {
    let source = source()
    try save("token", "a", source: source, at: 100)

    try update(source.id, "older", at: 100)
    try update(source.id, "oldest", at: 40)

    #expect(try variables().map(\.value) == ["a"])
  }

  @Test
  func `the same value is not written again`() throws {
    let source = source()
    try save("token", "a", source: source, at: 100)

    try update(source.id, "a", at: 200)

    #expect(try variables().map(\.updatedAtTimeInterval) == [100])
  }

  @Test
  func `a typed value is not undone by traffic captured before it`() throws {
    let source = source()
    try save("token", "a", source: source, at: 100)
    let id = try #require(variables().first).id
    try apply(.setRequestVariable(RequestVariableWrite(
      id: id,
      spaceID: space,
      name: "token",
      value: "typed",
      isSecret: true,
      updatedAt: 300,
    )))

    try update(source.id, "b", at: 200)

    let variable = try #require(variables().first)
    #expect(variable.value == "typed")
    #expect(variable.sourceHost == nil)
  }

  @Test
  func `a source that is off, or gone, writes nothing`() throws {
    let source = source()
    try save("token", "a", source: source, at: 100)

    try apply(.setTrafficSourceOn(id: source.id, isOn: false))
    try update(source.id, "b", at: 200)
    #expect(try variables().map(\.value) == ["a"])

    try apply(.removeTrafficSource(name: "token", spaceID: space, environmentID: nil))
    try update(source.id, "c", at: 300)
    #expect(try variables().map(\.value) == ["a"])
    #expect(try sourceRows().isEmpty)
  }

  @Test
  func `a source fills a variable the Space doesn't have yet`() throws {
    let source = source()
    try database.write { [space] db in
      try RequestVariableSourceRecord.insert { RequestVariableSourceRecord(source, spaceId: space) }.execute(db)
    }
    #expect(try sources().map(\.isOn) == [false])
    try update(source.id, "early", at: 50)
    #expect(try variables().isEmpty)

    try apply(.setTrafficSourceOn(id: source.id, isOn: true))
    try update(source.id, "b", at: 200)

    let variable = try #require(variables().first)
    #expect(variable.value == "b")
    #expect(variable.isSecret)
    #expect(variable.updatedAtTimeInterval == 200)
  }

  @Test
  func `of two sources with one name the lower id is the one used`() throws {
    let lowID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
    let highID = try #require(UUID(uuidString: "F0000000-0000-0000-0000-000000000001"))
    let low = source(id: lowID, host: "low.acme.test")
    let high = source(id: highID, host: "high.acme.test")
    try database.write { [space] db in
      try RequestVariableSourceRecord.insert { RequestVariableSourceRecord(high, spaceId: space) }.execute(db)
      try RequestVariableSourceRecord.insert { RequestVariableSourceRecord(low, spaceId: space) }.execute(db)
    }
    try apply(.setTrafficSourceOn(id: low.id, isOn: true))
    try apply(.setTrafficSourceOn(id: high.id, isOn: true))

    #expect(try sources().map(\.source.host) == ["low.acme.test"])
    try update(high.id, "from-high", at: 200)
    #expect(try variables().isEmpty)
    try update(low.id, "from-low", at: 200)
    #expect(try variables().map(\.value) == ["from-low"])
  }

  @Test
  func `a lower id of a kind this build doesn't know keeps its name unlisted`() throws {
    let lowID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
    let highID = try #require(UUID(uuidString: "F0000000-0000-0000-0000-000000000001"))
    let high = source(id: highID)
    try database.write { [space] db in
      try RequestVariableSourceRecord.insert { RequestVariableSourceRecord(high, spaceId: space) }.execute(db)
      try RequestVariableSourceRecord.insert {
        RequestVariableSourceRecord(
          id: lowID,
          spaceId: space,
          name: "token",
          host: "api.acme.test",
          kind: "requestTrailer",
          expression: "x",
        )
      }
      .execute(db)
    }
    try apply(.setTrafficSourceOn(id: high.id, isOn: true))

    #expect(try sources().isEmpty)
    try update(high.id, "from-high", at: 200)
    #expect(try variables().isEmpty)
  }

  @Test
  func `a row with a kind this build doesn't know is not listed`() throws {
    try database.write { [space] db in
      try RequestVariableSourceRecord.insert {
        RequestVariableSourceRecord(
          id: UUID(),
          spaceId: space,
          name: "token",
          host: "api.acme.test",
          kind: "requestTrailer",
          expression: "x",
        )
      }
      .execute(db)
    }

    #expect(try sources().isEmpty)
  }

  @Test
  func `a scheme is kept only for a header, and an empty one is none`() throws {
    var cookie = source(expression: "sid")
    cookie.kind = .requestCookie
    try save("sid", "a", source: cookie)
    var blank = source("token")
    blank.scheme = " "
    try save("token", "b", source: blank)

    #expect(try sourceRows().map(\.scheme) == [nil, nil])
  }

  @Test
  func `a source with an empty path is refused`() throws {
    var source = source()
    source.path = ""

    #expect(throws: TrafficVariableSourceError.incompleteSource("token")) {
      try save("token", "abc", source: source)
    }
    #expect(try sourceRows().isEmpty)
  }

  @Test
  func `renaming a variable switches the old name's source off`() throws {
    let source = source()
    try save("token", "a", source: source, at: 100)
    let id = try #require(variables().first).id

    try apply(.setRequestVariable(RequestVariableWrite(
      id: id,
      spaceID: space,
      name: "accessToken",
      value: "a",
      isSecret: true,
      updatedAt: 150,
    )))
    try update(source.id, "b", at: 200)

    #expect(try variables().map(\.name) == ["accessToken"])
    #expect(try variables().map(\.value) == ["a"])
    #expect(try sources().map(\.isOn) == [false])
    #expect(try sources().map(\.source.variable) == ["token"])
  }

  @Test
  func `editing a variable's value leaves its source on`() throws {
    let source = source()
    try save("token", "a", source: source, at: 100)
    let id = try #require(variables().first).id

    try apply(.setRequestVariable(RequestVariableWrite(
      id: id,
      spaceID: space,
      name: "token",
      value: "typed",
      isSecret: true,
      updatedAt: 150,
    )))

    #expect(try sources().map(\.isOn) == [true])
  }

  @Test
  func `deleting a variable switches its source off so it doesn't come back`() throws {
    let source = source()
    try save("token", "a", source: source, at: 100)
    let id = try #require(variables().first).id

    try apply(.deleteRequestVariable(id: id))
    try update(source.id, "b", at: 200)

    #expect(try variables().isEmpty)
    #expect(try sources().map(\.isOn) == [false])
  }

  @Test
  func `removing a source keeps the value and drops its switch`() throws {
    let source = source()
    try save("token", "a", source: source)

    try apply(.removeTrafficSource(name: "token", spaceID: space, environmentID: nil))

    #expect(try variables().map(\.value) == ["a"])
    #expect(try database.read { db in try RequestVariableSourceStateRecord.fetchAll(db) }.isEmpty)
  }

  @Test
  func `a response's rule and traffic each say where the value came from`() throws {
    try save("token", "a", at: 100)
    try apply(.storeCapturedVariables(CapturedVariablesWrite(
      values: ["token": "b"],
      requestName: "Login",
      spaceID: space,
      environmentID: nil,
      capturedAt: 200,
      newIDs: [:],
    )))

    var variable = try #require(variables().first)
    #expect(variable.sourceRequestName == "Login")
    #expect(variable.sourceHost == nil)

    try save("token", "c", at: 300)
    variable = try #require(variables().first)
    #expect(variable.sourceRequestName == nil)
    #expect(variable.sourceHost == "api.acme.test")
  }
}
