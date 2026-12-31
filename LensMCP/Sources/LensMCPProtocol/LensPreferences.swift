import Foundation

public enum LensPreferences {
  public static let domain: String = host.appBundleIdentifier
  public static let mcpEnabledKey = "mcp.enabled"
  public static let mcpAllowControlKey = "mcp.allowControl"
  public static let mcpFullToolsKey = "mcp.fullTools"
  public static let mcpRedactSecretsKey = "mcp.redactSecrets"
  public static let mcpExtraRedactedHeadersKey = "mcp.extraRedactedHeaders"

  public static let mapLocalMatchCountsKey = "mapLocal.matchCounts"
  public static let proxyDevicesKey = "proxy.allowedDevices"

  public static func isManaged(_ key: String) -> Bool {
    CFPreferencesAppValueIsForced(key as CFString, domain as CFString)
  }

  public static func bool(_ key: String, default fallback: Bool) -> Bool {
    let domain = domain as CFString
    CFPreferencesAppSynchronize(domain)
    return CFPreferencesCopyAppValue(key as CFString, domain) as? Bool ?? fallback
  }

  public static func strings(_ key: String) -> [String] {
    let domain = domain as CFString
    CFPreferencesAppSynchronize(domain)
    return CFPreferencesCopyAppValue(key as CFString, domain) as? [String] ?? []
  }

  public static let coreOwnsDatabaseKey = "core.ownsDatabase"

  public static func coreOwnsDatabase() -> Bool {
    bool(coreOwnsDatabaseKey, default: true)
  }

  public static func isMCPEnabled() -> Bool {
    bool(mcpEnabledKey, default: false)
  }

  public static let coreAgentLabel: String = host.coreAgentLabel
  public static let dataFolder: String = host.dataFolder

  static let host: HostApp = .init(info: hostAppInfo())

  static func hostAppInfo(
    main: [String: Any]? = Bundle.main.infoDictionary,
    executable: URL? = Bundle.main.executableURL,
  ) -> [String: Any]? {
    if main?[HostApp.appBundleIdentifierKey] != nil {
      return main
    }
    guard let executable = executable?.resolvingSymlinksInPath() else { return nil }
    let info = executable.deletingLastPathComponent().deletingLastPathComponent().appending(path: "Info.plist")
    return NSDictionary(contentsOf: info) as? [String: Any]
  }

  public static let mcpSettingsChanged = Notification.Name("\(domain).mcpSettingsChanged")
}

public struct HostApp: Equatable, Sendable {
  static let appBundleIdentifierKey = "LensAppBundleIdentifier"
  static let coreAgentLabelKey = "LensCoreAgentLabel"
  static let dataFolderKey = "LensDataFolder"

  public var appBundleIdentifier: String
  public var coreAgentLabel: String
  public var dataFolder: String

  public static let release: Self = .init(
    appBundleIdentifier: "com.whitehyun.Lens",
    coreAgentLabel: "com.whitehyun.Lens.core",
    dataFolder: "Lens",
  )

  public init(appBundleIdentifier: String, coreAgentLabel: String, dataFolder: String) {
    self.appBundleIdentifier = appBundleIdentifier
    self.coreAgentLabel = coreAgentLabel
    self.dataFolder = dataFolder
  }

  public init(info: [String: Any]?) {
    func value(_ key: String) -> String? {
      guard let value = info?[key] as? String, !value.isEmpty else { return nil }
      return value
    }
    self.init(
      appBundleIdentifier: value(Self.appBundleIdentifierKey) ?? Self.release.appBundleIdentifier,
      coreAgentLabel: value(Self.coreAgentLabelKey) ?? Self.release.coreAgentLabel,
      dataFolder: value(Self.dataFolderKey) ?? Self.release.dataFolder,
    )
  }
}

extension ClientIdentity {
  public static let lensCLIName = "lens-cli"

  public static func lensCLI(version: String) -> ClientIdentity {
    ClientIdentity(name: lensCLIName, version: version)
  }

  public var displayName: String {
    name == Self.lensCLIName ? "Lens CLI" : name
  }
}
