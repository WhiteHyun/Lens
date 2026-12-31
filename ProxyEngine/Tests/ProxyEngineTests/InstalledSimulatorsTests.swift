import Foundation
import Testing
@testable import ProxyEngine

struct InstalledSimulatorsTests {
  private func folder(_ plists: [[String: Any]]) throws -> URL {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    for plist in plists {
      let device = try root.appending(path: #require(plist["UDID"] as? String))
      try FileManager.default.createDirectory(at: device, withIntermediateDirectories: true)
      try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        .write(to: device.appending(path: "device.plist"))
    }
    return root
  }

  private func plist(_ udid: UUID, _ name: String, state: Int, isDeleted: Bool = false) -> [String: Any] {
    [
      "UDID": udid.uuidString,
      "name": name,
      "deviceType": "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro",
      "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-27-2",
      "state": state,
      "isDeleted": isDeleted,
    ]
  }

  @Test
  func `the ones that run come apart from the rest, each by name`() throws {
    let duo = UUID()
    let pro = UUID()
    let pad = UUID()
    let booting = UUID()
    let gone = UUID()
    let root = try folder([
      plist(pro, "iPhone 17 Pro", state: 3),
      plist(duo, "iPhone 9", state: 3),
      plist(pad, "iPad", state: 1),
      plist(booting, "Booting", state: 2),
      plist(gone, "Deleted", state: 1, isDeleted: true),
    ])
    defer { try? FileManager.default.removeItem(at: root) }
    try Data().write(to: root.appending(path: "device_set.plist"))
    try FileManager.default.createDirectory(
      at: root.appending(path: UUID().uuidString),
      withIntermediateDirectories: true,
    )

    let simulators = InstalledSimulators.read(from: root)

    #expect(simulators.booted.map(\.name) == ["iPhone 9", "iPhone 17 Pro"])
    #expect(simulators.shutdown.map(\.name) == ["Booting", "iPad"])
    #expect(simulators.booted.last == TrafficSimulator(
      udid: pro.uuidString,
      name: "iPhone 17 Pro",
      model: "iPhone-17-Pro",
      system: "iOS 27.2",
    ))
  }

  @Test
  func `a Mac without simulators has none`() {
    let nowhere = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    #expect(InstalledSimulators.read(from: nowhere) == InstalledSimulators())
  }
}
