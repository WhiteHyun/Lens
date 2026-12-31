import AppFeature
import BreakpointQueueClient
import BreakpointQueueFeature
import CommandBarFeature
import ComposableArchitecture
import Foundation
import LensCoreKit
import LensFoundation
import NIOCore
import NIOPosix
import ProxyEngine
import Testing
import TrafficFeature
@testable import Lens

@MainActor
struct BreakpointQueueAppTests {
  private let appState: AppState = .init()

  private func hold(
    _ url: String = "https://api.example.com/search?q=1%2B1&flag"
  ) async throws -> (interception: BreakpointInterception, answer: EventLoopFuture<BreakpointResolution>) {
    let id = UUID()
    let answer = appState.coordinator.breakpointEngine.publishInterception(
      interceptionId: id,
      transactionId: UUID(),
      phase: .request,
      rule: BreakpointRule(name: "Pause search"),
      method: "GET",
      url: url,
      headers: [("Host", "api.example.com")],
      body: nil,
      eventLoop: MultiThreadedEventLoopGroup.singleton.next(),
    )
    for _ in 0 ..< 500 where !appState.breakpointMirror.activeInterceptions.contains(where: { $0.id == id }) {
      try await Task.sleep(for: .milliseconds(2))
    }
    return try (#require(appState.breakpointMirror.activeInterceptions.first { $0.id == id }), answer)
  }

  private func releaseAll() {
    let engine = appState.coordinator.breakpointEngine
    for interception in engine.activeInterceptions {
      engine.cancel(interceptionId: interception.id)
    }
  }

  private var queue: BreakpointQueueFeature.State {
    appState.appStore.traffic.queue
  }

  @Test(arguments: [SidebarSection.rules, .sessions, .collections, .hostFilter("api.example.com"), .allTraffic])
  func `any page opens the queue on the oldest request`(page: SidebarSection) async throws {
    defer { releaseAll() }
    let oldest = try await hold().interception
    _ = try await hold()
    appState.selectedSidebarSection = page

    appState.showBreakpointQueue()

    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(queue.isPresented)
    #expect(queue.selectedInterceptionId == oldest.id)
  }

  @Test
  func `another page closes the queue and leaves the requests waiting`() async throws {
    defer { releaseAll() }
    let held = try await hold().interception
    appState.showBreakpointQueue()

    appState.selectedSidebarSection = .rules

    #expect(!queue.isPresented)
    #expect(appState.breakpointMirror.activeInterceptions.map(\.id) == [held.id])
  }

  @Test
  func `the command bar opens the queue while something waits`() async throws {
    defer { releaseAll() }
    let isOffered = { appState.trafficCommands().contains { $0.command.id == "traffic.breakpointQueue" } }
    #expect(!isOffered())

    _ = try await hold()
    #expect(isOffered())
  }

  @Test
  func `turned off from the command bar, breakpoints leave what waits`() async throws {
    defer { releaseAll() }
    let engine = appState.coordinator.breakpointEngine
    let command = { appState.trafficCommands().first { $0.command.id == "traffic.breakpoints" } }
    #expect(command() == nil)

    appState.core.setBreakpointsArmed(true)
    let held = try await hold().interception
    try await wait(untilArmed: true)
    let turnOff = try #require(command())
    #expect(turnOff.command.title == "Turn Off Breakpoints")

    await turnOff.run()
    try await wait(untilArmed: false)
    #expect(!engine.isArmed)
    #expect(engine.activeInterceptions.map(\.id) == [held.id])
    #expect(appState.breakpointMirror.activeInterceptions.map(\.id) == [held.id])

    let turnOn = try #require(command())
    #expect(turnOn.command.title == "Turn On Breakpoints")
    await turnOn.run()
    #expect(engine.isArmed)
  }

  private func wait(untilArmed isArmed: Bool) async throws {
    for _ in 0 ..< 500 where appState.breakpointMirror.isArmed != isArmed {
      try await Task.sleep(for: .milliseconds(2))
    }
    #expect(appState.breakpointMirror.isArmed == isArmed)
  }

  @Test
  func `an answer leaves the app's queue in the same turn and reaches the core`() async throws {
    let unedited = try await hold()
    let edited = try await hold()
    let dropped = try await hold()
    var values = edited.interception
    values.url = "https://api.example.com/search?q=2"
    let waiting = [unedited, edited, dropped].map(\.interception.id)
    appState.showBreakpointQueue()

    appState.appStore.send(.traffic(.queue(.answered(
      [
        BreakpointAnswer(id: unedited.interception.id, kind: .resumeUnchanged),
        BreakpointAnswer(id: edited.interception.id, kind: .resume(values)),
        BreakpointAnswer(id: dropped.interception.id, kind: .drop),
      ],
      activeIds: waiting,
      visibleIds: waiting,
    ))))

    #expect(!queue.isPresented)
    #expect(try await unedited.answer.get().url == "https://api.example.com/search?q=1%2B1&flag")
    #expect(try await edited.answer.get().url == "https://api.example.com/search?q=2")
    await #expect(throws: BreakpointError.self) { try await dropped.answer.get() }
    #expect(appState.breakpointMirror.activeInterceptions.isEmpty)
  }

  @Test
  func `an answered request is gone before the core has said so`() async throws {
    let held = try await hold()

    appState.answerBreakpoints([BreakpointAnswer(id: held.interception.id, kind: .resumeUnchanged)])

    #expect(appState.breakpointMirror.activeInterceptions.isEmpty)
    _ = try await held.answer.get()
  }
}
