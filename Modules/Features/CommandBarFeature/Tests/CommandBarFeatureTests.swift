import ComposableArchitecture
import CoreGraphics
import Foundation
import LensFoundation
import Testing
@testable import CommandBarFeature

@MainActor
struct CommandBarFeatureTests {
  private let rules: Command = .init(id: "go.rules", title: "Rules", kind: .navigation, symbol: "list.bullet", isSuggested: true)
  private let sessions: Command = .init(
    id: "go.sessions",
    title: "Sessions",
    kind: .navigation,
    symbol: "tray",
    isSuggested: true,
  )

  private func makeStore(ran: LockIsolated<[String]> = .init([])) -> TestStoreOf<CommandBarFeature> {
    let commands = [rules, sessions]
    return TestStore(initialState: CommandBarFeature.State()) {
      CommandBarFeature()
    } withDependencies: {
      $0.commandBar.commands = { commands }
      $0.commandBar.run = { id in ran.withValue { $0.append(id) } }
      $0.commandBar.returnKeyboard = { beforeCommand in
        ran.withValue { $0.append(beforeCommand ? "keyboard, then a command" : "keyboard") }
      }
    }
  }

  private func makeOpenStore(ran: LockIsolated<[String]> = .init([])) async -> TestStoreOf<CommandBarFeature> {
    let store = makeStore(ran: ran)
    await store.send(.toggleButtonTapped) {
      $0.isPresented = true
      $0.opening = 1
      $0.commands = [rules, sessions]
      $0.selection = "go.rules"
    }
    return store
  }

  @Test
  func `opening loads the commands and selects the first result`() async {
    let store = makeStore()
    await store.send(.toggleButtonTapped) {
      $0.isPresented = true
      $0.opening = 1
      $0.commands = [rules, sessions]
      $0.selection = "go.rules"
    }
  }

  @Test
  func `typing reselects the best match`() async {
    let store = await makeOpenStore()
    await store.send(.binding(.set(\.query, "ses"))) {
      $0.query = "ses"
      $0.selection = "go.sessions"
    }
  }

  @Test
  func `arrow keys move within the results and stop at the ends`() async {
    let store = await makeOpenStore()
    await store.send(.moveSelection(.down)) { $0.selection = "go.sessions" }
    await store.send(.moveSelection(.down))
    await store.send(.moveSelection(.up)) { $0.selection = "go.rules" }
    await store.send(.moveSelection(.up))
  }

  @Test
  func `return closes, remembers the selection and runs it once the keyboard is back`() async {
    let ran = LockIsolated<[String]>([])
    let store = await makeOpenStore(ran: ran)
    await store.send(.moveSelection(.down)) { $0.selection = "go.sessions" }
    await store.send(.returnKeyPressed) {
      $0.$recents.withLock { $0 = ["go.sessions"] }
      $0.isPresented = false
    }
    await store.finish()
    #expect(ran.value == ["keyboard, then a command", "go.sessions"])
  }

  @Test
  func `return runs the selected command, though the field writes its text again before it`() async {
    let ran = LockIsolated<[String]>([])
    let store = await makeOpenStore(ran: ran)
    await store.send(.binding(.set(\.query, "s"))) {
      $0.query = "s"
      $0.selection = "go.sessions"
    }
    await store.send(.moveSelection(.down)) { $0.selection = "go.rules" }
    await store.send(.binding(.set(\.query, "s")))
    await store.send(.returnKeyPressed) {
      $0.$recents.withLock { $0 = ["go.rules"] }
      $0.isPresented = false
    }
    await store.finish()
    #expect(ran.value == ["keyboard, then a command", "go.rules"])
  }

  @Test
  func `the list follows text that is still composed, unless that finds nothing`() async {
    let store = await makeOpenStore()
    await store.send(.textComposed("s")) {
      $0.query = "s"
      $0.selection = "go.sessions"
    }
    await store.send(.moveSelection(.down)) { $0.selection = "go.rules" }
    await store.send(.textComposed("sㅋ"))
    await store.send(.binding(.set(\.query, "s")))
    await store.send(.textComposed("ses")) {
      $0.query = "ses"
      $0.selection = "go.sessions"
    }
  }

  @Test
  func `the shortcut again closes and gives the keyboard back without running anything`() async {
    let ran = LockIsolated<[String]>([])
    let store = await makeOpenStore(ran: ran)
    await store.send(.toggleButtonTapped)
    await store.receive(\.dismissed) { $0.isPresented = false }
    await store.finish()
    #expect(ran.value == ["keyboard"])
  }

  @Test
  func `the second click of a double click does nothing`() async {
    let ran = LockIsolated<[String]>([])
    let store = await makeOpenStore(ran: ran)
    await store.send(.commandTapped("go.rules")) {
      $0.$recents.withLock { $0 = ["go.rules"] }
      $0.isPresented = false
    }
    await store.send(.commandTapped("go.rules"))
    await store.send(.dismissed)
    await store.finish()
    #expect(ran.value == ["keyboard, then a command", "go.rules"])
  }

