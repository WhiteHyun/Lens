import Foundation

public struct TrafficSimulator: Hashable, Sendable, Codable, Identifiable {
  public var udid: String
  public var name: String
  public var model: String?
  public var system: String?

  public init(udid: String, name: String, model: String? = nil, system: String? = nil) {
    self.udid = udid
    self.name = name
    self.model = model
    self.system = system
  }

  public var id: String {
    udid
  }

  public var description: String {
    system.map { "\(name) · \($0)" } ?? name
  }

  public var originalName: String {
    guard
      let match = name.wholeMatch(of: /Clone \d+ of (.+)/)
    else { return name }
    return String(match.1)
  }
}

extension TrafficSimulator {
  static func folder(inLaunchArguments arguments: [String]) -> URL? {
    arguments.dropFirst().lazy.compactMap(folder(holding:)).first
  }

  private static func folder(holding path: String) -> URL? {
    let components = path.split(separator: "/")
    guard
      let data = components.lastIndex(of: "data"), data > 0,
      UUID(uuidString: String(components[data - 1])) != nil
    else { return nil }
    return URL(filePath: "/" + components[..<data].joined(separator: "/"), directoryHint: .isDirectory)
  }

  static func runsApp(at path: String) -> Bool {
    folder(holding: path) != nil || path.contains(".simruntime/")
  }

  public init(folder: URL) {
    let file = folder.appending(path: "device.plist")
    let plist = (try? Data(contentsOf: file))
      .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
    let udid = plist?["UDID"] as? String ?? folder.lastPathComponent
    self.init(
      udid: udid.uppercased(),
      name: (plist?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Simulator",
      model: (plist?["deviceType"] as? String).flatMap { $0.split(separator: ".").last.map(String.init) },
      system: (plist?["runtime"] as? String).flatMap(Self.system(ofRuntime:)),
    )
  }

  static func system(ofRuntime identifier: String) -> String? {
    guard let runtime = identifier.split(separator: ".").last else { return nil }
    let parts = runtime.split(separator: "-")
    guard let platform = parts.first else { return nil }
    let version = parts.dropFirst().prefix { $0.allSatisfy(\.isNumber) }.joined(separator: ".")
    let name = platform == "xrOS" ? "visionOS" : String(platform)
    return version.isEmpty ? name : "\(name) \(version)"
  }
}
