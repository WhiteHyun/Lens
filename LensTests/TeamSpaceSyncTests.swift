import AppFeature
import CollectionsFeature
import ComposableArchitecture
import CustomDump
import Dependencies
import Foundation
import LensAccountClient
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import ProxyEngine
import SpaceAccessClient
import SpacesFeature
import SQLiteData
import Testing
import ThemeUI
import TransactionDetailUI
import WorkspaceStoreClient
@testable import Lens
@testable import ToastUI

@MainActor
struct TeamSpaceSyncTests {
  private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
  private let host: UUID = .init()
  private let owner: UUID = .init()
  private let editor: UUID = .init()

  private func client(user: UUID, backend: URL) async throws -> TeamSpaceClient {
    let now = Date()
    let stored = PersistedAuthSession(refreshToken: "fixture", userID: user, sessionID: UUID(), lastValidatedAt: now)
    let token = AuthSession(
      accessToken: user.uuidString,
      refreshToken: "fixture",
      identity: stored.identity,
      expiresAt: now.addingTimeInterval(3600),
    )
    let session = withDependencies {
      $0.authCredentialStore = .init(load: { stored }, save: { _ in }, delete: {
      })
      $0.authAPIClient = .init(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in token },
        refreshSession: { _ in token },
        signOutCurrentSession: { _ in },
      )
      $0.authAccountCache = .noop
      $0.date.now = now
      $0.uuid = .incrementing
    } operation: { AuthSessionStore() }
    await session.restore()
    try #require(session.state == .authenticated(stored.identity))
    return TeamSpaceClient(user: user, session: session, configuration: {
      SupabaseAuthConfiguration(baseURL: backend, publishableKey: "fixture")
    })
  }

  private func document() -> TeamDocument {
    var document = TeamDocument()
    document.mapLocal = [MapLocalRule(
      isEnabled: false,
      name: "Checkout",
      matchPattern: "*checkout*",
      responseSource: .inlineBody,
      responseBody: #"{"a":1,"b":2,"c":3}"#,
      responseContentType: "application/json",
    )]
    return document
  }

  @Test
  func `upgrade from 1_7_2 preserves personal rules and requests across pin and restart`() async throws {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let path = root.appending(path: "workspace.sqlite").path
    let space = UUID()
    let user = owner
    let collection = UUID().uuidString.lowercased()
    let request = UUID().uuidString.lowercased()
    let rule = UUID().uuidString.lowercased()
    func reopen() throws -> any DatabaseWriter {
      try withDependencies { $0.context = .live } operation: {
        try LensDatabase.make(path: path, eraseDatabaseOnSchemaChange: false)
      }
    }
    do {
      let old = try withDependencies { $0.context = .live } operation: {
        try SQLiteData.defaultDatabase(path: path)
      }
      try LensDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false)
        .migrate(old, upTo: "Add auth settings to collections and saved requests")
      try await old.write { db in
        try db.execute(sql: """
          INSERT INTO spaceRecords (id, name, colorHex, sortOrder, createdAtTimeInterval, isShared)
          VALUES (?, 'Squad', '0055AA', 1, 1, 0)
          """, arguments: [space.uuidString.lowercased()])
        try db.execute(sql: """
          INSERT INTO mapLocalRuleRecords
            (id, spaceId, isEnabled, name, matchModeRawValue, responseSourceRawValue,
             matchPattern, responseBodyData, statusCode, responseHeadersData, sortOrder)
          VALUES (?, ?, 1, 'Checkout', 'glob', 'inlineBody', '*checkout*', X'7B7D', 201, X'5B5D', 0)
          """, arguments: [rule, space.uuidString.lowercased()])
        try db.execute(sql: """
          INSERT INTO savedRequestCollections (id, spaceId, name, sortOrder, createdAtTimeInterval)
          VALUES (?, ?, 'Orders', 0, 1)
          """, arguments: [collection, space.uuidString.lowercased()])
        try db.execute(sql: """
          INSERT INTO savedRequests
            (id, collectionId, name, method, urlString, headersData, bodyData, sortOrder, createdAtTimeInterval)
          VALUES (?, ?, 'Buy', 'POST', 'https://example.invalid/checkout', X'5B5D', X'7B7D', 0, 1)
          """, arguments: [request, collection])
        try db.execute(sql: "INSERT INTO savedRequestAuthRecords VALUES (?, X'010203')", arguments: [request])
        #expect(try !db.tableExists("teamPins"))
      }
    }
    let pin: TeamPin
    do {
      let upgraded = try reopen()
      pin = try await upgraded.write { db in
        #expect(try TeamPin.read(space: space, user: user, db: db) == nil)
        var copy = try TeamDocument.seed(space: space, db: db)
        let first = try #require(copy.mapLocal.indices.first)
        #expect(!copy.mapLocal[first].isEnabled)
        #expect(copy.mapLocal[first].statusCode == 201)
        #expect(copy.collections.first?.requests.first?.body == "{}")
        copy.mapLocal[first].statusCode = 409
        let pin = try TeamPin(team: UUID(), name: "QA", version: 1, document: copy)
        try TeamPin.set(pin, space: space, user: user, db: db)
        return pin
      }
    }
    let reopened = try reopen()
    try await reopened.write { db in
      #expect(try TeamPin.read(space: space, user: user, db: db) == pin)
      #expect(try TeamPin.read(space: space, user: UUID(), db: db) == nil)
      try TeamPin.set(nil, space: space, user: user, db: db)
      #expect(try TeamPin.read(space: space, user: user, db: db) == nil)
      let name = try String.fetchOne(
        db,
        sql: "SELECT name FROM spaceRecords WHERE id = ?",
        arguments: [space.uuidString.lowercased()],
      )
      #expect(name == "Squad")
      let original = try TeamDocument.seed(space: space, db: db)
      #expect(original.mapLocal.first?.statusCode == 201)
      #expect(original.collections.first?.name == "Orders")
      #expect(original.collections.first?.requests.first?.id == UUID(uuidString: request))
      let enabled = try Int.fetchOne(db, sql: "SELECT isEnabled FROM mapLocalRuleRecords WHERE id = ?", arguments: [rule])
      let auth = try Data.fetchOne(db, sql: "SELECT authData FROM savedRequestAuthRecords WHERE id = ?", arguments: [request])
      #expect(enabled == 1)
      #expect(auth == Data([1, 2, 3]))
      #expect(try RequestUncheckedStore.rows(inSpace: space, db: db).isEmpty)
      try db.checkForeignKeys()
    }
  }

  @Test
  func `offline checkpoint is scoped and does not include the member list`() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let url = try #require(URL(string: "https://example.invalid"))
    let other = try #require(URL(string: "https://other.invalid"))
    let team = UUID()
    var api = try await client(user: owner, backend: url)
    api.send = { _ in throw URLError(.notConnectedToInternet) }
    let model = TeamSpaceModel(client: api, host: host, root: root)
    let base = document()
    model.state = TeamState(
      id: team,
      name: "API",
      role: .owner,
      revision: 1,
      latest: 0,
      document: base,
      members: [.init(id: editor, role: .editor)],
    )
    model.draft = base
    model.draft.mapLocal[0].name = "Pending"
    model.live = true
    await model.sendLiveEdits()
    #expect(model.offline && model.live)
    let restored = TeamSpaceModel(client: api, host: host, root: root)
    try await restored.load(prefer: team)
    #expect(restored.offline && restored.dirty && restored.live)
    #expect(restored.draft == model.draft)
    #expect(restored.state?.document == base)
    #expect(restored.state?.members == nil)
    for (backend, user, space) in [(other, owner, host), (url, editor, host), (url, owner, UUID())] {
      let journal = TeamDraftJournal(root: root, backend: backend, user: user, host: space)
      #expect(try journal.ids().isEmpty)
    }
    try restored.reload()
    #expect(try TeamDraftJournal(root: root, backend: url, user: owner, host: host).ids().isEmpty)
  }

  @Test
  func `lost acknowledgement keeps newer keystrokes and revocation stops retries`() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let url = try #require(URL(string: "https://example.invalid"))
    let team = UUID()
    let server = DraftServer(url: url, team: team, document: document())
    var api = try await client(user: owner, backend: url)
    api.send = { try server.respond(to: $0) }
    let model = TeamSpaceModel(client: api, host: host, root: root)
    try await model.select(team)
    model.live = true
    model.draft.mapLocal[0].name = "Sent"
    server.dropReply = true
    await model.sendLiveEdits()
    #expect(model.offline)
    model.draft.mapLocal[0].name = "Typed later"
    try model.checkpoint()
    let next = TeamSpaceModel(client: api, host: host, root: root)
    try await next.select(team)
    #expect(next.draft.mapLocal.first?.name == "Typed later")
    #expect(next.dirty && next.incoming == nil)
    await next.sendLiveEdits()
    #expect(server.document == next.draft)
    #expect(!next.dirty)
    next.draft.mapLocal[0].name = "New"
    try next.checkpoint()
    server.denied = true
    await next.refresh(team)
    #expect(next.state == nil && !next.live)
    #expect(try TeamDraftJournal(root: root, backend: url, user: owner, host: host).ids().isEmpty)
  }

  @Test
  func `concurrent JSON edits and conflicts survive restart`() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let url = try #require(URL(string: "https://example.invalid"))
    let team = UUID()
    let server = DraftServer(url: url, team: team, document: document())
    var api = try await client(user: owner, backend: url)
    api.send = { try server.respond(to: $0) }
    let model = TeamSpaceModel(client: api, host: host, root: root)
    try await model.select(team)
    model.live = true
    model.draft.mapLocal[0].responseBody = #"{"a":11,"b":2,"c":33}"#
    server.document.mapLocal[0].responseBody = #"{"a":1,"b":22,"c":3}"#
    server.revision += 1
    await model.sendLiveEdits()
    #expect(model.draft.mapLocal[0].responseBody == #"{"a":11,"b":22,"c":33}"#)
    await model.sendLiveEdits()
    #expect(!model.dirty)
    model.draft.mapLocal[0].statusCode = 409
    server.document.mapLocal[0].statusCode = 403
    server.revision += 1
    await model.refresh(team)
    #expect(model.incoming != nil && !model.live)
    let restored = TeamSpaceModel(client: api, host: host, root: root)
    try await restored.select(team)
    #expect(restored.incoming?.document?.mapLocal.first?.statusCode == 403)
    #expect(restored.draft.mapLocal[0].statusCode == 409)
    #expect(throws: TeamSpaceClient.Failure.self) { try restored.resolve(restored.draft, against: 1) }
    try restored.resolve(restored.draft, against: server.revision)
    #expect(restored.incoming == nil && restored.dirty && !restored.live)
    try await restored.save()
    #expect(server.document.mapLocal[0].statusCode == 409)
  }
}

