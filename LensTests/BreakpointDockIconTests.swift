import CustomDump
import Foundation
import LensCoreKit
import NIOCore
import NIOPosix
import ProxyEngine
import Testing
@testable import Lens

@MainActor
struct BreakpointDockIconTests {
  @Test(arguments: [
    (waiting: 0, isLensInFront: false, badge: nil),
    (waiting: 1, isLensInFront: false, badge: "1"),
    (waiting: 23, isLensInFront: false, badge: "23"),
    (waiting: 23, isLensInFront: true, badge: nil),
  ])
  func `the number shows while Lens isn't in front`(waiting: Int, isLensInFront: Bool, badge: String?) {
    let notice = BreakpointDockNotice(waiting: waiting, waitsForPerson: waiting > 0, isLensInFront: isLensInFront)
    #expect(notice.badge == badge)
  }

  @Test(arguments: [
    (from: 0, to: 1, waitsForPerson: true, isLensInFront: false, bounces: true),
    (from: 1, to: 2, waitsForPerson: true, isLensInFront: false, bounces: false),
    (from: 2, to: 1, waitsForPerson: true, isLensInFront: false, bounces: false),
    (from: 0, to: 1, waitsForPerson: false, isLensInFront: false, bounces: false),
    (from: 0, to: 1, waitsForPerson: true, isLensInFront: true, bounces: false),
  ])
  func `the icon bounces once, as the first request starts waiting`(
    from: Int,
    to: Int,
    waitsForPerson: Bool,
    isLensInFront: Bool,
    bounces: Bool,
  ) {
    let before = BreakpointDockNotice(
      waiting: from,
      waitsForPerson: from > 0 && waitsForPerson,
      isLensInFront: isLensInFront,
    )
    let after = BreakpointDockNotice(waiting: to, waitsForPerson: waitsForPerson, isLensInFront: isLensInFront)
    #expect(after.bounces(after: before) == bounces)
  }

  @MainActor
  private final class Dock {
    var log: [String] = []
    lazy var icon: BreakpointDockIcon = .init(
      showBadge: { [weak self] in self?.log.append($0 ?? "no number") },
      bounce: { [weak self] in self?.log.append("bounce") },
    )
  }

  private static let persons: BreakpointRule = .init(name: "Pause orders")
  private static let agents: BreakpointRule = .init(name: "Agent's")

  private func held(by rule: BreakpointRule) -> BreakpointInterception {
    BreakpointInterception(
      id: UUID(),
      transactionId: UUID(),
      phase: .request,
      matchedRule: rule,
      method: "GET",
      url: "https://api.example.com/orders",
      headers: [],
      body: nil,
      statusCode: nil,
      statusMessage: nil,
      requestHeaders: nil,
      requestBody: nil,
    )
  }

  private func queue(_ dock: Dock, _ waiting: [BreakpointInterception]) {
    dock.icon.queueChanged(waiting) { $0 == Self.agents.id }
  }

  @Test
  func `leaving Lens with requests waiting shows the number without a bounce`() {
    let dock = Dock()
    let first = held(by: Self.persons)
    queue(dock, [first])
    expectNoDifference(dock.log, [])

    dock.icon.frontChanged(isLensInFront: false)
    queue(dock, [first, held(by: Self.persons)])
    dock.icon.frontChanged(isLensInFront: true)
    expectNoDifference(dock.log, ["1", "2", "no number"])
  }

  @Test
  func `an agent's requests count, and the first of a person's among them bounces`() {
    let dock = Dock()
    dock.icon.frontChanged(isLensInFront: false)
    let agents = held(by: Self.agents)
    queue(dock, [agents])
    let persons = held(by: Self.persons)
    queue(dock, [agents, persons])
    queue(dock, [persons])
    queue(dock, [])
    expectNoDifference(dock.log, ["1", "2", "bounce", "1", "no number"])
  }

  @Test
  func `an agent's request stays the agent's when its rule goes first`() {
    let dock = Dock()
    dock.icon.frontChanged(isLensInFront: false)
    let agents = held(by: Self.agents)
    queue(dock, [agents])

    dock.icon.queueChanged([agents]) { _ in false }
    expectNoDifference(dock.log, ["1"])
  }

  @Test
  func `the icon follows the app's queue until nothing waits`() async throws {
    let appState = AppState()
    let engine = appState.coordinator.breakpointEngine
    let dock = Dock()
    dock.icon.frontChanged(isLensInFront: false)
    let following = Task { await dock.icon.follow(appState) }
    defer { following.cancel() }

    let id = UUID()
    let answer = engine.publishInterception(
      interceptionId: id,
      transactionId: UUID(),
      phase: .request,
      rule: Self.persons,
      method: "GET",
      url: "https://api.example.com/orders",
      headers: [],
      body: nil,
      eventLoop: MultiThreadedEventLoopGroup.singleton.next(),
    )
    try await waitUntil { dock.icon.notice.badge == "1" }
    expectNoDifference(dock.log, ["1", "bounce"])

    engine.cancel(interceptionId: id)
    try await waitUntil { dock.icon.notice.badge == nil }
    expectNoDifference(dock.log, ["1", "bounce", "no number"])
    await #expect(throws: BreakpointError.self) { try await answer.get() }
  }

  private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0 ..< 500 where !condition() {
      try await Task.sleep(for: .milliseconds(4))
    }
    try #require(condition())
  }
}
