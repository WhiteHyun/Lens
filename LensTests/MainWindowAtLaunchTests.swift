import AppKit
import Testing
@testable import Lens

@MainActor
struct MainWindowAtLaunchTests {
  @Test
  func `no window, or only another one, leaves the main window missing`() {
    #expect(AppDelegate.isMainWindowMissing(from: []))
    #expect(AppDelegate.isMainWindowMissing(from: [window("lens-onboarding"), window(nil)]))
  }

  @Test
  func `a main window counts even while it is hidden`() {
    let main = window("lens-main-AppWindow-1")
    main.isInFront = false

    #expect(!AppDelegate.isMainWindowMissing(from: [window("lens-onboarding"), main]))
  }

  private func window(_ identifier: String?) -> MainWindowDouble {
    let window = MainWindowDouble()
    window.identifier = identifier.map { NSUserInterfaceItemIdentifier($0) }
    return window
  }
}
