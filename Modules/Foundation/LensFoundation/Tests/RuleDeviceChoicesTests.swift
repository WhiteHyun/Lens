import Foundation
import ProxyEngine
import Testing
@testable import LensFoundation

struct RuleDeviceChoicesTests {
  private let pro: TrafficSimulator = .init(udid: "AAAA", name: "iPhone 17 Pro")
  private let duo: TrafficSimulator = .init(udid: "BBBB", name: "iPhone Duo")

  @Test
  func `simulators come from Xcode's list, and phones from the traffic`() {
    let clone = TrafficSimulator(udid: "CCCC", name: "Clone 1 of iPhone 17 Pro")
    let choices = RuleDeviceChoices(
      simulators: InstalledSimulators(booted: [pro], shutdown: [duo]),
      clients: [
        TrafficClient(id: .thisMac),
        TrafficClient(id: .lens),
        TrafficClient(id: .device("192.168.0.24"), platform: .iPhone),
        TrafficClient(id: .simulator("AAAA"), simulator: pro),
        TrafficClient(id: .simulator("CCCC"), simulator: clone),
      ],
    )

    #expect(choices.booted.map(\.name) == ["iPhone 17 Pro", "Clone 1 of iPhone 17 Pro"])
    #expect(choices.shutdown.map(\.name) == ["iPhone Duo"])
    #expect(choices.remote.map(\.id) == [.device("192.168.0.24")])
  }

  @Test
  func `a rule needs another choice once all of its simulators are gone`() {
    let gone = RuleDevice(simulator: TrafficSimulator(udid: "DEAD", name: "Old iPhone"))
    let here = RuleDevice(simulator: duo)
    let phone = RuleDevice(address: "192.168.0.24")
    let choices = RuleDeviceChoices(simulators: InstalledSimulators(shutdown: [duo]), clients: [])

    #expect(choices.needsChoice([]))
    #expect(choices.needsChoice([gone]))
    #expect(!choices.needsChoice([gone, here]))
    #expect(!choices.needsChoice([phone]))
    #expect(!choices.needsChoice(nil))
    #expect(!RuleDeviceChoices().needsChoice([gone]))
  }

  @Test
  func `a copy for parallel tests isn't gone when its traffic is cleared`() {
    let clone = TrafficSimulator(udid: "CCCC", name: "Clone 1 of iPhone 17 Pro")
    let choices = RuleDeviceChoices(simulators: InstalledSimulators(booted: [pro], unlisted: [clone]), clients: [])

    #expect(!choices.isGone(RuleDevice(simulator: clone)))
    #expect(!choices.needsChoice([RuleDevice(simulator: clone)]))
    #expect(choices.booted.map(\.name) == ["iPhone 17 Pro"])
    #expect(choices.isGone(RuleDevice(simulator: duo)))
  }

  @Test
  func `a renamed simulator is called what it is called now`() {
    let chosen = RuleDevice(simulator: TrafficSimulator(udid: "AAAA", name: "Old name"))
    let choices = RuleDeviceChoices(simulators: InstalledSimulators(booted: [pro]), clients: [])

    #expect(choices.current(chosen).name == "iPhone 17 Pro")
    #expect([chosen].map(choices.current).summary == "iPhone 17 Pro")
    #expect([RuleDevice(simulator: pro), RuleDevice(simulator: duo)].summary == "iPhone 17 Pro and 1 more")
  }
}
