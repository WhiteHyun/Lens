import Foundation

public struct RuleDevice: Hashable, Identifiable, Sendable {
  public var id: TrafficClientID
  public var simulator: TrafficSimulator?
  public var platform: ClientPlatform?

  public init(simulator: TrafficSimulator) {
    id = .simulator(simulator.udid)
    self.simulator = simulator
  }

  public init(address: String, platform: ClientPlatform? = nil) {
    id = TrafficClientID(clientAddress: address)
    self.platform = platform
  }

  public init?(_ client: TrafficClient) {
    switch client.id {
    case let .simulator(udid):
      self.init(simulator: client.simulator ?? TrafficSimulator(udid: udid, name: client.name))
    case let .device(address):
      self.init(address: address, platform: client.platform)
    case .lens, .thisMac, .unknown:
      return nil
    }
  }

  public var client: TrafficClient {
    TrafficClient(id: id, platform: platform, simulator: simulator)
  }
}

extension RuleDevice: Codable {
  private enum CodingKeys: String, CodingKey {
    case simulator
    case address
    case platform
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    if let simulator = try container.decodeIfPresent(TrafficSimulator.self, forKey: .simulator) {
      self.init(simulator: simulator)
    } else {
      try self.init(
        address: container.decode(String.self, forKey: .address),
        platform: container.decodeIfPresent(String.self, forKey: .platform).flatMap(ClientPlatform.init(rawValue:)),
      )
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encodeIfPresent(simulator, forKey: .simulator)
    try container.encodeIfPresent(id.address, forKey: .address)
    try container.encodeIfPresent(platform?.rawValue, forKey: .platform)
  }
}

extension RuleDeviceTargets {
  public init(_ devices: [UUID: [RuleDevice]]) {
    self.init(devices.mapValues { Set($0.map(\.id)) })
  }
}