@MainActor
private final class DraftServer {
  let url: URL
  let team: UUID
  var revision = 1
  var document: TeamDocument
  var denied = false
  var dropReply = false
  var role: TeamState.Role = .owner

  init(url: URL, team: UUID, document: TeamDocument) {
    self.url = url
    self.team = team
    self.document = document
  }

  func respond(to request: URLRequest) throws -> (Data, URLResponse) {
    func reply(_ code: Int, _ data: Data) throws -> (Data, URLResponse) {
      let response = try #require(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil))
      return (data, response)
    }
    if denied {
      return try reply(403, Data())
    }
    let body = try #require(request.httpBody)
    let message = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    if message["action"] as? String == "save" {
      guard message["expected_revision"] as? Int == revision else { return try reply(500, Data(#"{"code":"40001"}"#.utf8)) }
      let payload = try #require(message["payload"])
      document = try JSONDecoder().decode(TeamDocument.self, from: JSONSerialization.data(withJSONObject: payload))
      revision += 1
      if dropReply {
        dropReply = false; throw URLError(.networkConnectionLost)
      }
    }
    let state = TeamState(id: team, name: "Team", role: role, revision: revision, latest: 0, document: document, members: nil)
    return try reply(200, JSONEncoder().encode(state))
  }
}

extension TeamSpaceSyncTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_TEAM_TEST_PORT"] != nil))
  func `loopback two editors reconnect publish and roll back`() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let raw = try #require(ProcessInfo.processInfo.environment["LENS_TEAM_TEST_PORT"])
    let port = try #require(UInt16(raw))
    let endpoint = try #require(URL(string: "http://127.0.0.1:\(port)"))
    let first = try await client(user: owner, backend: endpoint)
    var second = try await client(user: editor, backend: endpoint)
    let publisher = TeamSpaceModel(client: first, host: host, root: root)
    let connection = Connection()
    let send = second.send
    second.send = { request in
      if !connection.online {
        throw URLError(.notConnectedToInternet)
      }
      return try await send(request)
    }
    let collaborator = TeamSpaceModel(client: second, host: host, root: root)
    try await collaborator.load(prefer: nil)
    try await publisher.create(name: "Checkout", document: document())
    let team = try #require(publisher.state?.id)
    try await publisher.member(editor.uuidString, role: "editor")
    try await collaborator.select(team)
    try #require(collaborator.state?.role == .editor)
    try await publisher.publish()
    await collaborator.refresh(team)
    var pin = try await collaborator.release(1, replacing: nil)
    let rule = try #require(pin.document.mapLocal.first?.id)
    pin.enabled.insert(rule)
    connection.online = false
    collaborator.live = true
    collaborator.draft.mapLocal[0].responseBody = #"{"a":11,"b":2,"c":33}"#
    await collaborator.sendLiveEdits()
    try #require(collaborator.offline)
    publisher.draft.mapLocal[0].responseBody = #"{"a":1,"b":22,"c":3}"#
    publisher.draft.mapLocal[0].statusCode = 409
    try await publisher.save()
    let resumed = TeamSpaceModel(client: second, host: host, root: root)
    try await resumed.load(prefer: team)
    try #require(resumed.offline && resumed.dirty)
    connection.online = true
    await resumed.refresh(team)
    try #require(resumed.draft.mapLocal.first?.responseBody == #"{"a":11,"b":22,"c":33}"#)
    let watch = Task {
      try await first.watch(team) {
        await publisher.refresh(team)
        connection.messages += 1
      }
    }
    defer { watch.cancel() }
    for _ in 0 ..< 100 where connection.messages == 0 {
      try await Task.sleep(for: .milliseconds(30))
    }
    try #require(connection.messages > 0)
    await resumed.sendLiveEdits()
    try #require(!resumed.dirty)
    for _ in 0 ..< 100 where publisher.state?.revision != resumed.state?.revision {
      try await Task.sleep(for: .milliseconds(30))
    }
    try #require(publisher.draft == resumed.draft)
    resumed.draft.mapLocal[0].name = "Updated checkout"
    await resumed.sendLiveEdits()
    try #require(!resumed.dirty)
    for _ in 0 ..< 100 where publisher.state?.revision != resumed.state?.revision {
      try await Task.sleep(for: .milliseconds(30))
    }
    try #require(publisher.draft == resumed.draft)
    try await publisher.publish()
    await resumed.refresh(team)
    #expect(pin.rules(in: host).mapLocal.first?.statusCode == 200)
    let newer = try await resumed.release(2, replacing: pin)
    #expect(newer.rules(in: host).mapLocal.first?.statusCode == 409)
    #expect(newer.enabled == [rule])
    let older = try await resumed.release(1, replacing: newer)
    #expect(older == pin)
    try await publisher.member(editor.uuidString, role: "revoke")
    await resumed.refresh(team)
    #expect(resumed.state == nil)
  }

  @MainActor
  private final class Connection {
    var online = true
    var messages = 0
  }
}

extension TeamSpaceSyncTests {
  @Test
  func `three replicas converge without rounding large IDs or merging conflicting values`() throws {
    var base = document()
    base.mapLocal[0].responseBody = #"{"number":100,"nested":["문자,열",true],"id":1234567890123456789}"#
    func replacing(_ old: String, _ new: String) -> TeamDocument {
      var edited = base
      edited.mapLocal[0].responseBody = base.mapLocal[0].responseBody?.replacingOccurrences(of: old, with: new)
      return edited
    }
    let a = replacing("100", "200")
    let b = replacing("문자,열", "new")
    let c = replacing("true", "false")
    let ab = try #require(TeamDocument.merge(base: base, local: a, remote: b))
    let ca = try #require(TeamDocument.merge(base: base, local: c, remote: a))
    let abc = try #require(TeamDocument.merge(base: base, local: ab, remote: c))
    #expect(TeamDocument.merge(base: base, local: b, remote: ca) == abc)
    #expect(TeamDocument.merge(base: base, local: abc, remote: ab) == abc)
    #expect(abc.mapLocal[0].responseBody == #"{"number":200,"nested":["new",false],"id":1234567890123456789}"#)
    #expect(TeamDocument.merge(base: base, local: a, remote: replacing("100", "101")) == nil)
    #expect(TeamDocument.merge(base: base, local: a, remote: replacing("nested", "renamed")) == nil)
  }

