import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RewriteEditorFeature
import RuleDevicesFeature
import RuleEditorFeature
import RulesClient
import Testing
@testable import RulesFeature

@MainActor
struct RuleDevicesPageTests {
  private let pro: RuleDevice = .init(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
  private let duo: RuleDevice = .init(simulator: TrafficSimulator(udid: "BBBB", name: "iPhone Duo"))
  private let outer: UUID = .init(100)
  private let inner: UUID = .init(101)
  private let rule: RewriteRule = .init(id: UUID(1), name: "Debug header", matchPattern: "*/orders")

  private func snapshot(
    outer: [RuleDevice]? = nil,
    inner: [RuleDevice]? = nil,
    rule devices: [RuleDevice]? = nil,
  ) -> RulesSnapshot {
    RulesSnapshot(rewrite: [rule], tree: RuleTree(
      folders: [
        .init(id: self.outer, name: "Checkout", sortOrder: 0, devices: outer),
        .init(id: self.inner, parentFolderID: self.outer, name: "Cards", sortOrder: 0, devices: inner),
      ],
      rules: [.init(id: rule.id, kind: .rewrite, folderID: self.inner, sortOrder: 0, devices: devices)],
    ))
  }

  private func state(_ snapshot: RulesSnapshot) -> RulesFeature.State {
    var state = RulesFeature.State()
    state.snapshot = snapshot
    return state
  }

  @Test
  func `a badge stands at the outermost item that has devices, and nowhere inside it`() {
    let own = state(snapshot(rule: [pro]))
    #expect(own.devices(of: .folder(outer)) == nil)
    #expect(own.devices(of: .folder(inner)) == nil)
    #expect(own.devices(of: .rule(rule.id)) == [pro])

    let all = state(snapshot(outer: [duo], inner: [pro], rule: [pro]))
    #expect(all.devices(of: .folder(outer)) == [duo])
    #expect(all.devices(of: .folder(inner)) == nil)
    #expect(all.devices(of: .rule(rule.id)) == nil)
  }

  @Test
  func `Sent From… opens the folder's list, and not where a folder above decides`() async {
    let store = TestStore(initialState: state(snapshot(outer: [duo]))) {
      RulesFeature()
    }

    await store.send(.folderDevicesTapped(outer)) {
      $0.folderDevices = RuleDevicePicker.State(item: .folder(outer), chosen: [duo])
    }
    await store.send(.folderDevices(.dismiss)) {
      $0.folderDevices = nil
    }
    await store.send(.folderDevicesTapped(inner))
  }

  @Test
  func `a viewer chooses devices in a team's Space, and over iCloud for a folder that is limited`() async {
    var state = state(snapshot())
    state.access = .viewer
    #expect(!state.canChooseDevices(ofFolder: outer))
    state.snapshot.localSwitches = true
    #expect(state.canChooseDevices(ofFolder: outer))
    #expect(!state.canEdit)

    state.snapshot = snapshot(outer: [])
    let store = TestStore(initialState: state) {
      RulesFeature()
    }
    await store.send(.folderDevicesTapped(outer)) {
      $0.folderDevices = RuleDevicePicker.State(item: .folder(outer), chosen: [], keepsLimit: true)
    }
  }

  @Test
  func `the list closes with its folder, and once a folder above it decides`() async {
    var state = state(snapshot())
    state.folderDevices = RuleDevicePicker.State(item: .folder(inner), chosen: nil)
    let store = TestStore(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.rules.deviceChoices = { .init() }
    }
    store.exhaustivity = .off

    await store.send(.snapshotLoaded(snapshot(inner: [pro])))
    #expect(store.state.folderDevices?.chosen == [pro])

    await store.send(.snapshotLoaded(snapshot(outer: [duo], inner: [pro])))
    #expect(store.state.folderDevices == nil)

    await store.send(.snapshotLoaded(snapshot()))
    await store.send(.folderDevicesTapped(inner))
    #expect(store.state.folderDevices != nil)
    await store.send(.snapshotLoaded(RulesSnapshot()))
    #expect(store.state.folderDevices == nil)
    await store.finish()
  }

  @Test
  func `the names of the devices are read again when the rules name other devices`() async {
    let reads = LockIsolated(0)
    let loaded = RuleDeviceChoices(simulators: InstalledSimulators(booted: [duo].compactMap(\.simulator)), clients: [])
    let store = TestStore(initialState: RulesFeature.State()) {
      RulesFeature()
    } withDependencies: {
      $0.rules.deviceChoices = {
        reads.withValue { $0 += 1 }
        return loaded
      }
    }
    store.exhaustivity = .off

    await store.send(.snapshotLoaded(snapshot()))
    await store.finish()
    #expect(reads.value == 0)

    await store.send(.snapshotLoaded(snapshot(rule: [pro])))
    await store.receive(.deviceChoicesLoaded(loaded))
    #expect(store.state.deviceChoices == loaded)

    var switched = snapshot(rule: [pro])
    switched.rewrite[0].isEnabled = false
    await store.send(.snapshotLoaded(switched))
    await store.finish()
    #expect(reads.value == 1)
  }

  @Test
  func `a simulator deleted in Xcode shows on its rule once the page does`() async {
    let none = RuleDeviceChoices(simulators: InstalledSimulators(), clients: [])
    var state = state(snapshot(rule: [pro]))
    state.deviceChoices = RuleDeviceChoices(
      simulators: InstalledSimulators(booted: [pro].compactMap(\.simulator)),
      clients: [],
    )
    #expect(!state.deviceChoices.needsChoice([pro]))
    let store = TestStore(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.rules.deviceChoices = { none }
    }

    await store.send(.pageShown)
    await store.receive(\.deviceChoicesLoaded) {
      $0.deviceChoices = none
    }
    #expect(store.state.deviceChoices.needsChoice([pro]))
  }

  @Test
  func `without devices in the rules there is nothing to read them for`() async {
    let store = TestStore(initialState: state(snapshot())) {
      RulesFeature()
    }

    await store.send(.pageShown)
  }

  @Test
  func `choosing devices in the open editor is no unsaved change`() async throws {
    let store = TestStore(initialState: state(snapshot())) {
      RulesFeature()
    } withDependencies: {
      $0.rules.setDevices = { _, _ in true }
      $0.rules.deviceChoices = { .init() }
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off

    await store.send(.ruleTapped(rule.id))
    await store.send(.editor(.rewrite(.sentFrom(.chooseTapped))))
    await store.send(.editor(.rewrite(.sentFrom(.picker(.presented(.binding(.set(\.[isChosen: pro], true))))))))
    await store.finish()

    let editor = try #require(store.state.editor?.rewrite)
    #expect(editor.sentFrom.applied == [pro])
    #expect(!editor.hasChanges)

    await store.send(.editor(.rewrite(.sentFrom(.picker(.dismiss)))))
    await store.send(.snapshotLoaded(snapshot(rule: [duo])))
    #expect(store.state.editor?.rewrite?.sentFrom.applied == [duo])
    #expect(store.state.editor?.rewrite?.hasChanges == false)
    await store.finish()
  }
}
