import BreakpointQueueClient
import BreakpointQueueFeature
import ComposableArchitecture
import Foundation
import ProxyEngine
import Testing

@MainActor
struct BreakpointQueueFeatureTests {
  private let first: UUID = .init(0)
  private let second: UUID = .init(1)
  private let third: UUID = .init(2)

  private func makeStore() -> TestStoreOf<BreakpointQueueFeature> {
    let store = TestStore(initialState: BreakpointQueueFeature.State()) { BreakpointQueueFeature() }
    store.exhaustivity = .off
    return store
  }

  private func openStore(_ ids: [UUID]) async -> TestStoreOf<BreakpointQueueFeature> {
    let store = makeStore()
    await store.send(.openRequested(orderedIds: ids))
    return store
  }

  @Test
  func `opening selects the oldest interception`() async {
    let store = makeStore()
    await store.send(.openRequested(orderedIds: [first, second]))
    #expect(store.state.isPresented)
    #expect(store.state.selectedInterceptionId == first)
  }

  @Test
  func `opening an empty queue keeps it closed`() async {
    let store = makeStore()
    await store.send(.openRequested(orderedIds: []))
    #expect(!store.state.isPresented)
  }

  @Test
  func `a new interception does not steal the selection`() async {
    let store = await openStore([first, second])
    await store.send(.rowSelected(second, visibleIds: [first, second]))
    await store.send(.interceptionsChanged(activeIds: [first, second, third], visibleIds: [first, second, third]))
    #expect(store.state.selectedInterceptionId == second)
  }

  @Test
  func `resolving the selected interception moves to the oldest remaining`() async {
    let store = await openStore([first, second, third])
    await store.send(.interceptionsChanged(activeIds: [second, third], visibleIds: [second, third]))
    #expect(store.state.selectedInterceptionId == second)
  }

  @Test
  func `resolving another interception keeps the selection`() async {
    let store = await openStore([first, second])
    await store.send(.rowSelected(second, visibleIds: [first, second]))
    await store.send(.interceptionsChanged(activeIds: [second], visibleIds: [second]))
    #expect(store.state.selectedInterceptionId == second)
  }

  @Test
  func `an empty queue closes Queue Focus`() async {
    let store = await openStore([first])
    await store.send(.interceptionsChanged(activeIds: [], visibleIds: []))
    #expect(!store.state.isPresented)
    #expect(store.state.selectedInterceptionId == nil)
  }

  @Test
  func `an empty search result stays open with nothing selected`() async {
    let store = await openStore([first])
    await store.send(.interceptionsChanged(activeIds: [first], visibleIds: []))
    #expect(store.state.isPresented)
    #expect(store.state.selectedInterceptionId == nil)
  }

  @Test
  func `closing keeps the queue search`() async {
    let store = await openStore([first])
    await store.send(.binding(.set(\.searchText, "checkout")))
    await store.send(.dismissed)
    #expect(!store.state.isPresented)
    #expect(store.state.searchText == "checkout")
  }

  @Test
  func `only a person's closing counts as one by hand`() async {
    let store = await openStore([first])
    await store.send(.interceptionsChanged(activeIds: [], visibleIds: []))
    #expect(!store.state.isPresented)
    #expect(store.state.timesClosedByHand == 0)

    await store.send(.dismissed)
    #expect(store.state.timesClosedByHand == 0)

    await store.send(.openRequested(orderedIds: [first]))
    await store.send(.dismissed)
    #expect(store.state.timesClosedByHand == 1)
  }

  @Test
  func `showing one interception opens the queue on it`() async {
    let store = makeStore()
    await store.send(.showRequested(second, orderedIds: [first, second]))
    #expect(store.state.isPresented)
    #expect(store.state.selectedInterceptionId == second)
  }

  @Test
  func `showing one interception drops a search that could hide it`() async {
    let store = await openStore([first])
    await store.send(.binding(.set(\.searchText, "checkout")))
    await store.send(.dismissed)
    await store.send(.showRequested(second, orderedIds: [first, second]))
    #expect(store.state.searchText.isEmpty)
    #expect(store.state.selectedInterceptionId == second)
  }

  @Test
  func `a row outside the visible list cannot be selected`() async {
    let store = await openStore([first, second])
    await store.send(.rowSelected(third, visibleIds: [first, second]))
    #expect(store.state.selectedInterceptionId == first)
  }
}

@MainActor
struct BreakpointQueueAnswerTests {
  private let first: BreakpointInterception = .held(0, url: "/first?q=1%2B1")
  private let second: BreakpointInterception = .held(1, url: "/second")
  private let third: BreakpointInterception = .held(2, url: "/third")
  private let sent: LockIsolated<[[BreakpointAnswer]]> = .init([])

  private func openStore() async -> TestStoreOf<BreakpointQueueFeature> {
    let store = TestStore(initialState: BreakpointQueueFeature.State()) {
      BreakpointQueueFeature()
    } withDependencies: { [sent] in
      $0.breakpointQueue.answer = { answers in sent.withValue { $0.append(answers) } }
    }
    store.exhaustivity = .off
    await store.send(.openRequested(orderedIds: [first.id, second.id, third.id]))
    return store
  }

  private func answered(
    _ answers: [BreakpointAnswer],
    waiting: [BreakpointInterception],
    listed: [BreakpointInterception]? = nil,
  ) -> BreakpointQueueFeature.Action {
    .answered(answers, activeIds: waiting.map(\.id), visibleIds: (listed ?? waiting).map(\.id))
  }

