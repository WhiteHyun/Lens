import Foundation
import Testing
@testable import LensMCPProtocol

struct CoreLaunchTests {
  @Test
  func `a command that finishes reports its exit status`() async {
    #expect(await CoreLaunch.run("/usr/bin/true", arguments: [], timeout: .seconds(5)) == 0)
    #expect(await CoreLaunch.run("/usr/bin/false", arguments: [], timeout: .seconds(5)) == 1)
  }

  @Test
  func `a command that never returns is stopped at the timeout`() async {
    let started = ContinuousClock.now

    let status = await CoreLaunch.run("/bin/sleep", arguments: ["30"], timeout: .milliseconds(200))

    #expect(status == nil)
    #expect(ContinuousClock.now - started < .seconds(5))
  }

  @Test
  func `a command that can't be run reports nothing`() async {
    #expect(await CoreLaunch.run("/nonexistent/launchctl", arguments: [], timeout: .seconds(1)) == nil)
  }
}

struct HostAppTests {
  @Test
  func `the app's Info.plist names its build`() {
    let host = HostApp(info: [
      "LensAppBundleIdentifier": "com.whitehyun.Lens.dev",
      "LensCoreAgentLabel": "com.whitehyun.Lens.core.dev",
      "LensDataFolder": "Lens Dev",
    ])

    #expect(host == HostApp(
      appBundleIdentifier: "com.whitehyun.Lens.dev",
      coreAgentLabel: "com.whitehyun.Lens.core.dev",
      dataFolder: "Lens Dev",
    ))
  }

  @Test
  func `without one, the release`() {
    #expect(HostApp(info: nil) == .release)
    #expect(HostApp(info: ["CFBundleName": "lens-mcp"]) == .release)
    #expect(HostApp(info: ["LensAppBundleIdentifier": "", "LensDataFolder": ""]) == .release)
  }

  @Test
  func `the lens link reads the app's Info.plist`() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "HostAppTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let contents = root.appending(path: "Lens.app/Contents")
    try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
    let tool = contents.appending(path: "MacOS/lens-mcp")
    try Data().write(to: tool)
    let info: NSDictionary = ["LensAppBundleIdentifier": "com.whitehyun.Lens.dev", "LensDataFolder": "Lens Dev"]
    try info.write(to: contents.appending(path: "Info.plist"))
    let link = root.appending(path: "lens")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tool)

    let found = LensPreferences.hostAppInfo(main: ["CFBundleName": "lens-mcp"], executable: link)

    #expect(HostApp(info: found).appBundleIdentifier == "com.whitehyun.Lens.dev")
    #expect(HostApp(info: found).dataFolder == "Lens Dev")
  }

  @Test
  func `an app's own Info.plist wins`() {
    let main: [String: Any] = ["LensAppBundleIdentifier": "com.whitehyun.Lens"]

    let found = LensPreferences.hostAppInfo(main: main, executable: URL(filePath: "/nonexistent/lens-mcp"))

    #expect(HostApp(info: found) == .release)
  }
}
