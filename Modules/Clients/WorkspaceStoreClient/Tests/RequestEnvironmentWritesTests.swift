import Foundation
import LensDatabase
import LensFoundation
import SQLiteData
import Testing
import WorkspaceStoreClient

struct RequestEnvironmentWritesTests {
  private let database: any DatabaseWriter
  private let dev: UUID = .init()
  private let prod: UUID = .init()
  private var space: UUID {
    Space.defaultID
  }

  init() throws {
    database = try LensDatabase.makeTemporary()
  }

  @discardableResult
  private func apply(_ change: WorkspaceWrite) throws -> WorkspaceWriteResult {
    try database.write { db in try WorkspaceWrites.apply(change, db: db) }
  }

  @Test
  func `import rolls back all folders on invalid parent`() throws {
    let root = UUID()
    var plan = RequestLibraryImport()
    plan.folders = [
      .init(id: root, name: "Root", parent: nil),
      .init(id: UUID(), name: "Missing parent", parent: UUID()),
    ]
    #expect(throws: WorkspaceWriteError.self) { try apply(.importRequests(plan, spaceID: space)) }
    let row = try database.read { db in try SavedRequestCollection.find(root).fetchOne(db) }
    #expect(row == nil)
  }

  private func makeEnvironments() throws {
    try apply(.saveEnvironment(id: dev, name: "Dev", spaceID: space))
    try apply(.saveEnvironment(id: prod, name: "Prod", spaceID: space))
  }

  private func set(
    _ name: String,
    _ value: String,
    in environment: UUID?,
    id: UUID = UUID(),
    isSecret: Bool = false,
  ) throws {
    try apply(.setRequestVariable(RequestVariableWrite(
      id: id,
      spaceID: space,
      name: name,
      value: value,
      isSecret: isSecret,
      updatedAt: 1,
      environmentID: environment,
    )))
  }

  private func environments() throws -> [RequestEnvironmentRecord] {
    try database.read { db in try RequestEnvironmentStore.environments(inSpace: space, db: db) }
  }

  private func selected() throws -> UUID? {
    try database.read { db in try RequestEnvironmentStore.selected(inSpace: space, db: db) }
  }

  private func values(in environment: UUID?) throws -> [String: String] {
    try database.read { db in try RequestVariableStore.values(inSpace: space, environment: environment, db: db) }
  }

  private func variables(in environment: UUID?) throws -> [RequestVariableRecord] {
    try database.read { db in try RequestVariableStore.variables(inSpace: space, environment: environment, db: db) }
  }

  private func sources() throws -> [TrafficVariableSourceStore.Listed] {
    try database.read { db in try TrafficVariableSourceStore.sources(inSpace: space, db: db) }
  }

  private func source(id: UUID = UUID(), host: String = "dev.acme.test") -> TrafficVariableSource {
    TrafficVariableSource(
      id: id,
      variable: "token",
      host: host,
      kind: .requestHeader,
      expression: "Authorization",
      scheme: "Bearer",
    )
  }

  private func saveFromTraffic(
    _ value: String,
    source: TrafficVariableSource?,
    in environment: UUID?,
    at time: Double = 100,
  ) throws {
    try apply(.saveTrafficVariable(TrafficVariableSave(
      spaceID: space,
      name: "token",
      value: value,
      host: source?.host ?? "dev.acme.test",
      source: source,
      referenceTime: time,
      newID: UUID(),
      environmentID: environment,
    )))
  }

  @Test
  func `environments are listed by name, without the space around it`() throws {
    try apply(.saveEnvironment(id: prod, name: "  Prod ", spaceID: space))
    try apply(.saveEnvironment(id: dev, name: "dev", spaceID: space))
    try apply(.saveEnvironment(id: UUID(), name: "Staging 2", spaceID: space))
    try apply(.saveEnvironment(id: UUID(), name: "Staging 10", spaceID: space))

    #expect(try environments().map(\.name) == ["dev", "Prod", "Staging 2", "Staging 10"])
  }