  @Test
  func `keeping a clean draft and reconnecting after a role downgrade`() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let url = try #require(URL(string: "https://example.invalid"))
    let team = UUID()
    let server = DraftServer(url: url, team: team, document: document())
    var api = try await client(user: editor, backend: url)
    api.send = { try server.respond(to: $0) }
    let journal = TeamDraftJournal(root: root, backend: url, user: editor, host: host)
    let model = TeamSpaceModel(client: api, host: host, root: root)
    try await model.select(team)
    try model.checkpoint()
    #expect(try journal.ids().isEmpty)
    model.keepOffline = true
    try model.checkpoint()
    var disconnected = api
    disconnected.send = { _ in throw URLError(.notConnectedToInternet) }
    let offline = TeamSpaceModel(client: disconnected, host: host, root: root)
    try await offline.load(prefer: team)
    #expect(offline.offline && !offline.dirty && offline.keepOffline)
    offline.draft.mapLocal[0].name = "Private change"
    offline.live = true
    try offline.checkpoint()
    server.role = .viewer
    let restored = TeamSpaceModel(client: api, host: host, root: root)
    try await restored.select(team)
    #expect(restored.incoming?.role == .viewer && !restored.live)
    #expect(restored.draft.mapLocal.first?.name == "Private change")
    try restored.checkpoint()
    #expect(try journal.ids().isEmpty)
    try restored.reload()
    #expect(restored.state?.role == .viewer && !restored.dirty)
    #expect(server.document == model.draft)
  }
}

extension TeamSpaceSyncTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_TEAM_TEST_PORT"] != nil))
  func `editors keep concurrent plain text when reconnecting and share only live carets`() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let raw = try #require(ProcessInfo.processInfo.environment["LENS_TEAM_TEST_PORT"])
    let port = try #require(UInt16(raw))
    let endpoint = try #require(URL(string: "http://127.0.0.1:\(port)"))
    let first = try await client(user: owner, backend: endpoint)
    let second = try await client(user: editor, backend: endpoint)
    let a = TeamSpaceModel(client: first, host: host, root: root)
    let b = TeamSpaceModel(client: second, host: host, root: root)
    try await b.load(prefer: nil)
    var doc = document()
    doc.mapLocal[0].responseContentType = "text/plain"
    doc.mapLocal[0].responseBody = "A🚀Z"
    let rule = doc.mapLocal[0].id
    try await a.create(name: "Concurrent", document: doc)
    let team = try #require(a.state?.id)
    try await a.member(editor.uuidString, role: "editor")
    try await b.select(team)
    let room = try #require(a.state?.cursorRoom)
    try #require(b.state?.cursorRoom == room)
    a.live = true
    b.live = true
    let left = TeamCursors()
    let right = TeamCursors()
    let one = Task { await left.connect(room: room, model: a) }
    let two = Task { await right.connect(room: room, model: b) }
    defer { one.cancel(); two.cancel() }
    for _ in 0 ..< 100 where !left.connected || !right.connected {
      try await Task.sleep(for: .milliseconds(40))
    }
    try #require(left.connected && right.connected)
    left.select(rule: rule, offset: 3)
    for _ in 0 ..< 100 where right.offsets(rule: rule, model: b).isEmpty {
      try await Task.sleep(for: .milliseconds(40))
    }
    #expect(right.offsets(rule: rule, model: b) == [3])
    #expect(left.offsets(rule: rule, model: a).isEmpty)
    left.select(rule: rule, offset: nil)
    for _ in 0 ..< 100 where !right.offsets(rule: rule, model: b).isEmpty {
      try await Task.sleep(for: .milliseconds(40))
    }
    #expect(right.offsets(rule: rule, model: b).isEmpty)
    one.cancel()
    two.cancel()
    var change = doc.mapLocal[0]
    change.responseBody = "A가🚀Z"
    a.updateMock(change)
    left.select(rule: rule, offset: 1)
    #expect(left.outgoing(model: a) == nil)
    b.composingRule = rule
    change.responseBody = "Aㄴ🚀Z"
    b.updateMock(change)
    await b.sendLiveEdits()
    #expect(b.dirty)
    try await a.save()
    #expect(left.outgoing(model: a)?.revision == a.state?.revision)
    await b.refresh(team)
    #expect(b.draft.mapLocal[0].responseBody == "Aㄴ🚀Z")
    b.composingRule = nil
    change.responseBody = "A나🚀Z"
    b.updateMock(change)
    try b.checkpoint()
    let restored = TeamSpaceModel(client: second, host: host, root: root)
    try await restored.select(team)
    try #require(restored.incoming == nil)
    try #require(["A가나🚀Z", "A나가🚀Z"].contains(restored.draft.mapLocal[0].responseBody ?? ""))
    await restored.sendLiveEdits()
    try #require(!restored.dirty)
    await a.refresh(team)
    #expect(a.draft == restored.draft)
    try await a.publish()
    let pin = try await a.release(1, replacing: nil)
    #expect(pin.document == restored.draft)
    var same = a.draft.mapLocal[0]
    let before = try #require(same.responseBody)
    same.responseBody = before + "!"
    a.updateMock(same)
    restored.updateMock(same)
    try await a.save()
    await restored.sendLiveEdits()
    try #require(restored.draft.mapLocal[0].responseBody == before + "!!")
    await restored.sendLiveEdits()
    await a.refresh(team)
    #expect(a.draft == restored.draft)
    #expect(a.draft.mapLocal[0].responseBody == before + "!!")
    let previous = try await a.release(1, replacing: nil)
    #expect(previous.document == pin.document)
    try await a.member(editor.uuidString, role: "viewer")
    await restored.refresh(team)
    #expect(a.state?.cursorRoom != room)
    #expect(restored.state?.cursorRoom == nil)
    #expect(!restored.live)
    let denied = Connection()
    let attempt = Task {
      try await second.shareCursors(room, read: { denied.messages += 1; return nil }, receive: { _ in })
    }
    try await Task.sleep(for: .milliseconds(500))
    attempt.cancel()
    _ = await attempt.result
    #expect(denied.messages == 0)
  }

  @Test
  func `a malformed text layout does not block opening a valid draft`() throws {
    let state = TeamState(id: UUID(), name: "Test", role: .owner, revision: 1, latest: 0, document: document(), members: nil)
    let data = try JSONEncoder().encode(state)
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    object["textRuns"] = ["rule": ["epoch": 1, "runs": [["id": "bad"]], "cuts": []] as [String: Any]]
    let decoded = try JSONDecoder().decode(TeamState.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(decoded.document == state.document)
    #expect(decoded.textRuns == nil)
    object["role"] = "unknown"
    let badRole = try JSONSerialization.data(withJSONObject: object)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(TeamState.self, from: badRole) }
  }

  @Test
  func `large multi-rule history falls back to a document save without losing local text`() throws {
    var doc = TeamDocument()
    var layouts = TeamTextStore.Layouts()
    for _ in 0 ..< 6 {
      var rule = document().mapLocal[0]
      rule.responseContentType = "text/plain"
      rule.responseBody = String(repeating: "둘", count: 512)
      doc.mapLocal.append(rule)
      let runs = Set((0 ..< 512).map { TeamTextSequence.Run(id: UUID(), after: nil, clock: $0, length: 1) })
      layouts[rule.id.uuidString] = .init(epoch: 1, runs: runs, cuts: [])
    }
    var store = TeamTextStore()
    store.restore(doc, layouts: layouts)
    #expect(store.layouts == layouts)
    #expect(store.serverLayouts.isEmpty)
    try doc.validate(publishing: true)
  }

  @Test
  func `carets expire and are scoped to the viewed rule and exact published draft revision`() async throws {
    let url = try #require(URL(string: "https://example.invalid"))
    let api = try await client(user: owner, backend: url)
    let model = TeamSpaceModel(client: api, host: host, root: root)
    model.draft = document()
    let rule = model.draft.mapLocal[0].id
    model.state = TeamState(id: UUID(), name: "Test", role: .owner, revision: 1, latest: 0, document: model.draft, members: nil)
    model.live = true
    let cursors = TeamCursors()
    let now = ContinuousClock.now
    for (id, rev, offset) in [(rule, 1, 2), (rule, 2, 4), (UUID(), 1, 3), (rule, 1, Int.max), (rule, 1, -7)] {
      cursors.receive(.init(session: UUID(), rule: id, revision: rev, offset: offset), now: now)
    }
    #expect(cursors.offsets(rule: rule, model: model) == [2])
    cursors.expire(now: now.advanced(by: .seconds(7)))
    #expect(cursors.offsets(rule: rule, model: model).isEmpty)
  }
}

