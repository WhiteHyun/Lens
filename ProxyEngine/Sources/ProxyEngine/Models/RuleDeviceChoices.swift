import Foundation

public struct RuleDeviceChoices: Equatable, Sendable {
  public var booted: [RuleDevice] = []
  public var shutdown: [RuleDevice] = []
  public var remote: [RuleDevice] = []
  public private(set) var hasLoaded = false
  private var unlisted: Set<TrafficClientID> = []

  public init() {
  }

  public init(simulators: InstalledSimulators, clients: [TrafficClient]) {
    unlisted = Set(simulators.unlisted.map { .simulator($0.udid) })
    booted = simulators.booted.map(RuleDevice.init(simulator:))
    shutdown = simulators.shutdown.map(RuleDevice.init(simulator:))
    let known = Set(simulators.all.map { TrafficClientID.simulator($0.udid) })
    for device in clients.compactMap(RuleDevice.init) where !known.contains(device.id) {
      if device.simulator == nil {
        remote.append(device)
      } else {
        booted.append(device)
      }
    }
    hasLoaded = true
  }

  @concurrent
  public static func onThisMac(clients: [TrafficClient]) async -> Self {
    Self(simulators: .read(), clients: clients)
  }

  public func current(_ device: RuleDevice) -> RuleDevice {
    for devices in [booted, shutdown, remote] {
      if let current = devices.first(where: { $0.id == device.id }) {
        return current
      }
    }
    return device
  }

  public func isGone(_ device: RuleDevice) -> Bool {
    guard hasLoaded, device.simulator != nil, !unlisted.contains(device.id) else { return false }
    return !(booted + shutdown).contains { $0.id == device.id }
  }

  public func needsChoice(_ devices: [RuleDevice]?) -> Bool {
    devices?.allSatisfy(isGone) ?? false
  }
}
