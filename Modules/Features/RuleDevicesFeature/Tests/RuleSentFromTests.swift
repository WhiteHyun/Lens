import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RuleEditorUI
import RulesClient
import Testing
@testable import RuleDevicesFeature

@MainActor
struct RuleSentFromTests {
  private let pro: RuleDevice = .init(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
  private let duo: RuleDevice = .init(simulator: TrafficSimulator(udid: "BBBB", name: "iPhone Duo"))
  private let phone: RuleDevice = .init(address: "192.168.0.24", platform: .iPhone)

  private func tree(rule: [RuleDevice]?, folder: [RuleDevice]? = nil) -> RuleTree {
    RuleTree(
      folders: [.init(id: UUID(9), name: "Checkout", sortOrder: 0, devices: folder)],
      rules: [.init(id: UUID(1), kind: .rewrite, folderID: UUID(9), sortOrder: 0, isEnabled: true, devices: rule)],
    )
  }

  @Test
  func `the row says the rule's devices, or those of the folder that chooses for it`() {
    var state = RuleSentFrom.State(ruleID: UUID(1))
    #expect(state.title == "Any Device")
    #expect(state.whenDevices == nil)

    state.follow(tree(rule: [pro, duo]))
    #expect(state.title == "iPhone 17 Pro and 1 more")
    #expect(state.folder == nil)
    #expect(state.whenDevices?.ids == [pro.id, duo.id])

    state.follow(tree(rule: [pro, duo], folder: [phone]))
    #expect(state.applied == [phone])
    #expect(state.folder?.name == "Checkout")
    state.follow(tree(rule: [pro, duo]))
    #expect(state.applied == [pro, duo])
  }

  @Test
  func `a rule limited on another Mac asks for a device`() {
    var state = RuleSentFrom.State(ruleID: UUID(1))

    state.follow(tree(rule: []))

    #expect(state.needsChoice)
    #expect(state.title == "Choose a Device")
    #expect(state.whenDevices?.ids == [])
  }

  @Test
  func `somebody who may only view the rule chooses once it is limited`() async {
    let store = TestStore(initialState: RuleSentFrom.State(ruleID: UUID(1), keepsLimit: true)) {
      RuleSentFrom()
    }
    #expect(!store.state.canChoose)
    await store.send(.chooseTapped)

    var limited = store.state
    limited.follow(tree(rule: []))
    #expect(limited.canChoose)
    let other = TestStore(initialState: limited) {
      RuleSentFrom()
    }
    await other.send(.chooseTapped) {
      $0.picker = RuleDevicePicker.State(item: .rule(UUID(1)), chosen: [], keepsLimit: true)
    }
  }

  @Test
  func `devices chosen for a rule that isn't saved yet stay in its row`() async {
    let store = TestStore(initialState: RuleSentFrom.State(ruleID: UUID(5))) {
      RuleSentFrom()
    } withDependencies: {
      $0.rules.setDevices = { _, _ in true }
    }

    await store.send(.chooseTapped) {
      $0.picker = RuleDevicePicker.State(item: .rule(UUID(5)), chosen: nil)
    }
    await store.send(.picker(.presented(.binding(.set(\.[isChosen: pro], true))))) {
      $0.picker?.chosen = [pro]
      $0.picker?.savesUnderWay = 1
      $0.devices = [pro]
    }
    await store.receive(.picker(.presented(.saved([pro], succeeded: true)))) {
      $0.picker?.saved = [pro]
      $0.picker?.savesUnderWay = 0
    }
    await store.send(.picker(.dismiss)) {
      $0.picker = nil
    }

    var state = store.state
    state.follow(tree(rule: nil))
    #expect(state.applied == [pro])
  }

  @Test
  func `where a folder chooses, the list is the folder's`() async {
    var state = RuleSentFrom.State(ruleID: UUID(1))
    state.follow(tree(rule: nil, folder: [pro]))
    let saved = LockIsolated<RuleTree.Item?>(nil)
    let store = TestStore(initialState: state) {
      RuleSentFrom()
    } withDependencies: {
      $0.rules.setDevices = { _, item in
        saved.setValue(item)
        return true
      }
    }

    await store.send(.chooseTapped) {
      $0.picker = RuleDevicePicker.State(item: .folder(UUID(9)), chosen: [pro])
    }
    await store.send(.picker(.presented(.binding(.set(\.isAnyDevice, true))))) {
      $0.picker?.chosen = nil
      $0.picker?.savesUnderWay = 1
      $0.folder?.devices = nil
    }
    await store.receive(.picker(.presented(.saved(nil, succeeded: true)))) {
      $0.picker?.saved = nil
      $0.picker?.savesUnderWay = 0
    }
    #expect(saved.value == .folder(UUID(9)))
    #expect(store.state.applied == nil)

    var open = store.state
    open.follow(tree(rule: [duo]))
    #expect(open.folder != nil)
    #expect(open.picker != nil)

    let closing = TestStore(initialState: open) {
      RuleSentFrom()
    }
    await closing.send(.picker(.dismiss)) {
      $0.picker = nil
      $0.heard = nil
      $0.folder = nil
      $0.devices = [duo]
    }
    #expect(closing.state.title == "iPhone Duo")
  }

  @Test
  func `a list that closes before the rules know the last tick leaves it in the row`() async {
    var state = RuleSentFrom.State(ruleID: UUID(1))
    state.follow(tree(rule: [duo]))
    let store = TestStore(initialState: state) {
      RuleSentFrom()
    } withDependencies: {
      $0.rules.setDevices = { _, _ in true }
    }
    store.exhaustivity = .off

    await store.send(.chooseTapped)
    await store.send(.picker(.presented(.binding(.set(\.[isChosen: pro], true)))))
    await store.send(.picker(.dismiss))
    #expect(store.state.applied == [duo, pro])

    var told = store.state
    told.follow(tree(rule: [duo, pro]))
    #expect(told.applied == [duo, pro])
    await store.finish()
  }
}
