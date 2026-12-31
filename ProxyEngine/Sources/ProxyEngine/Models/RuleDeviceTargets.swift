import Foundation

public struct RuleDeviceTargets: Equatable, Sendable {
  public var devices: [UUID: Set<TrafficClientID>]

  public init(_ devices: [UUID: Set<TrafficClientID>] = [:]) {
    self.devices = devices
  }

  public var isEmpty: Bool {
    devices.isEmpty
  }

  public func applies(_ ruleID: UUID, to sender: TrafficClientID) -> Bool {
    guard let targets = devices[ruleID] else { return true }
    return targets.contains(sender)
  }
}
