import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import Testing

@MainActor
struct TeamSpaceTests {
  @Test
  func `live rules follow signed in user even without personal database`() throws {
    let user = UUID()
    let rule = BreakpointRule(name: "Checkout")
    let snapshot = TeamWorkspaceRules(
      user: user,
      space: UUID(),
      breakpoints: [rule],
      mapLocal: [],
      rewrite: [],
      inactive: [rule.id],
      devices: [rule.id: [RuleDevice(address: "192.168.0.12")]],
    )
    defer { ClientProcessResolver.shared.answersEveryLookup = false }
    let wire = try JSONEncoder().encode(snapshot)
    let core = ProxyCoordinator()
    core.setTeamWorkspaceRules(snapshot)
    #expect(core.breakpointEngine.rules.isEmpty)
    core.setTeamUser(user)
    try core.setTeamWorkspaceRules(JSONDecoder().decode(TeamWorkspaceRules.self, from: wire))
    #expect(core.breakpointEngine.rules == [rule])
    #expect(core.breakpointEngine.inactiveRuleIDs == [rule.id])
    #expect(core.breakpointEngine.deviceTargets == RuleDeviceTargets([rule.id: [.device("192.168.0.12")]]))
    core.setTeamUser(nil)
    core.setTeamWorkspaceRules(snapshot)
    #expect(core.breakpointEngine.rules.isEmpty)
    #expect(core.breakpointEngine.inactiveRuleIDs.isEmpty)
  }

  @Test
  func `concurrent insertions survive but deletion racing an edit conflicts`() {
    let existing = BreakpointRule(isEnabled: false, name: "Start")
    let a = BreakpointRule(isEnabled: false, name: "A")
    let b = BreakpointRule(isEnabled: false, name: "B")
    var base = TeamDocument()
    base.breakpoints = [existing]
    var mine = base
    var theirs = base
    mine.breakpoints.append(a)
    theirs.breakpoints.append(b)
    #expect(TeamDocument.merge(base: base, local: mine, remote: theirs)?.breakpoints == [existing, b, a])
    mine.breakpoints.removeFirst()
    theirs.breakpoints[0].name = "Edited"
    #expect(TeamDocument.merge(base: base, local: mine, remote: theirs) == nil)
  }

  @Test
  func `pin survives draft changes and is scoped to the mac account and space`() throws {
    let database = try LensDatabase.makeTemporary()
    let host = Space.defaultID
    let a = UUID()
    let b = UUID()
    let team = UUID()
    let source = MapLocalRule(
      name: "Checkout",
      matchPattern: "*checkout*",
      responseSource: .inlineBody,
      responseBody: "{}",
      responseContentType: "application/json",
    )
    try database.write { db in
      try MapLocalRuleRecord.insert { MapLocalRuleRecord(from: source, sortOrder: 0) }.execute(db)
    }
    var draft = try database.read { db in try TeamDocument.seed(space: host, db: db) }
    #expect(!draft.mapLocal[0].isEnabled)
    var v1 = try TeamPin(team: team, name: "Payment", version: 1, document: draft)
    v1.enabled.insert(source.id)
    let first = v1
    try database.write { db in try TeamPin.set(first, space: host, user: a, db: db) }
    let core = ProxyCoordinator()
    core.readRules(from: database)
    core.setTeamUser(a)
    core.rulesChanged(inSpace: host)
    draft.mapLocal[0].statusCode = 409
    let v2 = try TeamPin(team: team, name: "Payment", version: 2, document: draft, replacing: v1)
    #expect(v2.enabled == [source.id])
    #expect(try TeamPin(team: UUID(), name: "Other", version: 1, document: draft, replacing: v1).enabled.isEmpty)
    try database.write { db in
      try MapLocalRuleRecord.delete().execute(db)
    }
    core.rulesChanged(inSpace: host)
    #expect(core.mapLocalEngine.rules == [source])
    core.setTeamUser(b)
    #expect(core.mapLocalEngine.rules.isEmpty)
    core.setTeamUser(a)
    try database.write { db in try TeamPin.set(v2, space: host, user: a, db: db) }
    core.rulesChanged(inSpace: host)
    #expect(core.mapLocalEngine.rules.first?.statusCode == 409)
    core.rulesChanged(inSpace: UUID())
    #expect(core.mapLocalEngine.rules.isEmpty)
    try database.write { db in try TeamPin.set(first, space: host, user: a, db: db) }
    core.rulesChanged(inSpace: host)
    #expect(core.mapLocalEngine.rules == [source])
    try database.write { db in try TeamPin.set(nil, space: host, user: a, db: db) }
    core.rulesChanged(inSpace: host)
    #expect(core.mapLocalEngine.rules.isEmpty)
  }

