import AppKit
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import Testing
@testable import SessionsFeature

@MainActor
@Suite(.serialized)
struct SessionsListTests {
  private static let three: [CaptureRunSummary] = (0 ..< 3).map { SessionsWindow.run($0, savedAgo: Double($0)) }

  @Test
  func `a click opens a session, which stays selected for the way back`() async throws {
    let window = try await SessionsWindow(Self.three)
    defer { window.close() }

    try window.click(row: 1)
    try await SessionsWindow.wait { !window.opened.value.isEmpty }
    #expect(window.opened.value == [UUID(1)])
    #expect(window.store.selectedRunID == UUID(1))
  }

  @Test
  func `the arrows, Home and End choose a session, and Return or Enter opens it`() async throws {
    let window = try await SessionsWindow(Self.three)
    defer { window.close() }
    try await window.enterList()

    let steps: [(SessionsWindow.Key, Int)] = [(.down, 0), (.down, 1), (.end, 2), (.down, 2), (.up, 1), (.home, 0)]
    for (key, row) in steps {
      window.press(key)
      try await SessionsWindow.wait { window.store.selectedRunID == UUID(row) }
      #expect(window.store.selectedRunID == UUID(row))
    }
    #expect(window.opened.value.isEmpty)

    window.press(.returnKey)
    try await SessionsWindow.wait { window.opened.value.count == 1 }
    window.press(.enter)
    try await SessionsWindow.wait { window.opened.value.count == 2 }
    #expect(window.opened.value == [UUID(0), UUID(0)])
  }

  @Test
  func `a key with a command's modifier isn't the list's`() async throws {
    let window = try await SessionsWindow(Self.three)
    defer { window.close() }
    try await window.enterList()

    window.press(.down, modifiers: .command)
    window.press(.down, modifiers: .option)
    try await Task.sleep(for: .milliseconds(200))
    #expect(window.store.selectedRunID == nil)
  }

  @Test
  func `a session of a Space that isn't available is selected, not opened`() async throws {
    let window = try await SessionsWindow(Self.three, access: .unavailable)
    defer { window.close() }

    try window.click(row: 1)
    try await SessionsWindow.wait { window.store.selectedRunID == UUID(1) }
    #expect(window.store.selectedRunID == UUID(1))
    #expect(window.opened.value.isEmpty)
  }

  @Test
  func `a click in a name being edited leaves it in edit, and one on another session opens that`() async throws {
    let window = try await SessionsWindow(Self.three)
    defer { window.close() }
    window.store.send(.renameButtonTapped(UUID(1)))
    try await Task.sleep(for: .milliseconds(200))

    try window.click(row: 1, onName: true)
    try await Task.sleep(for: .milliseconds(200))
    #expect(window.store.renamingRunID == UUID(1))
    #expect(window.opened.value.isEmpty)

    try window.click(row: 2)
    try await SessionsWindow.wait { !window.opened.value.isEmpty }
    #expect(window.store.renamingRunID == nil)
    #expect(window.opened.value == [UUID(2)])
  }

  @Test
  func `Control-Return opens the menu of the chosen session under its name`() async throws {
    let window = try await SessionsWindow((1 ... 60).map { SessionsWindow.run($0, savedAgo: Double($0)) })
    defer { window.close() }
    try await window.enterList()
    window.press(.end)
    try await SessionsWindow.wait { window.isAtBottom }

    let titles = LockIsolated<[String]>([])
    let opening = NotificationCenter.default.addObserver(
      forName: NSMenu.didBeginTrackingNotification,
      object: nil,
      queue: nil,
    ) { notification in
      nonisolated(unsafe) let menu = notification.object as? NSMenu
      RunLoop.main.perform(inModes: [.eventTracking]) {
        MainActor.assumeIsolated {
          titles.setValue(menu?.items.filter { !$0.isSeparatorItem }.map(\.title) ?? [])
          menu?.cancelTrackingWithoutAnimation()
        }
      }
    }
    defer { NotificationCenter.default.removeObserver(opening) }
    window.press(.returnKey, modifiers: .control)
    try await SessionsWindow.wait { !titles.value.isEmpty }
    #expect(titles.value == ["Open", "Rename", "Edit Details…", "Pin", "Archive", "Export HAR…", "Delete"])
    #expect(window.opened.value.isEmpty)
    #expect(window.isAtBottom)
  }

  @Test
  func `the second click of a double-click stays out of the session that has opened`() async throws {
    let window = try await SessionsWindow(Self.three)
    defer { window.close() }

    try await window.doubleClick(row: 1)
    try await Task.sleep(for: .milliseconds(200))
    #expect(window.opened.value == [UUID(1)])
  }

  @Test(arguments: [SessionsWindow.Key.delete, .forwardDelete])
  func `Delete takes the chosen session out, and the arrows go on from its place`(key: SessionsWindow.Key) async throws {
    let window = try await SessionsWindow(Self.three, selected: UUID(1))
    defer { window.close() }
    try await window.enterList()

    window.press(key)
    try await SessionsWindow.wait { window.store.selectedRunID != UUID(1) }
    #expect(window.store.selectedRunID == UUID(2))
    #expect(window.store.state.visibleRuns.map(\.id) == [UUID(0), UUID(2)])
    #expect(window.store.alert == nil)

    window.press(.up)
    try await SessionsWindow.wait { window.store.selectedRunID == UUID(0) }
    #expect(window.store.selectedRunID == UUID(0))
  }