  @Test
  func `a closed bar fades out as it was, and the next one starts afresh`() async {
    let store = await makeOpenStore()
    await store.send(.binding(.set(\.query, "s"))) {
      $0.query = "s"
      $0.selection = "go.sessions"
    }
    await store.send(.moveSelection(.down)) { $0.selection = "go.rules" }
    let shown = store.state.sections
    await store.send(.returnKeyPressed) {
      $0.$recents.withLock { $0 = ["go.rules"] }
      $0.isPresented = false
    }
    expectNoDifference(store.state.sections, shown)
    await store.send(.moveSelection(.up))
    await store.send(.pointerMoved(CGPoint(x: 400, y: 260), over: "go.sessions"))
    await store.send(.pointerMoved(CGPoint(x: 400, y: 280), over: "go.sessions"))
    await store.send(.returnKeyPressed)

    await store.send(.toggleButtonTapped) {
      $0.isPresented = true
      $0.opening = 2
      $0.query = ""
      $0.shownRecents = ["go.rules"]
    }
    #expect(store.state.sections.map { $0.commands.map(\.id) } == [["go.rules"], ["go.sessions"]])
  }

  @Test
  func `a window that opens under the bar replaces the commands of the last one`() async {
    let newSpace = Command(id: "space.new", title: "New Space…", kind: .action, symbol: "plus", isSuggested: true)
    let provided = LockIsolated([rules, sessions])
    let store = TestStore(initialState: CommandBarFeature.State()) {
      CommandBarFeature()
    } withDependencies: {
      $0.commandBar.commands = { provided.value }
    }
    await store.send(.commandsProvided)
    await store.send(.toggleButtonTapped) {
      $0.isPresented = true
      $0.opening = 1
      $0.commands = [rules, sessions]
      $0.selection = "go.rules"
    }
    await store.send(.moveSelection(.down)) { $0.selection = "go.sessions" }

    provided.setValue([rules, sessions, newSpace])
    await store.send(.commandsProvided) { $0.commands = [rules, sessions, newSpace] }

    provided.setValue([newSpace])
    await store.send(.commandsProvided) {
      $0.commands = [newSpace]
      $0.selection = "space.new"
    }
  }

  @Test
  func `results that change under a resting pointer keep the first match selected`() async {
    let store = await makeOpenStore()
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.pointerMoved(CGPoint(x: 400, y: 260), over: "go.sessions"))
    store.assert { $0.selection = "go.rules" }

    await store.send(.binding(.set(\.query, "s")))
    let first = store.state.results.first?.id
    let other = first == "go.rules" ? "go.sessions" : "go.rules"
    await store.send(.pointerMoved(CGPoint(x: 400, y: 260), over: other))
    store.assert { $0.selection = first }
  }

  @Test
  func `the row under the pointer is selected once the pointer has moved two points`() async {
    let store = await makeOpenStore()
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.pointerMoved(CGPoint(x: 400, y: 260), over: "go.sessions"))
    await store.send(.pointerMoved(CGPoint(x: 401, y: 261), over: "go.sessions"))
    store.assert { $0.selection = "go.rules" }
    await store.send(.pointerMoved(CGPoint(x: 402, y: 260), over: "go.sessions"))
    store.assert { $0.selection = "go.sessions" }
    await store.send(.pointerMoved(CGPoint(x: 402, y: 259), over: "go.rules"))
    store.assert { $0.selection = "go.rules" }
  }

  @Test
  func `a pointer that comes from outside the list picks the first row it enters`() async {
    let store = await makeOpenStore()
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.pointerMoved(CGPoint(x: 40, y: 700), over: nil))
    store.assert { $0.selection = "go.rules" }
    await store.send(.pointerMoved(CGPoint(x: 400, y: 260), over: "go.sessions"))
    store.assert { $0.selection = "go.sessions" }
  }

  @Test
  func `a list that scrolls under a resting pointer keeps the arrow keys' row`() async {
    let store = await makeOpenStore()
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.pointerMoved(CGPoint(x: 40, y: 700), over: nil))
    await store.send(.pointerMoved(CGPoint(x: 400, y: 260), over: "go.rules"))

    await store.send(.moveSelection(.down))
    await store.send(.resultsScrolled)
    await store.send(.pointerMoved(CGPoint(x: 400, y: 260), over: "go.rules"))
    store.assert { $0.selection = "go.sessions" }
    await store.send(.pointerMoved(CGPoint(x: 400, y: 262), over: "go.rules"))
    store.assert { $0.selection = "go.rules" }
  }

  @Test
  func `a pointer that trembles doesn't take the arrow keys' row`() async {
    let store = await makeOpenStore()
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.pointerMoved(CGPoint(x: 40, y: 700), over: nil))
    await store.send(.pointerMoved(CGPoint(x: 400, y: 260), over: "go.rules"))

    await store.send(.moveSelection(.down))
    await store.send(.pointerMoved(CGPoint(x: 400, y: 261), over: "go.rules"))
    store.assert { $0.selection = "go.sessions" }
  }
}
