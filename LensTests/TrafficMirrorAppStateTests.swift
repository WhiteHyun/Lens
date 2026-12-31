import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import NIOCore
import NIOPosix
import ProxyEngine
import Testing
@testable import Lens

@MainActor
struct TrafficMirrorAppStateTests {
  @Test
  func `the mirror follows the core and loads bodies when asked`() async throws {
    let appState = AppState()
    let core = appState.coordinator.trafficStore
    let id = UUID()
    try core.recordNewRequest(
      id: id,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/items")),
      host: "api.example.com",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: .now,
    )
    core.recordResponse(
      transactionId: id,
      statusCode: 200,
      statusMessage: "OK",
      headers: [("Content-Type", "application/json")],
      body: Data("[1,2,3]".utf8),
    )
    for _ in 0 ..< 500 where appState.trafficMirror.transaction(byId: id)?.statusCode != 200 {
      await Task.yield()
    }
    let row = try #require(appState.trafficMirror.transaction(byId: id))
    #expect(row.statusCode == 200)
    #expect(!row.bodiesLoaded)
    #expect(row.responseBody == nil)

    await appState.loadBodies(of: row)
    #expect(row.bodiesLoaded)
    #expect(row.responseBody == Data("[1,2,3]".utf8))
  }

  @Test
  func `the queue mirror shows a paused request until the core drops it`() async throws {
    let appState = AppState()
    let core = appState.coordinator
    let id = UUID()
    let future = core.breakpointEngine.publishInterception(
      interceptionId: id,
      transactionId: UUID(),
      phase: .request,
      rule: BreakpointRule(name: "Pause orders"),
      method: "POST",
      url: "https://api.example.com/v1/orders",
      headers: [],
      body: Data("{}".utf8),
      eventLoop: MultiThreadedEventLoopGroup.singleton.next(),
    )
    for _ in 0 ..< 500 where appState.breakpointMirror.activeInterceptions.isEmpty {
      await Task.yield()
    }
    #expect(appState.breakpointMirror.activeInterceptions.map(\.id) == [id])

    core.dropInterception(id)
    for _ in 0 ..< 500 where !appState.breakpointMirror.activeInterceptions.isEmpty {
      await Task.yield()
    }
    #expect(appState.breakpointMirror.activeInterceptions.isEmpty)
    await #expect(throws: BreakpointError.self) { try await future.get() }
  }

  @Test
  func `the core reads the active Space's rules from the database when told they changed`() throws {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let core = appState.coordinator
    #expect(core.readsRulesFromDatabase)

    let rule = BreakpointRule(name: "Pause checkout")
    _ = try persistence.replaceBreakpointRules([rule], forSpace: Space.defaultID)
    #expect(core.breakpointEngine.rules.isEmpty)

    core.rulesChanged(inSpace: Space.defaultID)
    #expect(core.breakpointEngine.rules.map(\.id) == [rule.id])
  }
}
