import AppKit
import LensMCPProtocol

public enum LensAppLauncher {
  public static func launch() async -> Bool {
    guard isMCPEnabled(), let url = appURL() else { return false }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    configuration.hides = true
    configuration.addsToRecentItems = false
    do {
      _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
      return true
    } catch {
      return false
    }
  }

  public static func wakeCore() async -> Bool {
    guard isMCPEnabled() else { return false }
    return await CoreLaunch.kickstart()
  }

  public static func wakeCoreOrLaunch(socketPath: String = MCPWire.defaultSocketPath()) async -> Bool {
    if await wakeCore() {
      for _ in 0 ..< 12 {
        if let fd = try? UnixSocket.connect(path: socketPath) {
          Darwin.close(fd)
          return true
        }
        try? await Task.sleep(for: .milliseconds(250))
      }
    }
    return await launch()
  }

  static func appURL(executable: URL? = Bundle.main.executableURL) -> URL? {
    let bundle = executable?
      .resolvingSymlinksInPath()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    if let bundle, bundle.pathExtension == "app" {
      return bundle
    }
    return NSWorkspace.shared.urlForApplication(withBundleIdentifier: LensPreferences.domain)
  }

  private static func isMCPEnabled() -> Bool {
    LensPreferences.isMCPEnabled()
  }
}
