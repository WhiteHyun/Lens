import Foundation

public struct TrafficClientApp: Hashable, Sendable, Codable, Identifiable {
  public var name: String
  public var bundleIdentifier: String?
  public var path: String
  public var simulator: TrafficSimulator?

  public init(name: String, bundleIdentifier: String? = nil, path: String, simulator: TrafficSimulator? = nil) {
    self.name = name
    self.bundleIdentifier = bundleIdentifier
    self.path = path
    self.simulator = simulator
  }

  public var id: String {
    bundleIdentifier ?? path
  }

  var missesSimulator: Bool {
    simulator == nil && TrafficSimulator.runsApp(at: path)
  }

  public static func name(readFromID id: ID) -> String {
    guard id.hasPrefix("/") else { return id }
    let file = (id as NSString).lastPathComponent
    return file.hasSuffix(".app") ? (file as NSString).deletingPathExtension : file
  }
}

extension TrafficClientApp {
  public static func bundlePath(ofExecutable executable: String) -> String? {
    let components = executable.split(separator: "/", omittingEmptySubsequences: true)
    var bundleEnd: Int?
    var passedApplications = false
    for (index, component) in components.enumerated() {
      if component.hasSuffix(".app"), index < components.count - 1 {
        if bundleEnd == nil || passedApplications {
          bundleEnd = index
          passedApplications = false
        }
      } else if component == "Applications", bundleEnd != nil {
        passedApplications = true
      }
    }
    return bundleEnd.map { "/" + components[...$0].joined(separator: "/") }
  }

  public static func isSharedService(executable: String) -> Bool {
    bundlePath(ofExecutable: executable) == nil
      && (executable.contains(".xpc/") || executable.contains(".framework/"))
  }

  public static func make(
    executable: String,
    info: (_ bundlePath: String) -> [String: Any]? = { Bundle(path: $0)?.infoDictionary },
  ) -> TrafficClientApp {
    guard let bundle = bundlePath(ofExecutable: executable) else {
      return TrafficClientApp(name: (executable as NSString).lastPathComponent, path: executable)
    }
    let plist = info(bundle)
    func text(_ key: String) -> String? {
      guard let value = plist?[key] as? String, !value.isEmpty else { return nil }
      return value
    }
    let fileName = ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
    return TrafficClientApp(
      name: text("CFBundleDisplayName") ?? text("CFBundleName") ?? fileName,
      bundleIdentifier: text("CFBundleIdentifier"),
      path: bundle,
    )
  }
}