  private func edited(_ interception: BreakpointInterception) -> BreakpointAnswer {
    var edited = interception
    edited.method = "PUT"
    return BreakpointAnswer(id: interception.id, kind: .resume(edited))
  }

  @Test
  func `an answer goes to the core and the next oldest is selected`() async {
    let store = await openStore()
    let resume = BreakpointAnswer(id: first.id, kind: .resumeUnchanged)
    await store.send(answered([resume], waiting: [first, second, third])).finish()
    #expect(store.state.selectedInterceptionId == second.id)
    #expect(sent.value == [[resume]])
  }

  @Test
  func `a second press before the next request shows sends nothing`() async {
    let store = await openStore()
    let press = answered([edited(first)], waiting: [first, second, third])
    await store.send(press).finish()
    await store.send(press).finish()
    #expect(sent.value == [[edited(first)]])
    #expect(store.state.selectedInterceptionId == second.id)

    await store.send(answered([edited(second)], waiting: [second, third])).finish()
    #expect(sent.value == [[edited(first)], [edited(second)]])
    #expect(store.state.selectedInterceptionId == third.id)
  }

  @Test
  func `answering out of order goes back to the oldest`() async {
    let store = await openStore()
    await store.send(.rowSelected(third.id, visibleIds: [first.id, second.id, third.id]))
    await store.send(answered([BreakpointAnswer(id: third.id, kind: .drop)], waiting: [first, second, third]))
    #expect(store.state.selectedInterceptionId == first.id)
  }

  @Test
  func `answering the last one closes the queue`() async {
    let store = await openStore()
    let drop = BreakpointAnswer(id: first.id, kind: .drop)
    await store.send(answered([drop], waiting: [first])).finish()
    #expect(!store.state.isPresented)
    #expect(store.state.selectedInterceptionId == nil)
    #expect(store.state.timesClosedByHand == 1)
    #expect(sent.value == [[drop]])
  }

  @Test
  func `Resume All sends each with its own values, oldest first, once`() async {
    let store = await openStore()
    let all = [edited(first), BreakpointAnswer(id: second.id, kind: .resumeUnchanged), edited(third)]
    let press = answered(all, waiting: [first, second, third])
    await store.send(press).finish()
    await store.send(press).finish()
    #expect(sent.value == [all])
    #expect(!store.state.isPresented)
  }

  @Test
  func `answering everything a search lists leaves the rest waiting`() async {
    let store = await openStore()
    let press = answered([edited(first)], waiting: [first, second], listed: [first])
    await store.send(press).finish()
    await store.send(press).finish()
    #expect(store.state.isPresented)
    #expect(store.state.selectedInterceptionId == nil)
    #expect(sent.value == [[edited(first)]])
  }
}

@MainActor
struct BreakpointQueueListTests {
  private let orders: BreakpointInterception = .held(0, url: "https://api.example.com/v1/orders", rule: "Checkout")
  private let items: BreakpointInterception = .held(1, url: "/items", phase: .response)
  private var waiting: [BreakpointInterception] {
    [items, orders]
  }

  private func state(searching text: String = "", selected: UUID? = nil) async -> BreakpointQueueFeature.State {
    let store = TestStore(initialState: BreakpointQueueFeature.State()) { BreakpointQueueFeature() }
    store.exhaustivity = .off
    await store.send(.openRequested(orderedIds: [orders.id, items.id]))
    if let selected {
      await store.send(.rowSelected(selected, visibleIds: [orders.id, items.id]))
    }
    await store.send(.binding(.set(\.searchText, text)))
    return store.state
  }

  @Test
  func `the queue lists the oldest first`() async {
    #expect(await state().listed(waiting).map(\.id) == [orders.id, items.id])
  }

  @Test(arguments: [
    ("ORDERS", 0),
    ("api.example.com", 0),
    ("checkout", 0),
    ("response", 1),
    (" items ", 1),
  ])
  func `a search looks at the address, the phase and the rule`(text: String, found: Int) async {
    #expect(await state(searching: text).listed(waiting).map(\.id) == [[orders, items][found].id])
  }

  @Test
  func `the editor shows the selected one`() async {
    #expect(await state(selected: items.id).shown(among: waiting)?.id == items.id)
  }

  @Test
  func `one that stops waiting by itself hands the editor to the next`() async {
    #expect(await state(selected: items.id).shown(among: [orders])?.id == orders.id)
    #expect(await state(selected: items.id).shown(among: []) == nil)
  }

  @Test
  func `a closed queue shows no editor`() {
    #expect(BreakpointQueueFeature.State().shown(among: waiting) == nil)
  }
}

extension BreakpointInterception {
  fileprivate static func held(
    _ age: Int,
    url: String,
    phase: BreakpointPhase = .request,
    rule: String = "Pause",
  ) -> Self {
    Self(
      id: UUID(age),
      transactionId: UUID(100 + age),
      createdAt: Date(timeIntervalSinceReferenceDate: TimeInterval(age)),
      phase: phase,
      matchedRule: BreakpointRule(id: UUID(200), name: rule),
      method: "GET",
      url: url,
      headers: [],
      body: nil,
      statusCode: phase == .response ? 200 : nil,
      statusMessage: nil,
      requestHeaders: nil,
      requestBody: nil,
    )
  }
}
