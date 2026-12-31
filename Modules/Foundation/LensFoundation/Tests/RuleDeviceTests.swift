import CustomDump
import Foundation
import ProxyEngine
import Testing
@testable import LensFoundation

struct RuleDeviceTests {
  private let pro: RuleDevice = .init(
    simulator: TrafficSimulator(udid: "AAAA", name: "iPhone 17 Pro", model: "iPhone-17-Pro", system: "iOS 27.2")
  )
  private let duo: RuleDevice = .init(simulator: TrafficSimulator(udid: "BBBB", name: "iPhone Duo"))
  private let phone: RuleDevice = .init(address: "192.168.0.12", platform: .iPhone)

  private func id(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
  }

  private func tree(outer: [RuleDevice]? = nil, inner: [RuleDevice]? = nil, rule: [RuleDevice]? = nil) -> RuleTree {
    RuleTree(
      folders: [
        .init(id: id(100), name: "Outer", sortOrder: 0, devices: outer),
        .init(id: id(101), parentFolderID: id(100), name: "Inner", sortOrder: 0, devices: inner),
      ],
      rules: [
        .init(id: id(1), kind: .mapLocal, folderID: id(101), sortOrder: 0, devices: rule),
        .init(id: id(2), kind: .rewrite, sortOrder: 1),
      ],
    )
  }

  @Test
  func `a rule nobody chose devices for applies to every one`() {
    #expect(tree().devices(of: .rule(id(1))) == nil)
    #expect(tree().ruleDevices.isEmpty)
  }

  @Test
  func `the outermost folder that chose devices decides for what is in it`() {
    expectNoDifference(tree(rule: [pro]).devices(of: .rule(id(1))), [pro])
    expectNoDifference(tree(inner: [duo], rule: [pro]).devices(of: .rule(id(1))), [duo])

    let both = tree(outer: [phone], inner: [duo], rule: [pro])
    expectNoDifference(both.devices(of: .rule(id(1))), [phone])
    expectNoDifference(both.devices(of: .folder(id(101))), [phone])
    #expect(both.folderChoosingDevices(above: .rule(id(1)))?.id == id(100))
    #expect(both.folderChoosingDevices(above: .folder(id(100))) == nil)
    expectNoDifference(both.ownDevices(of: .rule(id(1))), [pro])
  }

  @Test
  func `the engines get the rules with a choice, also one that has no device here`() {
    let targets = RuleDeviceTargets(tree(rule: []).ruleDevices)

    #expect(!targets.isEmpty)
    #expect(!targets.applies(id(1), to: pro.id))
    #expect(!targets.applies(id(1), to: .thisMac))
    #expect(targets.applies(id(2), to: pro.id))
  }

  @Test
  func `a device is stored with its name, for when it is gone`() throws {
    let data = try JSONEncoder().encode([pro, duo, phone])

    try expectNoDifference(JSONDecoder().decode([RuleDevice].self, from: data), [pro, duo, phone])
    #expect(pro.client.name == "iPhone 17 Pro")
    #expect(phone.client.name == "iPhone")
  }

  @Test
  func `a platform only a later Lens knows is still that device`() throws {
    let data = Data(#"{"address":"192.168.0.30","platform":"glasses"}"#.utf8)

    try expectNoDifference(JSONDecoder().decode(RuleDevice.self, from: data), RuleDevice(address: "192.168.0.30"))
  }

  @Test
  func `only a simulator or another device can be chosen`() {
    #expect(RuleDevice(TrafficClient(id: .thisMac)) == nil)
    #expect(RuleDevice(TrafficClient(id: .lens)) == nil)
    #expect(RuleDevice(TrafficClient(id: .unknown)) == nil)
    #expect(RuleDevice(TrafficClient(id: phone.id, platform: .iPhone)) == phone)
    #expect(RuleDevice(TrafficClient(id: pro.id, simulator: pro.simulator)) == pro)
  }

  @Test
  func `choosing devices counts for a rule or a folder, and opening it to every one doesn't`() {
    let devices = [RuleDevice(address: "192.168.0.24")]
    #expect(FeatureUse.choosingDevices(devices, for: .rule(UUID()), isSaved: true) == .ruleDevicesChosen)
    #expect(FeatureUse.choosingDevices(devices, for: .folder(UUID()), isSaved: true) == .folderDevicesChosen)
    #expect(FeatureUse.choosingDevices(nil, for: .rule(UUID()), isSaved: true) == nil)
    #expect(FeatureUse.choosingDevices([], for: .rule(UUID()), isSaved: true) == nil)
    #expect(FeatureUse.choosingDevices(devices, for: .rule(UUID()), isSaved: false) == .ruleDevicesFailed)
  }
}
