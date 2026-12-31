import Foundation

public struct InstalledSimulators: Equatable, Sendable {
  public var booted: [TrafficSimulator]
  public var shutdown: [TrafficSimulator]
  public var unlisted: [TrafficSimulator]

  public init(
    booted: [TrafficSimulator] = [],
    shutdown: [TrafficSimulator] = [],
    unlisted: [TrafficSimulator] = [],
  ) {
    self.booted = booted
    self.shutdown = shutdown
    self.unlisted = unlisted
  }

  public var all: [TrafficSimulator] {
    booted + shutdown
  }

  public static var folder: URL {
    URL.libraryDirectory.appending(path: "Developer/CoreSimulator/Devices", directoryHint: .isDirectory)
  }

  private static var unlistedFolders: [URL] {
    ["Developer/XCTestDevices", "Developer/Xcode/UserData/Previews/Simulator Devices"].map {
      URL.libraryDirectory.appending(path: $0, directoryHint: .isDirectory)
    }
  }

  public static func read() -> Self {
    var simulators = read(from: folder)
    simulators.unlisted = unlistedFolders.flatMap { read(from: $0).all }
    return simulators
  }

  public static func read(from folder: URL) -> Self {
    let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    var simulators = Self()
    for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
      guard
        let data = try? Data(contentsOf: folder.appending(path: "device.plist")),
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
        plist["isDeleted"] as? Bool != true
      else { continue }
      let simulator = TrafficSimulator(folder: folder)
      if plist["state"] as? Int == bootedState {
        simulators.booted.append(simulator)
      } else {
        simulators.shutdown.append(simulator)
      }
    }
    simulators.booted.sort(by: isListedBefore)
    simulators.shutdown.sort(by: isListedBefore)
    return simulators
  }

  private static let bootedState = 3

  private static func isListedBefore(_ one: TrafficSimulator, _ other: TrafficSimulator) -> Bool {
    let order = one.description.localizedStandardCompare(other.description)
    return order == .orderedSame ? one.udid < other.udid : order == .orderedAscending
  }
}
