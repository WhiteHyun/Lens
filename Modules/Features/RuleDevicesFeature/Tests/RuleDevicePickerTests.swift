import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RulesClient
import Testing
@testable import RuleDevicesFeature

@MainActor
struct RuleDevicePickerTests {
  private let pro: RuleDevice = .init(simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro"))
  private let duo: RuleDevice = .init(simulator: TrafficSimulator(udid: "BBBB", name: "iPhone Duo"))
  private let item: RuleTree.Item = .rule(UUID(1))

  private func tree(_ devices: [RuleDevice]?) -> RuleTree {
    RuleTree(
      folders: [],
      rules: [.init(id: UUID(1), kind: .mapLocal, folderID: nil, sortOrder: 0, isEnabled: true, devices: devices)],
    )
  }

  private func choices(booted: [RuleDevice], shutdown: [RuleDevice] = []) -> RuleDeviceChoices {
    RuleDeviceChoices(
      simulators: InstalledSimulators(booted: booted.compactMap(\.simulator), shutdown: shutdown.compactMap(\.simulator)),
      clients: [],
    )
  }

  @Test
  func `each tick is saved at once, and unticking the last is for every device`() async {
    let saved = LockIsolated<[[RuleDevice]?]>([])
    let store = TestStore(initialState: RuleDevicePicker.State(item: item, chosen: nil)) {
      RuleDevicePicker()
    } withDependencies: {
      $0.rules.setDevices = { devices, item in
        #expect(item == .rule(UUID(1)))
        saved.withValue { $0.append(devices) }
        return true
      }
    }

    await store.send(.binding(.set(\.[isChosen: pro], true))) {
      $0.chosen = [pro]
      $0.savesUnderWay = 1
    }
    await store.receive(.saved([pro], succeeded: true)) {
      $0.saved = [pro]
      $0.savesUnderWay = 0
    }
    await store.send(.binding(.set(\.[isChosen: duo], true))) {
      $0.chosen = [pro, duo]
      $0.savesUnderWay = 1
    }
    await store.receive(.saved([pro, duo], succeeded: true)) {
      $0.saved = [pro, duo]
      $0.savesUnderWay = 0
    }
    await store.send(.binding(.set(\.[isChosen: pro], false))) {
      $0.chosen = [duo]
      $0.savesUnderWay = 1
    }
    await store.receive(.saved([duo], succeeded: true)) {
      $0.saved = [duo]
      $0.savesUnderWay = 0
    }
    await store.send(.binding(.set(\.[isChosen: duo], false))) {
      $0.chosen = nil
      $0.savesUnderWay = 1
    }
    await store.receive(.saved(nil, succeeded: true)) {
      $0.saved = nil
      $0.savesUnderWay = 0
    }
    #expect(saved.value == [[pro], [pro, duo], [duo], nil])
  }

  @Test
  func `where the limit stays, no tick makes it every device`() {
    var state = RuleDevicePicker.State(item: item, chosen: [], keepsLimit: true)

    state.isAnyDevice = true
    #expect(state.chosen == [])
    state[isChosen: pro] = true
    #expect(state.chosen == [pro])
    state[isChosen: pro] = false
    #expect(state.chosen == [])
  }

  @Test
  func `a save that fails puts the ticks back`() async {
    let store = TestStore(initialState: RuleDevicePicker.State(item: item, chosen: [pro])) {
      RuleDevicePicker()
    } withDependencies: {
      $0.rules.setDevices = { _, _ in false }
    }

    await store.send(.binding(.set(\.isAnyDevice, true))) {
      $0.chosen = nil
      $0.savesUnderWay = 1
    }
    await store.receive(.saved(nil, succeeded: false)) {
      $0.chosen = [pro]
      $0.savesUnderWay = 0
    }
  }

  @Test
  func `rules from before a tick don't take it back, and somebody else's choice shows`() {
    var state = RuleDevicePicker.State(item: item, chosen: nil)
    state.chosen = [pro]
    state.saved = [pro]

    state.follow(tree(nil))
    #expect(state.chosen == [pro])

    state.follow(tree([pro]))
    #expect(state.chosen == [pro])

    state.follow(tree([duo]))
    #expect(state.chosen == [duo])
    #expect(state.saved == [duo])
  }

  @Test
  func `rules that come while a tick is being saved leave it`() {
    var state = RuleDevicePicker.State(item: item, chosen: nil)
    state.chosen = [pro, duo]
    state.savesUnderWay = 1

    state.follow(tree([pro]))

    #expect(state.chosen == [pro, duo])
    #expect(state.saved == [pro])
  }

  @Test
  func `a tick drops the simulators that were deleted`() {
    let gone = RuleDevice(simulator: TrafficSimulator(udid: "DEAD", name: "Old iPhone"))
    var state = RuleDevicePicker.State(item: item, chosen: [gone], choices: choices(booted: [pro, duo]))

    state[isChosen: duo] = true

    #expect(state.chosen == [duo])
  }

  @Test
  func `a chosen simulator that doesn't run is shown without opening the list`() async {
    let loaded = choices(booted: [pro], shutdown: [duo])
    let store = TestStore(initialState: RuleDevicePicker.State(item: item, chosen: [duo])) {
      RuleDevicePicker()
    }

    await store.send(.choicesLoaded(loaded)) {
      $0.choices = loaded
      $0.showsShutdown = true
    }
    await store.send(.shutdownDisclosureTapped) {
      $0.showsShutdown = false
    }

    let renamed = choices(booted: [pro], shutdown: [duo, RuleDevice(simulator: TrafficSimulator(udid: "NEW", name: "New"))])
    await store.send(.choicesLoaded(renamed)) {
      $0.choices = renamed
    }
  }

  @Test
  func `a chosen copy for parallel tests keeps its box when its traffic is cleared`() {
    let clone = RuleDevice(simulator: TrafficSimulator(udid: "CCCC", name: "Clone 1 of iPhone 17 Pro"))
    let choices = RuleDeviceChoices(
      simulators: InstalledSimulators(booted: [pro].compactMap(\.simulator), unlisted: [clone].compactMap(\.simulator)),
      clients: [],
    )
    var state = RuleDevicePicker.State(item: item, chosen: [clone], choices: choices)
    #expect(state.runningSimulators == [pro, clone])

    state[isChosen: pro] = true
    #expect(state.chosen == [clone, pro])
    state[isChosen: clone] = false
    #expect(state.chosen == [pro])
    #expect(state.runningSimulators == [pro])
  }

  @Test
  func `it is shown too where the simulators were read before, and once it stops`() {
    let known = choices(booted: [pro], shutdown: [duo])
    #expect(RuleDevicePicker.State(item: item, chosen: [duo], choices: known).showsShutdown)

    let running = RuleDevicePicker.State(item: item, chosen: [pro], choices: known)
    #expect(!running.showsShutdown)
    #expect(running.stopped(since: known, in: choices(booted: [], shutdown: [duo, pro])) == [pro])
  }

  @Test
  func `the list follows the simulators while it shows`() async {
    let clock = TestClock()
    let off = choices(booted: [], shutdown: [pro])
    let running = choices(booted: [pro])
    let now = LockIsolated(off)
    let store = TestStore(initialState: RuleDevicePicker.State(item: item, chosen: nil)) {
      RuleDevicePicker()
    } withDependencies: {
      $0.continuousClock = clock
      $0.rules.deviceChoices = { now.value }
    }

    let task = await store.send(.task)
    await store.receive(.choicesLoaded(off)) {
      $0.choices = off
    }
    now.setValue(running)
    await clock.advance(by: .seconds(2))
    await store.receive(.choicesLoaded(running)) {
      $0.choices = running
    }
    await task.cancel()
  }
}
