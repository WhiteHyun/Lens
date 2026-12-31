import XCTest

final class LensUITestsLaunchTests: XCTestCase {
  override class var runsForEachTargetApplicationUIConfiguration: Bool {
    true
  }

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  func testLaunchAndCaptureScreenshot() {
    let app = XCUIApplication()
    app.launchEnvironment["LENS_TEST_ISOLATION"] = "1"
    app.launchEnvironment["LENS_UI_TESTING"] = "1"
    app.launchArguments += ["-isCertWarningDismissed", "YES"]
    app.launchArguments += ["-hasShownDeviceSetup", "YES"]
    app.launchArguments += ["-hasCompletedOnboarding", "YES"]
    app.launchArguments += ["-hasCompletedProxySetup", "YES", "-onboardingProgressMigrationVersion", "1"]
    app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
    app.launch()

    XCTAssertTrue(app.windows.count >= 1)

    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = "Main Window"
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