extension TeamSpaceSyncTests {
  @Test
  func `exact invite route`() throws {
    let token = String(repeating: "a0", count: 32)
    let link = "lens://team/join#\(token)"
    let valid = try #require(URL(string: link))
    let parsed = try #require(TeamInvite(valid))
    #expect(parsed.link == link)
    for value in [
      "lens://auth/callback#\(token)",
      "lens://team/join?token=\(token)",
      "https://team/join#\(token)",
      "lens://other@team/join#\(token)",
      "lens://team/join#\(token.uppercased())",
      String(link.dropLast()),
      link + "0",
    ] {
      let url = try #require(URL(string: value))
      #expect(TeamInvite(url) == nil)
    }
  }

  @Test
  func `an invitation opened before signing in waits for whoever does`() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let personal = try PersistenceManager(database: LensDatabase.makeTemporary())
    let app = withDependencies {
      $0.defaultDatabase = personal.database
    } operation: { AppState(persistence: personal) }
    let link = try #require(URL(string: "lens://team/join#\(String(repeating: "a0", count: 32))"))
    let invite = try #require(TeamInvite(link))

    app.pendingTeamInvite = invite
    app.teamAccountChanged(.restoring, preferences: defaults)
    app.teamAccountChanged(.signedOut, preferences: defaults)
    app.teamAccountChanged(.awaitingEmailOTP, preferences: defaults)
    app.teamAccountChanged(.authenticated(AuthIdentity(userID: owner, sessionID: UUID())), preferences: defaults)
    #expect(app.teamUserID == owner)
    #expect(app.pendingTeamInvite == invite)

