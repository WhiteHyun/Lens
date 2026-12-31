import ComposableArchitecture
import Foundation
import LensFoundation
import MapLocalEditorFeature
import ProxyEngine
import RuleEditorFeature
import RulesClient
import Testing
@testable import RulesFeature

@MainActor
struct MatchLimitRulesTests {
  private let folder: UUID = .init(100)

  private func rule(_ n: Int, limit: Int?, on: Bool) -> MapLocalRule {
    MapLocalRule(
      id: UUID(n),
      isEnabled: on,
      name: "rule \(n)",
      matchPattern: "*/login",
      matchMethod: "POST",
      responseSource: .inlineBody,
      responseBody: "",
      matchLimit: limit,
    )
  }

  private func state(_ rules: [MapLocalRule]) -> RulesFeature.State {
    var state = RulesFeature.State()
    state.snapshot = RulesSnapshot(
      mapLocal: rules,
      tree: RuleTree(
        folders: [.init(id: folder, name: "Login", sortOrder: 0)],
        rules: rules.enumerated().map {
          RuleTree.Rule(id: $1.id, kind: .mapLocal, folderID: folder, sortOrder: $0)
        },
      ),
    )
    return state
  }

  private func store(
    _ state: RulesFeature.State,
    replaced: LockIsolated<[[MapLocalRule]]>,
  ) -> TestStoreOf<RulesFeature> {
    let store = TestStore(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.rules.setRuleEnabled = { [snapshot = state.snapshot] id, isEnabled, _ in
        var rules = snapshot
        _ = rules.setRuleEnabled(id, isEnabled)
        let written = rules.mapLocal
        replaced.withValue { $0.append(written) }
      }
    }
    store.exhaustivity = .off
    return store
  }