  @Test(arguments: ["", "   ", String(repeating: "a", count: 41)])
  func `a name needs 1 to 40 characters`(name: String) throws {
    #expect(throws: RequestEnvironmentError.invalidName) {
      try apply(.saveEnvironment(id: UUID(), name: name, spaceID: space))
    }
    #expect(try environments().isEmpty)
  }

  @Test
  func `a name is one of a kind in the Space, whatever its case`() throws {
    try makeEnvironments()

    #expect(throws: RequestEnvironmentError.nameInUse("dev")) {
      try apply(.saveEnvironment(id: UUID(), name: "dev", spaceID: space))
    }
    #expect(throws: RequestEnvironmentError.nameInUse("DEV")) {
      try apply(.saveEnvironment(id: prod, name: "DEV", spaceID: space))
    }
    try apply(.saveEnvironment(id: dev, name: "DEV", spaceID: space))
    #expect(try environments().map(\.name) == ["DEV", "Prod"])
  }

  @Test
  func `a name two Macs made is found as the one with the lower id`() throws {
    let lower = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
    let higher = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
    try database.write { db in
      try RequestEnvironmentRecord.insert {
        RequestEnvironmentRecord(id: higher, spaceId: space, name: "Dev")
        RequestEnvironmentRecord(id: lower, spaceId: space, name: "dev")
      }
      .execute(db)
    }

    #expect(try environments().count == 2)
    let found = try database.read { db in
      try RequestEnvironmentStore.environment(named: "DEV", inSpace: space, db: db)
    }
    #expect(found?.id == lower)
  }

  @Test
  func `a Space starts with no environment picked, and picking is undone by nil`() throws {
    try makeEnvironments()
    #expect(try selected() == nil)

    try apply(.selectEnvironment(id: dev, spaceID: space))
    #expect(try selected() == dev)
    try apply(.selectEnvironment(id: prod, spaceID: space))
    #expect(try selected() == prod)
    try apply(.selectEnvironment(id: nil, spaceID: space))
    #expect(try selected() == nil)
  }

  @Test
  func `an environment the Space doesn't have can't be picked`() throws {
    let unknown = UUID()
    #expect(throws: RequestEnvironmentError.unknownEnvironment(unknown)) {
      try apply(.selectEnvironment(id: unknown, spaceID: space))
    }
  }

  private func asks(_ id: UUID) throws -> Bool {
    let environment = try #require(environments().first { $0.id == id })
    return try database.read { db in try RequestEnvironmentStore.asks(environment, db: db) }
  }

  @Test(arguments: ["Prod", "KR PRODUCTION", "live-2", "prd", "운영", "운영 서버", "프로덕션"])
  func `a name that says production asks`(name: String) {
    #expect(RequestEnvironmentStore.asksByName(name))
  }

  @Test(arguments: ["Dev", "Staging", "pre-prod", "non prod", "Product", "Olive", "비운영", ""])
  func `another name doesn't`(name: String) {
    #expect(!RequestEnvironmentStore.asksByName(name))
  }

  @Test
  func `what is set on this Mac wins over the name`() throws {
    try makeEnvironments()
    #expect(try asks(prod))
    #expect(try !asks(dev))

    try apply(.setEnvironmentAsks(false, id: prod, spaceID: space))
    try apply(.setEnvironmentAsks(true, id: dev, spaceID: space))
    #expect(try !asks(prod))
    #expect(try asks(dev))
  }

  @Test
  func `another name can start the question but not stop it`() throws {
    try makeEnvironments()
    try apply(.saveEnvironment(id: prod, name: "Main", spaceID: space))
    #expect(try asks(prod))
    try apply(.saveEnvironment(id: dev, name: "Live", spaceID: space))
    #expect(try asks(dev))

    try apply(.setEnvironmentAsks(false, id: prod, spaceID: space))
    try apply(.saveEnvironment(id: prod, name: "Production", spaceID: space))
    #expect(try !asks(prod))
  }

  @Test
  func `the setting goes with its environment, and an unknown one takes none`() throws {
    try makeEnvironments()
    try apply(.setEnvironmentAsks(false, id: prod, spaceID: space))
    try apply(.deleteEnvironment(id: prod, spaceID: space))
    #expect(try database.read { db in try RequestEnvironmentQuestionRecord.fetchAll(db) }.isEmpty)
    #expect(throws: RequestEnvironmentError.unknownEnvironment(prod)) {
      try apply(.setEnvironmentAsks(true, id: prod, spaceID: space))
    }
  }

  @Test
  func `only a request that can change data is asked about, by the address it will go to`() async throws {
    try makeEnvironments()
    try set("baseUrl", "https://api.example.com", in: prod)
    try set("key", "secret", in: prod, isSecret: true)
    func environment(_ method: String) async -> SendEnvironment {
      let request = RepeatableRequest(
        id: UUID(),
        source: .new,
        name: "",
        method: method,
        urlString: "{{baseUrl}}/orders?key={{key}}",
      )
      return await WorkspaceStoreClient.sendEnvironment(of: request, inSpace: space, database: database)
    }
    #expect(await environment("POST") == SendEnvironment(id: nil))

    try apply(.selectEnvironment(id: prod, spaceID: space))
    #expect(await environment("GET") == SendEnvironment(id: prod))
    #expect(await environment("POST") == SendEnvironment(
      id: prod,
      question: .init(environmentName: "Prod", request: "POST https://api.example.com/orders"),
    ))

    try apply(.selectEnvironment(id: dev, spaceID: space))
    #expect(await environment("POST") == SendEnvironment(id: dev))
  }

  @Test
  func `an environment's value wins over the shared one of its name`() throws {
    try makeEnvironments()
    try set("baseUrl", "https://dev.acme.test", in: dev)
    try set("baseUrl", "https://acme.test", in: nil)
    try set("version", "v2", in: nil)
    try set("empty", "shared", in: nil)
    try set("empty", "", in: dev)

    #expect(try values(in: dev) == ["baseUrl": "https://dev.acme.test", "version": "v2", "empty": ""])
    #expect(try values(in: prod) == ["baseUrl": "https://acme.test", "version": "v2", "empty": "shared"])
    #expect(try values(in: nil) == ["baseUrl": "https://acme.test", "version": "v2", "empty": "shared"])
  }

  @Test
  func `a name is one of a kind in its layer only`() throws {
    try makeEnvironments()
    try set("token", "shared", in: nil)
    try set("token", "dev", in: dev)
    try set("token", "prod", in: prod)

    #expect(throws: RequestVariableError.nameInUse("token")) { try set("token", "again", in: dev) }
    #expect(throws: RequestVariableError.nameInUse("token")) { try set("token", "again", in: nil) }
    #expect(try variables(in: dev).map(\.value) == ["dev"])
  }

  @Test
  func `editing a value keeps it in its layer`() throws {
    try makeEnvironments()
    let id = UUID()
    try set("token", "dev", in: dev, id: id)

    try set("token", "dev 2", in: nil, id: id)

    #expect(try variables(in: dev).map(\.value) == ["dev 2"])
    #expect(try variables(in: nil).isEmpty)
  }

  @Test
  func `a value can't go to an environment the Space doesn't have`() throws {
    let unknown = UUID()
    #expect(throws: RequestEnvironmentError.unknownEnvironment(unknown)) { try set("token", "a", in: unknown) }
    #expect(throws: RequestEnvironmentError.unknownEnvironment(unknown)) {
      try apply(.storeCapturedVariables(CapturedVariablesWrite(
        values: ["token": "a"],
        requestName: "Login",
        spaceID: space,
        environmentID: unknown,
        capturedAt: 1,
        newIDs: [:],
      )))
    }
  }

  @Test
  func `a response's values go to the environment the request was sent with`() throws {
    try makeEnvironments()
    try set("token", "shared", in: nil, isSecret: false)
    try set("userId", "1", in: nil, isSecret: true)

    try apply(.storeCapturedVariables(CapturedVariablesWrite(
      values: ["token": "dev-token", "userId": "7", "session": "s"],
      requestName: "Login",
      spaceID: space,
      environmentID: dev,
      capturedAt: 5,
      newIDs: [:],
    )))

    #expect(try values(in: nil) == ["token": "shared", "userId": "1"])
    #expect(try values(in: dev) == ["token": "dev-token", "userId": "7", "session": "s"])
    #expect(try values(in: prod) == ["token": "shared", "userId": "1"])
    let secrets = try Dictionary(uniqueKeysWithValues: variables(in: dev).map { ($0.name, $0.isSecret) })
    #expect(secrets == ["token": false, "userId": true, "session": true])
    #expect(try variables(in: dev).allSatisfy { $0.sourceRequestName == "Login" })
  }

  @Test
  func `a response sent with no environment sets the shared value`() throws {
    try makeEnvironments()
    try set("token", "dev", in: dev)

    try apply(.storeCapturedVariables(CapturedVariablesWrite(
      values: ["token": "shared"],
      requestName: "Login",
      spaceID: space,
      environmentID: nil,
      capturedAt: 5,
      newIDs: [:],
    )))

    #expect(try variables(in: nil).map(\.value) == ["shared"])
    #expect(try variables(in: dev).map(\.value) == ["dev"])
  }

  @Test
  func `each layer has its own source for a name, and each fills its own value`() throws {
    try makeEnvironments()
    let shared = source(host: "acme.test")
    let devSource = source(host: "dev.acme.test")
    try saveFromTraffic("s1", source: shared, in: nil)
    try saveFromTraffic("d1", source: devSource, in: dev)

    #expect(try Set(sources().map(\.source.environmentID)) == [nil, dev])
    #expect(try sources().allSatisfy(\.isOn))

    try apply(.selectEnvironment(id: prod, spaceID: space))
    try apply(.updateVariableFromTraffic(TrafficVariableUpdateWrite(
      sourceID: devSource.id,
      value: "d2",
      completedAt: 200,
      newID: UUID(),
    )))

    #expect(try variables(in: dev).map(\.value) == ["d2"])
    #expect(try variables(in: nil).map(\.value) == ["s1"])
    #expect(try variables(in: prod).isEmpty)
  }

  @Test
  func `saving again in a layer replaces that layer's source only`() throws {
    try makeEnvironments()
    let shared = source(host: "acme.test")
    try saveFromTraffic("s1", source: shared, in: nil)
    try saveFromTraffic("d1", source: source(host: "dev.acme.test"), in: dev)
    let replacement = source(host: "dev2.acme.test")

    try saveFromTraffic("d2", source: replacement, in: dev)

    #expect(try Set(sources().map(\.source.id)) == [shared.id, replacement.id])
  }

  @Test
  func `deleting or renaming a value switches off the source of its layer only`() throws {
    try makeEnvironments()
    let shared = source(host: "acme.test")
    let devSource = source(host: "dev.acme.test")
    let prodSource = source(host: "prod.acme.test")
    try saveFromTraffic("s1", source: shared, in: nil)
    try saveFromTraffic("d1", source: devSource, in: dev)
    try saveFromTraffic("p1", source: prodSource, in: prod)
    let devValue = try #require(variables(in: dev).first)
    let prodValue = try #require(variables(in: prod).first)

    try apply(.deleteRequestVariable(id: devValue.id))
    try set("accessToken", "p1", in: prod, id: prodValue.id)

    let on = try Dictionary(uniqueKeysWithValues: sources().map { ($0.source.id, $0.isOn) })
    #expect(on == [shared.id: true, devSource.id: false, prodSource.id: false])
  }

  @Test
  func `removing a source takes the one of that layer`() throws {
    try makeEnvironments()
    let shared = source(host: "acme.test")
    try saveFromTraffic("s1", source: shared, in: nil)
    try saveFromTraffic("d1", source: source(), in: dev)

    try apply(.removeTrafficSource(name: "token", spaceID: space, environmentID: dev))

    #expect(try sources().map(\.source.id) == [shared.id])
    #expect(try variables(in: dev).map(\.value) == ["d1"])
  }

  @Test
  func `a source whose environment hasn't arrived isn't used (E13)`() throws {
    let orphan = source()
    try database.write { db in
      var early = orphan
      early.environmentID = dev
      try RequestVariableSourceRecord.insert { RequestVariableSourceRecord(early, spaceId: space) }.execute(db)
      try RequestVariableSourceStateRecord.insert { RequestVariableSourceStateRecord(id: orphan.id, isOn: true) }
        .execute(db)
    }
    #expect(try sources().isEmpty)
    try apply(.updateVariableFromTraffic(TrafficVariableUpdateWrite(
      sourceID: orphan.id,
      value: "a",
      completedAt: 10,
      newID: UUID(),
    )))
    #expect(try variables(in: dev).isEmpty)

    try apply(.saveEnvironment(id: dev, name: "Dev", spaceID: space))

    #expect(try sources().map(\.source.id) == [orphan.id])
  }

  @Test
  func `deleting an environment deletes its values, its sources and its being picked`() throws {
    try makeEnvironments()
    let shared = source(host: "acme.test")
    let devSource = source()
    try set("baseUrl", "https://acme.test", in: nil)
    try set("baseUrl", "https://dev.acme.test", in: dev)
    try set("baseUrl", "https://prod.acme.test", in: prod)
    try saveFromTraffic("s1", source: shared, in: nil)
    try saveFromTraffic("d1", source: devSource, in: dev)
    try apply(.selectEnvironment(id: dev, spaceID: space))

    let result = try apply(.deleteEnvironment(id: dev, spaceID: space))

    #expect(result == .environmentDeleted(RequestEnvironmentRecord(id: dev, spaceId: space, name: "Dev")))
    #expect(try environments().map(\.id) == [prod])
    #expect(try selected() == nil)
    #expect(try sources().map(\.source.id) == [shared.id])
    let rows = try database.read { db in try RequestVariableRecord.fetchAll(db) }
    #expect(Set(rows.map(\.environmentId)) == [nil, prod])
    #expect(try database.read { db in try RequestVariableSourceStateRecord.fetchAll(db) }.map(\.id) == [shared.id])
  }

  @Test
  func `an environment sync deletes takes its values with it`() throws {
    try makeEnvironments()
    try set("token", "dev", in: dev)
    try apply(.selectEnvironment(id: dev, spaceID: space))

    try database.write { db in try RequestEnvironmentRecord.find(dev).delete().execute(db) }

    #expect(try database.read { db in try RequestVariableRecord.fetchAll(db) }.isEmpty)
    #expect(try selected() == nil)
  }

  @Test
  func `an environment of another Space isn't this Space's`() throws {
    try makeEnvironments()
    let other = UUID()
    #expect(throws: RequestEnvironmentError.unknownEnvironment(dev)) {
      try apply(.deleteEnvironment(id: dev, spaceID: other))
    }
    #expect(throws: RequestEnvironmentError.unknownEnvironment(dev)) {
      try apply(.saveEnvironment(id: dev, name: "Mine", spaceID: other))
    }
    #expect(try environments().count == 2)
  }

  private func templateVariables() throws -> TemplateVariables {
    try database.read { db in try RequestVariableStore.templateVariables(inSpace: space, db: db) }
  }

  @Test
  func `the editors' names follow the environment picked on this Mac`() throws {
    try makeEnvironments()
    try set("baseUrl", "https://api.example.com", in: nil)
    try set("token", "shared", in: nil)
    try set("token", "dev", in: dev)
    try set("region", "", in: prod)

    #expect(try templateVariables() == TemplateVariables(layers: ["baseUrl": .shared, "token": .shared]))

    try apply(.selectEnvironment(id: dev, spaceID: space))
    #expect(try templateVariables() == TemplateVariables(
      environmentName: "Dev",
      layers: ["baseUrl": .shared, "token": .environment("Dev")],
    ))

    try apply(.selectEnvironment(id: prod, spaceID: space))
    #expect(try templateVariables() == TemplateVariables(
      environmentName: "Prod",
      layers: ["baseUrl": .shared, "token": .shared, "region": .environment("Prod")],
    ))
  }

  @Test
  func `a name with no value waits for one while its source is on, in a layer sending reads`() throws {
    try makeEnvironments()
    let shared = source(host: "acme.test")
    try saveFromTraffic("s1", source: shared, in: nil)
    let value = try #require(variables(in: nil).first)
    #expect(try templateVariables() == TemplateVariables(layers: ["token": .shared]))

    try apply(.deleteRequestVariable(id: value.id))
    #expect(try templateVariables() == TemplateVariables())

    try apply(.setTrafficSourceOn(id: shared.id, isOn: true))
    #expect(try templateVariables() == TemplateVariables(pending: ["token"]))

    try apply(.setTrafficSourceOn(id: shared.id, isOn: false))
    let devSource = source(host: "dev.acme.test")
    try saveFromTraffic("d1", source: devSource, in: dev)
    let devValue = try #require(variables(in: dev).first)
    try apply(.deleteRequestVariable(id: devValue.id))
    try apply(.setTrafficSourceOn(id: devSource.id, isOn: true))
    #expect(try templateVariables() == TemplateVariables())
    try apply(.selectEnvironment(id: dev, spaceID: space))
    #expect(try templateVariables() == TemplateVariables(environmentName: "Dev", pending: ["token"]))
  }

  @Test
  func `the table refuses two shared values of one name, which the old index did`() throws {
    try set("token", "a", in: nil)
    #expect(throws: (any Error).self) {
      try database.write { db in
        try RequestVariableRecord.insert {
          RequestVariableRecord(
            id: UUID(),
            spaceId: space,
            name: "token",
            value: "b",
            isSecret: false,
            updatedAtTimeInterval: 1,
          )
        }
        .execute(db)
      }
    }
  }
}