  @Test
  func `validation separates incomplete drafts from runnable releases`() throws {
    var draft = TeamDocument()
    draft.mapLocal = [MapLocalRule(
      isEnabled: false,
      name: "Failure",
      responseSource: .inlineBody,
      responseBody: "{",
      responseContentType: "application/json",
    )]
    try draft.validate(publishing: false)
    #expect(throws: TeamDocument.Issue.self) { try draft.validate(publishing: true) }
    draft.mapLocal[0].responseBody = "{}"
    draft.mapLocal[0].localPath = "/tmp/body"
    #expect(throws: TeamDocument.Issue.self) { try draft.validate(publishing: false) }
    draft.mapLocal[0].localPath = ""
    draft.mapLocal[0].responseHeaders = [("Set-Cookie", "session=secret")]
    #expect(throws: TeamDocument.Issue.self) { try draft.validate(publishing: false) }
    draft.mapLocal[0].responseHeaders = []
    draft.mapLocal.append(draft.mapLocal[0])
    #expect(throws: TeamDocument.Issue.self) { try draft.validate(publishing: false) }
  }
}

extension TeamSpaceTests {
  @Test
  func `independent body edits converge and competing values stay unresolved`() throws {
    var base = TeamDocument()
    base.mapLocal = [MapLocalRule(
      isEnabled: false,
      name: "Checkout",
      responseSource: .inlineBody,
      responseBody: #"{"name":"결제","status":200}"#,
      responseContentType: "application/json",
    )]
    var first = base
    var second = base
    first.mapLocal[0].responseBody = #"{"name":"취소","status":200}"#
    first.mapLocal[0].name = "Cancelled"
    second.mapLocal[0].responseBody = #"{"name":"결제","status":409}"#
    second.mapLocal[0].statusCode = 409
    let merged = try #require(TeamDocument.merge(base: base, local: first, remote: second))
    #expect(merged == TeamDocument.merge(base: base, local: second, remote: first))
    #expect(merged.mapLocal[0].responseBody == #"{"name":"취소","status":409}"#)
    #expect(merged.mapLocal[0].name == "Cancelled")
    #expect(merged.mapLocal[0].statusCode == 409)
    first.mapLocal[0].responseBody = #"{"name":"결제","status":503}"#
    #expect(TeamDocument.merge(base: base, local: first, remote: second) == nil)
    #expect(TeamDocument.merge(base: base, local: first, remote: first) == first)
    first.mapLocal[0].responseBody = #"{"name":"결제","status":400}"#
    second.mapLocal[0].responseBody = #"{"name":"결제","status":201}"#
    #expect(TeamDocument.merge(base: base, local: first, remote: second) == nil)
    base.mapLocal[0].responseBody = #"{"note":"a,b"}"#
    first.mapLocal[0].responseBody = #"{"note":"A,b"}"#
    second.mapLocal[0].responseBody = #"{"note":"a,B"}"#
    #expect(TeamDocument.merge(base: base, local: first, remote: second) == nil)
  }
}

extension TeamSpaceTests {
  @Test
  func `personal space seeds one release with collections and no credential values`() throws {
    let database = try LensDatabase.makeTemporary()
    let space = UUID()
    let user = UUID()
    let collection = SavedRequestCollection(id: UUID(), spaceId: space, name: "Login", sortOrder: 0, createdAtTimeInterval: 0)
    let request = try SavedRequest(
      id: UUID(),
      collectionId: collection.id,
      name: "Confirm",
      method: "POST",
      urlString: "https://example.invalid/confirm",
      headersData: JSONEncoder().encode([OrderedRequestHeader(
        name: "Authorization",
        value: "Bearer {{token}}",
      )]),
      bodyData: Data("{}".utf8),
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    try database.write { db in
      try SpaceRecord.insert { SpaceRecord(from: Space(id: space, name: "Test", sortOrder: 1)) }.execute(db)
      try SavedRequestCollection.insert { collection }.execute(db)
      try SavedRequest.insert { request }.execute(db)
      try CollectionHeaderStore.setHeaders(
        [.init(name: "Accept", value: "application/json")],
        forCollection: collection.id,
        db: db,
      )
      try RequestUncheckedStore.setRows(
        UncheckedRows(headers: [UncheckedRows.Header(position: 1, name: "X-Debug", value: "fixture")]),
        forRequest: request.id,
        db: db,
      )
    }
    let doc = try database.read { db in try TeamDocument.seed(space: space, db: db) }
    let copy = try #require(doc.collections.first?.requests.first?.copy)
    #expect(copy.headers.map(\.name) == ["Accept", "Authorization"])
    #expect(copy.source == .new)
    #expect(copy.auth == nil)
    #expect(copy.unchecked.isEmpty)
    #expect(copy.body == request.bodyData)
    let pin = try TeamPin(team: UUID(), name: "API", version: 1, document: doc)
    try database.write { db in try TeamPin.set(pin, space: space, user: user, db: db) }
    let loaded = try database.read { db in try TeamPin.read(space: space, user: user, db: db) }
    #expect(loaded == pin)
    var invalid = doc
    invalid.collections[0].requests[0].headers[1].value = "Bearer fixture"
    #expect(throws: TeamDocument.Issue.self) { try invalid.validate(publishing: false) }
  }
}