  @Test
  func `a response of its own for each simulator stays on beside the others`() {
    let pro = RuleDevice(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
    let duo = RuleDevice(simulator: TrafficSimulator(udid: "BBBB", name: "iPhone Duo"))
    let rules = (1 ... 5).map { rule($0, limit: nil, on: true) }
    func snapshot(folder: [RuleDevice]? = nil) -> RulesSnapshot {
      RulesSnapshot(mapLocal: rules, tree: RuleTree(
        folders: [.init(id: self.folder, sortOrder: 0, devices: folder)],
        rules: [
          .init(id: UUID(1), kind: .mapLocal, folderID: self.folder, sortOrder: 0, devices: [pro]),
          .init(id: UUID(2), kind: .mapLocal, folderID: self.folder, sortOrder: 1, devices: [duo]),
          .init(id: UUID(3), kind: .mapLocal, folderID: self.folder, sortOrder: 2, devices: [duo, pro]),
          .init(id: UUID(4), kind: .mapLocal, folderID: self.folder, sortOrder: 3, devices: [pro, duo]),
          .init(id: UUID(5), kind: .mapLocal, folderID: self.folder, sortOrder: 4),
        ],
      ))
    }

    #expect(snapshot().rivals(of: rules[0]).isEmpty)
    #expect(snapshot().rivals(of: rules[2]) == [UUID(4)])
    #expect(snapshot().rivals(of: rules[4]).isEmpty)
    #expect(snapshot(folder: [pro]).rivals(of: rules[0]) == [UUID(2), UUID(3), UUID(4), UUID(5)])
  }

  @Test
  func `switching a rule with a limit on switches nothing else off`() async {
    let replaced = LockIsolated<[[MapLocalRule]]>([])
    let store = store(
      state([rule(1, limit: 1, on: false), rule(2, limit: 1, on: true), rule(3, limit: nil, on: true)]),
      replaced: replaced,
    )

    await store.send(.ruleSwitchTapped(UUID(1)))
    await store.finish()

    #expect(replaced.value.last?.map(\.isEnabled) == [true, true, true])
  }

  @Test
  func `switching a rule without a limit on leaves the rules with one on`() async {
    let replaced = LockIsolated<[[MapLocalRule]]>([])
    let store = store(
      state([rule(1, limit: 1, on: true), rule(2, limit: nil, on: true), rule(3, limit: nil, on: false)]),
      replaced: replaced,
    )

    await store.send(.ruleSwitchTapped(UUID(3)))
    await store.finish()

    #expect(replaced.value.last?.map(\.isEnabled) == [true, false, true])
  }

  @Test
  func `saving a rule that was off, or had a limit, switches off the rules it now shadows`() {
    let saved = rule(1, limit: nil, on: true)
    let others = [rule(2, limit: nil, on: true), rule(3, limit: 2, on: true)]

    for before in [rule(1, limit: nil, on: false), rule(1, limit: 1, on: true)] {
      #expect(state([before] + others).snapshot.rivalsSwitchedOff(bySaving: saved) == [UUID(2)])
    }
  }

  @Test
  func `saving a rule that answered every match already, has a limit or is off switches nothing off`() {
    let other = rule(2, limit: nil, on: true)
    let saves = [
      (before: rule(1, limit: nil, on: true), after: rule(1, limit: nil, on: true)),
      (before: rule(1, limit: nil, on: false), after: rule(1, limit: 1, on: true)),
      (before: rule(1, limit: 1, on: true), after: rule(1, limit: nil, on: false)),
    ]

    for save in saves {
      #expect(state([save.before, other]).snapshot.rivalsSwitchedOff(bySaving: save.after).isEmpty)
    }
  }

  @Test
  func `a new rule goes to the root, so it switches off its rivals there and none in a folder`() {
    let earlier = rule(1, limit: nil, on: true)
    let atRoot = RulesSnapshot(
      mapLocal: [earlier],
      tree: RuleTree(folders: [], rules: [.init(id: earlier.id, kind: .mapLocal, sortOrder: 0)]),
    )

    #expect(atRoot.rivalsSwitchedOff(bySaving: rule(2, limit: nil, on: true)) == [earlier.id])
    #expect(atRoot.rivalsSwitchedOff(bySaving: rule(2, limit: 1, on: true)).isEmpty)
    #expect(state([earlier]).snapshot.rivalsSwitchedOff(bySaving: rule(2, limit: nil, on: true)).isEmpty)
  }

  @Test(arguments: [false, true])
  func `the page leaves the rivals to the save, and writes no rules of its own`(closes: Bool) async throws {
    let replaced = LockIsolated<[[MapLocalRule]]>([])
    let before = rule(1, limit: 1, on: true)
    var state = state([before, rule(2, limit: nil, on: true)])
    state.mapLocalEditor.context = .init(id: UUID(0), spaceId: Space.defaultID, rule: before)
    state.editor = .mapLocal(MapLocalEditorFeature.State(mode: .edit(before), spaceId: Space.defaultID, id: UUID(0)))
    let store = store(state, replaced: replaced)
    store.dependencies.rules.saveRule = { _, _, _ in SavedRule(switchedOff: [UUID(2): "rule 2"]) }

    await store.send(.editor(.mapLocal(.binding(.set(\.draft.matchLimitChoice, .everyTime)))))
    await store.send(.editor(.mapLocal(closes ? .saveTapped : .saveShortcutPressed)))
    await store.receive(closes ? \.editor.mapLocal.delegate.saved : \.editor.mapLocal.delegate.savedInPlace)
    await store.finish()

    #expect(replaced.value.isEmpty)
    if closes {
      #expect(store.state.editor == nil)
    } else {
      let saved = try #require(store.state.mapLocalEditor.context?.rule)
      #expect(saved.matchLimit == nil)
    }
  }

  @Test
  func `Reset Count starts the rule's count over, in a Space the person can't edit too`() async {
    let reset = LockIsolated<[Set<UUID>]>([])
    var state = state([rule(1, limit: 1, on: true)])
    state.snapshot.mapLocalMatchCounts = [UUID(1): MapLocalMatchCount(used: 1, limit: 1)]
    let store = TestStore(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.rules.resetMatchCounts = { ids in reset.withValue { $0.append(ids) } }
    }
    store.exhaustivity = .off
    #expect(store.state.snapshot.matchesLeft(for: rule(1, limit: 1, on: true)) == 0)

    await store.send(.workspaceAccessChanged(.viewer))
    await store.send(.resetMatchCountTapped(UUID(1)))
    await store.finish()

    #expect(reset.value == [[UUID(1)]])
  }

  @Test
  func `a count made against another limit doesn't hold`() {
    var snapshot = RulesSnapshot()
    let relimited = rule(1, limit: 3, on: true)
    snapshot.mapLocalMatchCounts = [relimited.id: MapLocalMatchCount(used: 1, limit: 1)]

    #expect(snapshot.matchesLeft(for: relimited) == 3)
    #expect(snapshot.matchesUsed(by: relimited) == 0)
    #expect(snapshot.matchesLeft(for: rule(2, limit: nil, on: true)) == nil)
  }
}