    app.teamAccountChanged(.authenticated(AuthIdentity(userID: editor, sessionID: UUID())), preferences: defaults)
    #expect(app.pendingTeamInvite == nil)
  }

  @Test
  func `the invitation in a pasted message is found`() throws {
    let token = String(repeating: "a0", count: 32)
    let other = String(repeating: "b1", count: 32)
    let link = "lens://team/join#\(token)"
    for text in [
      link,
      "  \(link)\n",
      "Join us in Lens: \(link). It works once.",
      "<\(link)|Checkout>",
      "Checkout 팀입니다. \(link)에서 참여하세요.",
      "\(link)\nlens://team/join#\(other)",
    ] {
      let invite = try #require(TeamInvite(in: text))
      #expect(invite.link == link)
    }
    for text in [
      "",
      "Join us in Lens",
      "lens://team/join",
      String(link.dropLast()),
      link + "0",
      link + "Z",
      "https://team/join#\(token)",
      "lens://team/join#\(token.uppercased())",
    ] {
      #expect(TeamInvite(in: text) == nil)
    }
  }

  @Test
  func `a link that launches Lens waits for the session before it asks to sign in`() async throws {
    let app = try teamApp()
    let session = withDependencies {
      $0.authCredentialStore = .init(load: { nil }, save: { _ in }, delete: {
      })
      $0.authAPIClient = .unavailable
      $0.authAccountCache = .noop
      $0.date.now = Date()
      $0.uuid = .incrementing
    } operation: { AuthSessionStore() }
    app.authSessionStore = session

    app.pendingTeamInvite = try invitation()
    try #require(session.state == .restoring)
    #expect(app.inviteStep == nil)

    await session.restore()
    #expect(app.inviteStep == .signIn)
    #expect(session.state == .signedOut)
  }

  @Test
  func `an invitation shows over a team Space too, once nothing covers the window`() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      try? FileManager.default.removeItem(at: root)
      defaults.removePersistentDomain(forName: suite)
    }
    var api = try await client(user: owner, backend: #require(URL(string: "https://example.invalid")))
    api.send = { _ in throw URLError(.notConnectedToInternet) }
    let app = try teamApp()
    let invite = try invitation()

    app.pendingTeamInvite = invite
    app.authSessionStore = api.session
    #expect(app.inviteStep == nil)

    try await signIn(to: app, as: api, preferences: defaults)
    app.authSessionStore = api.session
    #expect(app.inviteStep == .show(invite))

    let model = TeamSpaceModel(client: api, host: host, root: root)
    let shared = document()
    let team = TeamState(id: UUID(), name: "API", role: .owner, revision: 1, latest: 0, document: shared, members: nil)
    model.state = team
    model.draft = shared
    app.teamSpaces = [team]
    let workspace = try TeamWorkspace(model: model, preferences: defaults)
    defer { workspace.close() }
    app.activateTeam(workspace)
    try #require(app.activeSpaceId == team.id)
    #expect(app.inviteStep == .show(invite))

    let window = MainWindowDouble()
    app.mainWindow = window
    window.hasSheet = true
    #expect(app.inviteStep == nil)
    window.hasSheet = false
    #expect(app.inviteStep == .show(invite))

    app.pendingSpaceSwitch = UUID()
    #expect(app.inviteStep == nil)
    app.pendingSpaceSwitch = nil
    #expect(app.inviteStep == .show(invite))

    app.pendingTeamInvite = nil
    #expect(app.inviteStep == nil)
  }

  @Test
  func `joining a team opens it, wherever the link was opened`() throws {
    let app = try teamApp()
    app.isManagingSpaces = true
    let team = joined("Joined Team 1")

    app.teamJoined(team)

    expectNoDifference(app.teamSpaces.map(\.id), [team.id])
    #expect(!app.isManagingSpaces)
    #expect(!ToastCenter.shared.queue.toasts.contains { $0.message == "Joined “Joined Team 1”" })
  }

  @Test
  func `joining while a version runs here only says so, with Open`() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let api = try await client(user: owner, backend: #require(URL(string: "https://example.invalid")))
    let app = try teamApp()
    try await signIn(to: app, as: api, preferences: defaults)
    let pin = try TeamPin(team: UUID(), name: "QA", version: 1, document: document())
    try #require(app.persistence).setTeamPin(pin, space: app.activeSpaceId, user: owner)
    app.readTeamPin()
    try #require(app.teamPin == pin)
    let first = joined("Joined Team 2")
    let second = joined("Joined Team 3")

    app.teamJoined(first)
    expectNoDifference(app.teamSpaces.map(\.id), [])
    let toast = try #require(shownToast("Joined “Joined Team 2”"))
    #expect(toast.actionTitle == "Open")
    ToastCenter.shared.performAction(of: toast.id)
    expectNoDifference(app.teamSpaces.map(\.id), [first.id])

    app.teamJoined(second)
    let late = try #require(shownToast("Joined “Joined Team 3”"))
    app.teamAccountChanged(.authenticated(AuthIdentity(userID: editor, sessionID: UUID())), preferences: defaults)
    ToastCenter.shared.performAction(of: late.id)
    expectNoDifference(app.teamSpaces.map(\.id), [])
  }

  @Test
  func `one button closes the Team Spaces sheet, and it keeps what was edited`() {
    func panelExit(
      dirty: Bool = false,
      saving: Bool = false,
      source: Bool = false,
      canEdit: Bool = true,
    ) -> TeamPanelExit {
      TeamPanelExit(isDirty: dirty, isSaving: saving, showsSource: source, canEdit: canEdit)
    }
    expectNoDifference(panelExit(), .done(isEnabled: true))
    expectNoDifference(panelExit(saving: true), .done(isEnabled: false))
    expectNoDifference(panelExit(source: true), .done(isEnabled: false))
    expectNoDifference(panelExit(dirty: true), .saveOnMac(isEnabled: true))
    expectNoDifference(panelExit(dirty: true, saving: true), .saveOnMac(isEnabled: false))
    expectNoDifference(panelExit(dirty: true, source: true), .done(isEnabled: false))
    expectNoDifference(panelExit(dirty: true, canEdit: false), .done(isEnabled: false))
    expectNoDifference(panelExit(canEdit: false), .done(isEnabled: true))
  }

  @Test(arguments: [(0, "Viewer · 0 versions"), (1, "Viewer · 1 version"), (3, "Viewer · 3 versions")])
  func `the Team Spaces sheet counts the versions`(latest: Int, summary: String) {
    let team = TeamState(
      id: UUID(),
      name: "API",
      role: .viewer,
      revision: 12,
      latest: latest,
      document: nil,
      members: nil,
    )
    expectNoDifference(team.summary, summary)
  }

  private func invitation() throws -> TeamInvite {
    try #require(TeamInvite(in: "lens://team/join#\(String(repeating: "a0", count: 32))"))
  }

  private func joined(_ name: String) -> TeamState {
    TeamState(id: UUID(), name: name, role: .viewer, revision: 1, latest: 1, document: nil, members: nil)
  }

  private func shownToast(_ message: String) -> Toast? {
    ToastCenter.shared.queue.toasts.first { $0.message == message }
  }

  private func teamApp() throws -> AppState {
    let personal = try PersistenceManager(database: LensDatabase.makeTemporary())
    personal.ensureDefaultSpace()
    return withDependencies {
      $0.defaultDatabase = personal.database
      $0.defaultAppStorage = .inMemory
      $0.uuid = .incrementing
      $0.date.now = Date()
    } operation: { AppState(persistence: personal) }
  }

  private func signIn(to app: AppState, as client: TeamSpaceClient, preferences: UserDefaults) async throws {
    app.authSessionStore = nil
    app.teamAccountChanged(client.session.state, preferences: preferences)
    try #require(app.teamUserID == client.user)
    await Task { await app.refreshTeamSpaces() }.value
  }

  @Test
  func `warns before sharing raw credentials`() throws {
    var doc = document()
    #expect(!doc.needsCredentialReview)
    doc.mapLocal[0].responseBody = #"{"access_token":"example"}"#
    #expect(doc.needsCredentialReview)
    #expect(doc.reviewSummary.contains("access_token"))
    doc = document()
    let content = """
      [{"id":"\(UUID())","name":"Orders","requests":[
        {"id":"\(UUID())","name":"Check","method":"GET","url":"https://example.invalid?api_key=example","headers":[]}
      ]}]
      """
    doc.collections = try JSONDecoder().decode([TeamDocument.Collection].self, from: Data(content.utf8))
    #expect(doc.needsCredentialReview)
    #expect(doc.reviewSummary.contains("GET https://example.invalid?api_key=example"))
  }

  @Test
  func `notifications during save trigger one refresh`() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let url = try #require(URL(string: "https://example.invalid"))
    let team = UUID()
    let server = DraftServer(url: url, team: team, document: document())
    var api = try await client(user: owner, backend: url)
    @MainActor
    final class Sink {
      weak var model: TeamSpaceModel?
      var reads = 0
    }
    let sink = Sink()
    api.send = { request in
      let result = try server.respond(to: request)
      let message = try JSONSerialization.jsonObject(with: #require(request.httpBody)) as? [String: Any]
      if message?["action"] as? String == "save" {
        server.document.mapLocal[0].name = "Newer remote edit"
        server.revision += 1
        await sink.model?.refresh(team)
        await sink.model?.refresh(team)
      } else if message?["action"] as? String == "head" {
        sink.reads += 1
      }
      return result
    }
    let model = TeamSpaceModel(client: api, host: host, root: root)
    sink.model = model
    try await model.select(team)
    model.live = true
    model.draft.mapLocal[0].name = "Local edit"
    await model.sendLiveEdits()
    for _ in 0 ..< 100 where model.state?.revision != 3 {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(sink.reads == 1)
    #expect(model.draft == server.document)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_TEAM_TEST_PORT"] != nil))
  func `invite restore transfer leave and delete`() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let raw = try #require(ProcessInfo.processInfo.environment["LENS_TEAM_TEST_PORT"])
    let port = try #require(UInt16(raw))
    let endpoint = try #require(URL(string: "http://127.0.0.1:\(port)"))
    let a = try await client(user: owner, backend: endpoint)
    let b = try await client(user: editor, backend: endpoint)
    let first = TeamSpaceModel(client: a, host: host, root: root)
    let second = TeamSpaceModel(client: b, host: UUID(), root: root)
    try await second.load(prefer: nil)
    try await first.create(name: "Squad", document: document())
    let expired = try await first.invite(editor: false)
    try await first.cancelInvite()
    await #expect(throws: TeamSpaceClient.Failure.invalidInvite) { try await second.previewInvite(expired) }
    let invite = try await first.invite(editor: true)
    let url = try #require(URL(string: invite.link))
    let parsed = try #require(TeamInvite(url))
    let preview = try await second.previewInvite(parsed)
    #expect(preview.name == "Squad" && preview.role == .editor)
    #expect(second.state == nil)
    try await second.join(parsed, preview: preview)
    await first.refresh(preview.id, includeMembers: true)
    #expect(first.state?.members?.first?.id == editor)
    await #expect(throws: TeamSpaceClient.Failure.invalidInvite) { try await second.previewInvite(parsed) }
    second.draft.mapLocal[0].name = "Changed"
    try await second.save()
    let history = try await second.history()
    let old = try #require(history.first)
    #expect(old.author == owner)
    second.live = true
    try await second.restoreDraft(old)
    #expect(!second.live && second.dirty)
    #expect(second.draft == first.draft)
    await first.refresh(preview.id)
    #expect(first.draft.mapLocal[0].name == "Changed")
    try second.reload()
    try await first.transfer(to: editor)
    await second.refresh(preview.id)
    #expect(second.state?.role == .owner && first.state?.role == .editor)
    try await first.removeTeam(named: nil)
    #expect(first.state == nil)
    try await second.removeTeam(named: "Squad")
    #expect(second.state == nil)
  }
}

