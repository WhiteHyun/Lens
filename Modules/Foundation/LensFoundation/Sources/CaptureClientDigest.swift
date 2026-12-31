import Foundation
import ProxyEngine

public nonisolated enum CaptureClientDigest {
  public struct Client: Equatable, Identifiable {
    public var address: String?
    public var origin: TrafficOrigin
    public var count: Int
    public var simulator: TrafficSimulator?

    public var id: String {
      simulator?.udid ?? "\(origin.rawValue)|\(address ?? "")"
    }

    public var label: String {
      if let simulator {
        return simulator.name
      }
      if origin == .unknown {
        return address ?? "Unknown client"
      }
      return origin.displayName
    }

    public var detail: String? {
      if let simulator {
        return simulator.system
      }
      return origin == .unknown ? nil : address
    }

    public var symbolName: String {
      simulator?.symbolName ?? origin.symbolName
    }
  }

  public static func clients(from transactions: [HttpTransaction]) -> [Client] {
    var byAddress = [String?: (origins: [TrafficOrigin: Int], count: Int)]()
    var simulators = [TrafficSimulator.ID: Client]()
    for transaction in transactions {
      let origin = TrafficOrigin.classify(transaction)
      if let simulator = transaction.clientApp?.simulator {
        let address = transaction.clientAddress
        simulators[
          simulator.udid,
          default: Client(address: address, origin: origin, count: 0, simulator: simulator),
        ].count += 1
        continue
      }
      var entry = byAddress[transaction.clientAddress] ?? (origins: [:], count: 0)
      entry.origins[origin, default: 0] += 1
      entry.count += 1
      byAddress[transaction.clientAddress] = entry
    }

    let addressed = byAddress
      .map { address, value in
        let dominant = value.origins.max { lhs, rhs in
          lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key.rawValue > rhs.key.rawValue
        }?.key ?? .unknown
        return Client(address: address, origin: dominant, count: value.count)
      }
    return (addressed + simulators.values)
      .sorted { lhs, rhs in
        lhs.count != rhs.count ? lhs.count > rhs.count : (lhs.address ?? "", lhs.id) < (rhs.address ?? "", rhs.id)
      }
  }

  public static func summary(from transactions: [HttpTransaction]) -> String? {
    summaryText(for: clients(from: transactions))
  }

  public static func summaryText(for clients: [Client]) -> String? {
    guard !clients.isEmpty else { return nil }
    var seen = Set<String>()
    var labels = [String]()
    for client in clients where seen.insert(client.label).inserted {
      labels.append(client.label)
    }
    guard !labels.isEmpty else { return nil }
    if labels.count <= 2 {
      return labels.joined(separator: ", ")
    }
    return "\(labels.prefix(2).joined(separator: ", ")) +\(labels.count - 2)"
  }
}

extension TrafficOrigin {
  public nonisolated func localizedName(locale: Locale = .current) -> String {
    switch self {
    case .lens, .macOSSafari, .iOSSafari, .androidDevice, .unknown: displayName
    case .macOSApp: catalogText("macOS App", in: locale)
    case .iOSDevice: catalogText("iOS Device", in: locale)
    case .iOSSimulator: catalogText("iOS Sim", in: locale)
    case .androidEmulator: catalogText("Android Emulator", in: locale)
    case .nativeApp: catalogText("Native App", in: locale)
    case .bot: catalogText("Bot", in: locale)
    }
  }
}

extension CaptureClientDigest.Client {
  public nonisolated func displayLabel(locale: Locale = .current) -> String {
    if let simulator {
      return simulator.name
    }
    return origin == .unknown ? address ?? catalogText("Unknown client", in: locale) : origin.localizedName(locale: locale)
  }
}

extension CaptureClientDigest {
  public nonisolated static func displaySummary(_ stored: String, locale: Locale = .current) -> String {
    var names = [String: String]()
    for origin in TrafficOrigin.allCases where origin != .unknown {
      names[origin.displayName] = origin.localizedName(locale: locale)
    }
    names["Unknown client"] = catalogText("Unknown client", in: locale)
    let more = stored.range(of: #" \+\d+$"#, options: .regularExpression)
    let labels = String(stored[..<(more?.lowerBound ?? stored.endIndex)])
      .components(separatedBy: ", ")
      .map { names[$0] ?? $0 }
    return labels.joined(separator: ", ") + (more.map { String(stored[$0]) } ?? "")
  }
}
