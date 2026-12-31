import Foundation
import Testing
@testable import LensMCPBridge

struct LensAppLauncherTests {
  @Test
  func `the app is the bundle the executable ships in`() {
    let executable = URL(filePath: "/Applications/Lens.app/Contents/MacOS/lens-mcp")

    #expect(LensAppLauncher.appURL(executable: executable)?.path == "/Applications/Lens.app")
  }
}