extension TeamSpaceSyncTests {
  @Test
  func `projection contains only team rows`() async throws {
    let id = UUID()
    let store = try TeamWorkspaceStore(space: Space(id: id, name: "Test", isShared: true))
    let db = store.database
    let original = document()
    try store.install(original, enabled: [])
    let personal = try await db.read { try TeamDocument.seed(space: Space.defaultID, db: $0) }
    #expect(personal == TeamDocument())
    let saved = try await db.read { try TeamDocument.seed(space: id, db: $0, workspace: true) }
    #expect(original == saved)
  }

  @Test
  func `this Mac's devices for a team's rules outlive a change from the team and a relaunch`() async throws {
    let id = UUID()
    let space = Space(id: id, name: "Test", isShared: true)
    let store = try TeamWorkspaceStore(space: space)
    let pro = RuleDevice(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
    var team = document()
    let rule = try #require(team.ruleIDs.first)
    team.folders[rule.uuidString] = "Login/Errors"
    let chosen = TeamRuleDevices(rules: [rule: [pro]], folders: ["Login": [pro]], inherited: [rule: [pro]])

    try store.install(team, enabled: [], devices: chosen)
    try expectNoDifference(store.devices(), chosen)
    let saved = try await store.database.read { try TeamDocument.seed(space: id, db: $0, workspace: true) }
    #expect(saved == team)

    try store.install(team, enabled: [rule], devices: store.devices())
    try expectNoDifference(store.devices(), chosen)

    let relaunched = try TeamWorkspaceStore(space: space)
    let stored = try JSONDecoder().decode(TeamRuleDevices.self, from: JSONEncoder().encode(chosen))
    try relaunched.install(team, enabled: [], devices: stored)
    try expectNoDifference(relaunched.devices(), chosen)
  }

  @Test
  func `a rule keeps the devices it had from a folder that somebody renames`() throws {
    let space = Space(id: UUID(), name: "Test", isShared: true)
    let store = try TeamWorkspaceStore(space: space)
    let pro = RuleDevice(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
    var team = document()
    let rule = try #require(team.ruleIDs.first)
    team.folders[rule.uuidString] = "Login/Errors"
    try store.install(team, enabled: [rule], devices: TeamRuleDevices(folders: ["Login": [pro]]))
    let chosen = try store.devices()
    expectNoDifference(chosen, TeamRuleDevices(folders: ["Login": [pro]], inherited: [rule: [pro]]))

    team.folders[rule.uuidString] = "Sign in/Errors"
    try store.install(team, enabled: [rule], devices: chosen)
    try expectNoDifference(store.devices(), TeamRuleDevices(rules: [rule: [pro]]))

    let relaunched = try TeamWorkspaceStore(space: space)
    try relaunched.install(team, enabled: [rule], devices: chosen)
    try expectNoDifference(relaunched.devices(), TeamRuleDevices(rules: [rule: [pro]]))
  }

  @Test
  func `a change from the team keeps a request's auth setting and unchecked rows`() async throws {
    let id = UUID()
    let store = try TeamWorkspaceStore(space: Space(id: id, name: "Test", isShared: true))
    let request = UUID()
    let content = """
      [{"id":"\(UUID())","name":"Orders","requests":[
        {"id":"\(request)","name":"Search","method":"GET","url":"https://example.invalid/s","headers":[]}
      ]}]
      """
    var team = document()
    team.collections = try JSONDecoder().decode([TeamDocument.Collection].self, from: Data(content.utf8))
    try store.install(team, enabled: [])
    let unchecked = UncheckedRows(parameters: [UncheckedRows.Pair(position: 0, text: "page=1")])
    try await store.database.write { db in
      try RequestAuthStore.setAuth(.bearer(token: "{{token}}"), forRequest: request, db: db)
      try RequestUncheckedStore.setRows(unchecked, forRequest: request, db: db)
    }

    team.collections[0].requests[0].name = "Search orders"
    try store.install(team, enabled: [])
    let kept = try await store.database.read { db in
      try (
        SavedRequest.find(request).fetchOne(db)?.name,
        RequestAuthStore.auth(forRequest: request, db: db),
        RequestUncheckedStore.rows(forRequest: request, db: db),
      )
    }
    #expect(kept.0 == "Search orders")
    #expect(kept.1 == .bearer(token: "{{token}}"))
    expectNoDifference(kept.2, unchecked)
  }

  @Test
  func `a team space takes its role from the team`() throws {
    let personal = try PersistenceManager(database: LensDatabase.makeTemporary())
    let app = withDependencies {
      $0.defaultDatabase = personal.database
    } operation: { AppState(persistence: personal) }
    let team = TeamState(id: UUID(), name: "Test", role: .viewer, revision: 1, latest: 0, document: nil, members: nil)
    app.teamSpaces = [team]
    #expect(app.spaceAccess(for: team.id) == .viewer)
  }

  @Test
  func `a rule isn't called deleted before the teams opened on this Mac are listed again`() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      try? FileManager.default.removeItem(at: root)
      defaults.removePersistentDomain(forName: suite)
    }
    let backend = try #require(URL(string: "https://example.invalid"))
    var api = try await client(user: owner, backend: backend)
    let model = TeamSpaceModel(client: api, host: host, root: root)
    let shared = document()
    model.state = TeamState(id: UUID(), name: "API", role: .owner, revision: 1, latest: 0, document: shared, members: nil)
    model.draft = shared
    try TeamWorkspace(model: model, preferences: defaults).close()
    let rule = try #require(shared.mapLocal.first).id

    let personal = try PersistenceManager(database: LensDatabase.makeTemporary())
    let app = withDependencies {
      $0.defaultDatabase = personal.database
    } operation: { AppState(persistence: personal) }
    #expect(app.rulePlaces([rule]) == [rule: .deleted])
    app.teamAccountChanged(api.session.state, preferences: defaults)
    #expect(app.rulePlaces([rule]) == [rule: .otherSpace])

    api.send = { _ in throw URLError(.notConnectedToInternet) }
    await app.refreshTeamSpaces(with: api)
    #expect(app.rulePlaces([rule]) == [rule: .otherSpace])

    let answer = try #require(HTTPURLResponse(url: backend, statusCode: 200, httpVersion: nil, headerFields: nil))
    api.send = { _ in (Data("[]".utf8), answer) }
    await app.refreshTeamSpaces(with: api)
    #expect(app.rulePlaces([rule]) == [rule: .deleted])

    app.teamAccountChanged(.authenticated(AuthIdentity(userID: editor, sessionID: UUID())), preferences: defaults)
    #expect(app.rulePlaces([rule]) == [rule: .deleted])
  }