  @Test
  func `a Delete key held down deletes one session, not the ones that come to its place`() async throws {
    let window = try await SessionsWindow(Self.three, selected: UUID(0))
    defer { window.close() }
    try await window.enterList()

    window.press(.delete)
    try await SessionsWindow.wait { window.store.selectedRunID == UUID(1) }
    for _ in 0 ..< 3 {
      window.press(.delete, isRepeat: true)
      try await Task.sleep(for: .milliseconds(60))
    }
    #expect(window.store.state.visibleRuns.map(\.id) == [UUID(1), UUID(2)])
  }

  @Test
  func `Delete in a name being edited is the name's`() async throws {
    let window = try await SessionsWindow(Self.three)
    defer { window.close() }
    window.store.send(.renameButtonTapped(UUID(1)))
    try await Task.sleep(for: .milliseconds(200))

    window.press(.delete)
    window.press(.delete, isRepeat: true)
    try await Task.sleep(for: .milliseconds(200))
    #expect(window.store.renamingRunID == UUID(1))
    #expect(window.store.state.visibleRuns.count == 3)
  }

  @Test
  func `Delete does nothing to a session that can't be changed, and asks about a recording`() async throws {
    let shared = try await SessionsWindow(Self.three, access: .viewer, selected: UUID(1))
    try await shared.enterList()
    shared.press(.delete)
    try await Task.sleep(for: .milliseconds(200))
    #expect(shared.store.state.visibleRuns.count == 3)
    #expect(shared.store.selectedRunID == UUID(1))
    shared.close()

    let window = try await SessionsWindow(Self.three + [SessionsWindow.run(3, savedAgo: nil)], selected: UUID(3))
    defer { window.close() }
    try await window.enterList()
    window.press(.delete)
    try await SessionsWindow.wait { window.store.alert != nil }
    #expect(window.store.alert != nil)
    #expect(window.store.state.visibleRuns.count == 4)
  }

  @Test
  func `a session selected before the library lists it is brought into sight when it does`() async throws {
    let runs = (1 ... 60).map { SessionsWindow.run($0, savedAgo: Double($0)) }
    let imported = SessionsWindow.run(61, savedAgo: 61)
    let window = try await SessionsWindow(runs)
    defer { window.close() }
    #expect(window.isAtTop)

    window.store.send(.focusRun(imported.id))
    try await Task.sleep(for: .milliseconds(100))
    #expect(window.store.selectedRunID == imported.id)
    #expect(window.store.revealingRunID == imported.id)

    window.store.send(.libraryLoaded(SessionsRequest.Value(runs: runs + [imported])))
    try await SessionsWindow.wait { window.store.revealingRunID == nil && window.isAtBottom }
    #expect(window.isAtBottom)
    #expect(window.store.revealingRunID == nil)
    #expect(window.store.selectedRunID == imported.id)
  }

  @Test
  func `the list comes back to the session that was opened`() async throws {
    let window = try await SessionsWindow(
      (1 ... 60).map { SessionsWindow.run($0, savedAgo: Double($0)) },
      selected: UUID(60),
    )
    defer { window.close() }

    try await SessionsWindow.wait { window.isAtBottom }
    #expect(window.isAtBottom)
    #expect(window.store.selectedRunID == UUID(60))
  }

  @Test
  func `a recording listed as running is waited for until it is saved`() async throws {
    let runs = (1 ... 60).map { SessionsWindow.run($0, savedAgo: Double($0)) }
    let window = try await SessionsWindow(runs + [SessionsWindow.run(61, savedAgo: nil)])
    defer { window.close() }
    #expect(window.isAtTop)

    window.store.send(.focusRun(UUID(61)))
    try await Task.sleep(for: .milliseconds(100))
    #expect(window.isAtTop)

    window.store.send(.libraryLoaded(SessionsRequest.Value(runs: [SessionsWindow.run(61, savedAgo: 0)] + runs)))
    try await SessionsWindow.wait { window.store.revealingRunID == nil }
    #expect(window.store.revealingRunID == nil)
    #expect(window.isAtTop)
  }

  @Test
  func `Page Up and Page Down scroll a page and leave the selection alone`() async throws {
    let window = try await SessionsWindow((1 ... 60).map { SessionsWindow.run($0, savedAgo: Double($0)) })
    defer { window.close() }
    try await window.enterList()
    window.press(.down)
    try await SessionsWindow.wait { window.store.selectedRunID == UUID(1) }

    window.press(.pageDown)
    try await SessionsWindow.wait { !window.isAtTop }
    #expect(!window.isAtTop)
    #expect(!window.isAtBottom)
    window.press(.pageUp)
    try await SessionsWindow.wait { window.isAtTop }
    #expect(window.isAtTop)
    #expect(window.store.selectedRunID == UUID(1))
  }

  @Test
  func `the keys take the list along, and the first session comes with its day`() async throws {
    let window = try await SessionsWindow((1 ... 60).map { SessionsWindow.run($0, savedAgo: Double($0)) })
    defer { window.close() }
    try await window.enterList()

    window.press(.end)
    try await SessionsWindow.wait { window.isAtBottom }
    #expect(window.isAtBottom)
    window.press(.home)
    try await SessionsWindow.wait { window.isAtTop }
    #expect(window.isAtTop)
  }
}
