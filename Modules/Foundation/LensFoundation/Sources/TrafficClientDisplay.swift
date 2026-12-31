import Foundation
import ProxyEngine

extension TrafficClient {
  public nonisolated func localizedName(locale: Locale = .current) -> String {
    switch id {
    case .lens: name
    case .thisMac: catalogText("This Mac", in: locale)
    case .simulator: simulator?.name ?? catalogText("Simulator", in: locale)
    case .device: platform?.localizedName(locale: locale) ?? catalogText("Device", in: locale)
    case .unknown: catalogText("Unknown", in: locale)
    }
  }

  public nonisolated var symbolName: String {
    switch id {
    case .lens: "paperplane"
    case .thisMac: "macbook"
    case .simulator: simulator?.symbolName ?? "iphone"
    case .device: platform?.symbolName ?? "network"
    case .unknown: "questionmark.circle"
    }
  }

  public nonisolated func localizedDescription(locale: Locale = .current) -> String {
    let name = localizedName(locale: locale)
    return (id.address ?? simulator?.system).map { "\(name) · \($0)" } ?? name
  }

  public nonisolated static func titles(of clients: [TrafficClient], locale: Locale = .current) -> [String] {
    let names = clients.map { $0.localizedName(locale: locale) }
    let descriptions = clients.map { $0.localizedDescription(locale: locale) }
    return clients.indices.map { index in
      let description = descriptions[index]
      if names.count(where: { $0 == names[index] }) == 1 {
        return names[index]
      }
      if let udid = clients[index].simulator?.udid, descriptions.count(where: { $0 == description }) > 1 {
        return "\(description) · \(udid.prefix(4))"
      }
      return description
    }
  }
}

extension TrafficSimulator {
  public nonisolated var symbolName: String {
    switch model.map({ $0.lowercased() }) ?? "" {
    case let model where model.hasPrefix("ipad"): "ipad"
    case let model where model.hasPrefix("apple-watch"): "applewatch"
    case let model where model.hasPrefix("apple-tv"): "appletv"
    case let model where model.hasPrefix("apple-vision"): "visionpro"
    default: "iphone"
    }
  }
}

extension ClientPlatform {
  public nonisolated func localizedName(locale: Locale = .current) -> String {
    switch self {
    case .iPhone, .iPad, .android, .mac, .linux: name
    case .windows: catalogText("Windows PC", in: locale)
    case .apple: catalogText("Apple Device", in: locale)
    }
  }

  public nonisolated var symbolName: String {
    switch self {
    case .iPhone: "iphone"
    case .iPad: "ipad"
    case .android: "smartphone"
    case .mac: "desktopcomputer"
    case .windows, .linux: "pc"
    case .apple: "apple.logo"
    }
  }
}