  @Test
  func `Undo puts back a team's request and rule that hold a reviewed credential`() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      try? FileManager.default.removeItem(at: root)
      defaults.removePersistentDomain(forName: suite)
    }
    var api = try await client(user: owner, backend: #require(URL(string: "https://example.invalid")))
    api.send = { _ in throw URLError(.notConnectedToInternet) }
    let request = UUID()
    var shared = document()
    shared.mapLocal[0].responseBody = #"{"token":"reviewed"}"#
    shared.collections = try JSONDecoder().decode([TeamDocument.Collection].self, from: Data(
      #"""
      [{"id": "\#(UUID())", "name": "API", "requests": [{
        "id": "\#(request)", "name": "Login", "method": "POST", "url": "https://example.com/login",
        "headers": [], "body": "{\"token\":\"reviewed\"}"
      }]}]
      """#.utf8
    ))
    try #require(shared.needsCredentialReview)
    let model = TeamSpaceModel(client: api, host: host, root: root)
    let team = TeamState(id: UUID(), name: "API", role: .owner, revision: 1, latest: 0, document: shared, members: nil)
    model.state = team
    model.draft = shared

    let personal = try PersistenceManager(database: LensDatabase.makeTemporary())
    personal.ensureDefaultSpace()
    let app = withDependencies {
      $0.defaultDatabase = personal.database
      $0.defaultAppStorage = .inMemory
      $0.uuid = .incrementing
      $0.date.now = Date()
    } operation: { AppState(persistence: personal) }
    app.teamAccountChanged(api.session.state, preferences: defaults)
    app.teamSpaces = [team]
    let undoManager = UndoManager()
    for undo in [app.collectionsUndo, app.rulesUndo] {
      undo.scopeChanged(to: team.id)
      undo.pageShown(UUID(), undoManager: undoManager)
    }

    let first = try TeamWorkspace(model: model, preferences: defaults)
    defer { first.close() }
    app.activateTeam(first)
    let loading = app.appStore.send(.collections(.task))
    defer { loading.cancel() }
    try await wait { !app.appStore.collections.library.requests.isEmpty }
    await app.appStore.send(.collections(.deleteRequestButtonTapped(request))).finish()
    try #require(model.draft.collections.first?.requests == [])
    let rule = shared.mapLocal[0].id
    try #require(await app.deleteRules(.rule(rule), inSpace: team.id))
    try #require(model.draft.mapLocal.isEmpty)

    undoManager.undo()
    try await wait { !model.draft.mapLocal.isEmpty }
    #expect(model.draft.mapLocal == shared.mapLocal)

    let second = try TeamWorkspace(model: model, preferences: defaults)
    defer { second.close() }
    app.activateTeam(second)
    undoManager.undo()
    try await wait { model.draft.collections.first?.requests.isEmpty == false }
    #expect(model.draft == shared)
    #expect(app.appStore.collections.alert == nil)
  }

  private func wait(until isDone: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !isDone(), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(isDone())
  }

  private func delivered(_ model: TeamSpaceModel) async throws {
    for _ in 0 ..< 150 where model.saving || model.dirty {
      try await Task.sleep(for: .milliseconds(40))
    }
    try #require(!model.dirty && !model.saving)
    try #require(model.error == nil)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["LENS_TEAM_TEST_PORT"] != nil))
  func `regular saves sync but switches and personal rows stay private`() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      try? FileManager.default.removeItem(at: root)
      defaults.removePersistentDomain(forName: suite)
    }
    let raw = try #require(ProcessInfo.processInfo.environment["LENS_TEAM_TEST_PORT"])
    let port = try #require(UInt16(raw))
    let endpoint = try #require(URL(string: "http://127.0.0.1:\(port)"))
    let first = try await client(user: owner, backend: endpoint)
    let second = try await client(user: editor, backend: endpoint)
    let publisher = TeamSpaceModel(client: first, host: host, root: root)
    let peer = TeamSpaceModel(client: second, host: host, root: root)
    try await peer.load(prefer: nil)
    let original = document()
    try await publisher.create(name: "Checkout", document: original)
    try await publisher.member(editor.uuidString, role: "editor")
    let team = try #require(publisher.state?.id)
    try await peer.select(team)
    try #require(peer.state?.id == team && publisher.state?.id == team)
    let workspace = try TeamWorkspace(model: publisher, preferences: defaults)
    let other = try TeamWorkspace(model: peer, preferences: defaults)
    defer { workspace.close(); other.close() }
    let personal = try PersistenceManager(database: LensDatabase.makeTemporary())
    personal.ensureDefaultSpace()
    try personal.replaceMapLocalRules(original.mapLocal, forSpace: Space.defaultID)
    let app = withDependencies {
      $0.defaultDatabase = personal.database
      $0.uuid = .incrementing
      $0.date.now = Date()
    } operation: { AppState(persistence: personal) }
    app.teamAccountChanged(first.session.state)
    app.teamSpaces = try [#require(publisher.state)]
    app.activateTeam(workspace)
    try #require(app.activeSpaceId == team)
    try #require(app.appStore.collections.spaceId == team)
    let revision = publisher.state?.revision
    let theme = ThemeManager.ThemeSnapshot(
      coordinateSpace: "centered",
      dots: [.init(baseHex: "#EF8C62", x: -0.2, y: 0.1, shade: 1, mode: nil)],
      intensity: 0.7,
      noise: 0.2,
      activeDotIndex: 0,
    )
    #expect(app.canEditTheme(for: team))
    app.storeTheme(theme, for: team)
    #expect(app.theme(for: team) == theme)
    #expect(app.spaceStore.spaceThemes[team] == nil)
    #expect(other.themes[team] == nil)
    let otherServer = TeamThemePreferences(preferences: defaults, server: "https://other.example", user: owner)
    #expect(otherServer[team] == nil)
    #expect(workspace.themes[UUID()] == nil)
    #expect(!publisher.dirty && publisher.state?.revision == revision)
    var rules = original.mapLocal
    rules[0].isEnabled = true
    try #require(await app.replaceMapLocalRules(rules, forSpace: team))
    #expect(app.coordinator.mapLocalEngine.rules.first?.isEnabled == true)
    #expect(!publisher.dirty && publisher.state?.revision == revision)
    rules[0].name = "Edited on owner"
    try #require(await app.replaceMapLocalRules(rules, forSpace: team))
    try await delivered(publisher)
    await other.refresh()
    var received = try other.persistence.reloadMapLocalRules(forSpace: team)
    try #require(received.first?.name == rules[0].name)
    #expect(received.first?.isEnabled == false)
    #expect(publisher.draft.mapLocal.first?.isEnabled == false)
    #expect(try personal.reloadMapLocalRules(forSpace: Space.defaultID) == original.mapLocal)

    app.appStore.send(.collections(.newCollectionButtonTapped))
    let collection = try #require(app.appStore.collections.collectionEditor?.id)
    await app.appStore.send(.collections(.collectionNameCommitted(id: collection, name: "Orders"))).finish()
    try await delivered(publisher)
    try #require(publisher.draft.collections.first?.name == "Orders")
    let request = RepeatableRequest(id: UUID(), source: .new, name: "GET", method: "GET", urlString: "https://example.com")
    let save = SaveRequestWrite(
      request: request,
      name: "Lookup",
      destination: .existing(collection),
      spaceID: team,
      requestID: UUID(),
      newCollectionID: UUID(),
      createdAt: 0,
      wasWritten: false,
    )
    _ = try await workspace.writer.write(.saveRequest(save))
    let headers = [OrderedRequestHeader(name: "X-Team", value: "test")]
    _ = try await workspace.writer.write(.setCollectionHeaders(id: collection, headers: headers, spaceID: team))
    try await delivered(publisher)
    let before = publisher.state?.revision
    await #expect(throws: TeamDocument.Issue.self) {
      _ = try await workspace.writer.write(.setCollectionHeaders(
        id: collection,
        headers: [.init(name: "Authorization", value: "Bearer private")],
        spaceID: team,
      ))
    }
    let committed = try await workspace.persistence.database.read { db in
      try CollectionHeaderStore.headers(forCollection: collection, db: db)
    }
    #expect(committed == headers)
    #expect(publisher.state?.revision == before && !publisher.dirty)
    await other.refresh()
    #expect(peer.draft.collections.first?.headers == headers)
    #expect(peer.draft.collections.first?.requests.first?.name == "Lookup")
    var edited = request
    edited.urlString = "https://example.com/updated"
    _ = try await other.writer.write(.updateSavedRequest(id: save.requestID, request: edited, spaceID: team))
    _ = try await other.writer.write(.renameCollection(id: collection, name: "Renamed", spaceID: team))
    try await delivered(peer)
    await workspace.refresh()
    #expect(publisher.draft.collections.first?.name == "Renamed")
    #expect(publisher.draft.collections.first?.requests.first?.url == edited.urlString)
    #expect(try workspace.persistence.reloadMapLocalRules(forSpace: team).first?.isEnabled == true)
    let reopened = try TeamWorkspace(model: publisher, preferences: defaults)
    #expect(try reopened.persistence.reloadMapLocalRules(forSpace: team).first?.isEnabled == true)
    #expect(reopened.themes[team] == theme)
    reopened.close()
    let otherMacID = UUID().uuidString
    let otherMac = try #require(UserDefaults(suiteName: otherMacID))
    defer { otherMac.removePersistentDomain(forName: otherMacID) }
    let another = try TeamWorkspace(model: publisher, preferences: otherMac)
    #expect(try another.persistence.reloadMapLocalRules(forSpace: team).first?.isEnabled == false)
    #expect(another.themes[team] == nil)
    another.close()

    try await publisher.member(editor.uuidString, role: "viewer")
    await other.refresh()
    try #require(other.access == .viewer)
    let viewerRevision = peer.state?.revision
    var viewerTheme = theme
    viewerTheme.intensity = 0.35
    other.themes[team] = viewerTheme
    #expect(other.themes[team] == viewerTheme && workspace.themes[team] == theme)
    #expect(peer.state?.revision == viewerRevision && !peer.dirty)
    received[0].isEnabled = true
    try other.persistence.replaceMapLocalRules(received, forSpace: team)
    try other.rulesCommitted()
    #expect(!peer.dirty)
    await #expect(throws: WorkspaceMutationError.self) {
      _ = try await other.writer.write(.deleteCollection(id: collection, spaceID: team))
    }
    try await publisher.member(editor.uuidString, role: "revoke")
    await other.refresh()
    #expect(other.access == .unavailable)
    _ = try await workspace.writer.write(.deleteCollection(id: collection, spaceID: team))
    app.requestSpaceSwitch(to: Space.defaultID)
    for _ in 0 ..< 100 where app.activeSpaceId == team {
      try await Task.sleep(for: .milliseconds(40))
    }
    try #require(!publisher.dirty && publisher.state?.document?.collections.isEmpty == true)
    #expect(app.activeSpaceId == Space.defaultID)
    #expect(app.coordinator.mapLocalEngine.rules == original.mapLocal)
  }
}

extension TeamSpaceSyncTests {
  private func team(_ role: TeamState.Role, members: [TeamState.Member]? = nil, people: [TeamState.Person]? = nil) -> TeamState {
    var state = TeamState(
      id: UUID(),
      name: "API",
      role: role,
      revision: 1,
      latest: 0,
      document: document(),
      members: members,
    )
    state.people = people
    return state
  }

  private func id(_ start: String) throws -> UUID {
    try #require(UUID(uuidString: "\(start)0000-0000-4000-8000-000000000000"))
  }

  @Test
  func `people go by their names, and by the start of their ID where a name doesn't tell`() throws {
    let (mina, other, nameless, gone) = try (id("1A2B"), id("3C4D"), id("5E6F"), id("7A8B"))
    let people: [TeamState.Person] = [
      .init(id: owner, role: .owner, name: "Jun", emoji: "🦊"),
      .init(id: mina, role: .editor, name: "Mina"),
      .init(id: other, role: .viewer, name: "mina"),
      .init(id: nameless, role: .viewer),
    ]
    let roster = try #require(TeamRoster(team(.owner, people: people), user: owner))
    #expect(roster.people.map { TeamRoster.name(of: $0.id, in: roster) } == ["Jun", "Mina · 1A2B", "mina · 3C4D", "Member 5E6F"])
    #expect(TeamRoster.name(of: gone, in: roster) == "Member 7A8B")
    #expect(TeamRoster.name(of: gone, in: nil) == "Member 7A8B")
  }

  @Test
  func `a server without names still lists the members to the owner`() throws {
    let member = try id("1A2B")
    let roster = try #require(TeamRoster(team(.owner, members: [.init(id: member, role: .editor)]), user: owner))
    #expect(roster.people == [.init(id: owner, role: .owner), .init(id: member, role: .editor)])
    #expect(roster.people.map { TeamRoster.name(of: $0.id, in: roster) } == ["You", "Member 1A2B"])
    #expect(TeamRoster(team(.viewer), user: editor) == nil)
    #expect(TeamRoster(team(.owner), user: owner) == nil)
  }

  @Test
  func `a name Lens can't read doesn't keep the team from opening`() throws {
    let state = team(.owner, people: [.init(id: owner, role: .owner, name: "Jun")])
    let data = try JSONEncoder().encode(state)
    #expect(try JSONDecoder().decode(TeamState.self, from: data).people == state.people)
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    object["people"] = [["id": "bad"]]
    let decoded = try JSONDecoder().decode(TeamState.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(decoded.people == nil && decoded.document == state.document)
  }

  @Test
  func `a name goes to the server on one line and no longer than it keeps`() {
    #expect(LensProfile(name: "  Mina\nKim ", emoji: "🦊").cleaned == LensProfile(name: "Mina Kim", emoji: "🦊"))
    #expect(LensProfile(name: "a\u{202E}b").cleaned.name == "ab")
    #expect(LensProfile(name: String(repeating: "가", count: 50)).cleaned.name?.count == 40)
    #expect(LensProfile(name: String(repeating: "👨‍👩‍👧‍👦", count: 6)).cleaned.name == String(repeating: "👨‍👩‍👧‍👦", count: 5))
    #expect(LensProfile(name: " \n ", emoji: "🦊").cleaned == LensProfile())
  }

  @Test
  func `the name is read and kept for the person who is signed in`() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let url = try #require(URL(string: "https://example.invalid"))
    var api = try await client(user: owner, backend: url)
    let personal = try PersistenceManager(database: LensDatabase.makeTemporary())
    let app = withDependencies {
      $0.defaultDatabase = personal.database
    } operation: { AppState(persistence: personal) }
    app.teamAccountChanged(api.session.state, preferences: defaults)

    api.send = { _ in try (Data(#"{"code":"42501","message":"no_access"}"#.utf8), response(403, url)) }
    await app.refreshProfile(with: api)
    #expect(app.profile == nil && !app.needsProfileName)

    api.send = { _ in try (Data(#"{"name":null,"emoji":null}"#.utf8), response(200, url)) }
    await app.refreshProfile(with: api)
    #expect(app.profile == LensProfile() && app.needsProfileName)

    api.send = { request in
      let sent = try #require(request.httpBody)
      let body = try #require(JSONSerialization.jsonObject(with: sent) as? [String: Any])
      #expect(body["action"] as? String == "profile_save")
      #expect(body["payload"] as? [String: String] == ["name": "Mina", "emoji": "🦊"])
      return try (Data(#"{"name":"Mina","emoji":"🦊"}"#.utf8), response(200, url))
    }
    try await app.saveProfile(LensProfile(name: " Mina ", emoji: "🦊"), with: api)
    #expect(app.profile == LensProfile(name: "Mina", emoji: "🦊") && !app.needsProfileName)

    app.teamAccountChanged(.authenticated(AuthIdentity(userID: editor, sessionID: UUID())), preferences: defaults)
    #expect(app.profile == nil)
  }

  @Test
  func `a new name shows in the open team at once`() async throws {
    let url = try #require(URL(string: "https://example.invalid"))
    let model = try await TeamSpaceModel(client: client(user: owner, backend: url), host: host, root: root)
    let other = TeamState.Person(id: editor, role: .editor, name: "Jun")
    model.state = team(.owner, people: [.init(id: owner, role: .owner), other])
    model.showOwnName(LensProfile(name: "Mina", emoji: "🦊"))
    #expect(model.state?.people == [.init(id: owner, role: .owner, name: "Mina", emoji: "🦊"), other])
  }
}

private func response(_ status: Int, _ url: URL) throws -> URLResponse {
  try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
}
