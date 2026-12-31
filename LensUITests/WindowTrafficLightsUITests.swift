import XCTest

final class WindowTrafficLightsUITests: XCTestCase {
  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  func testOptionClickZoomsAndRestoresWhilePlainClickTogglesFullScreen() async throws {
    let app = launchWorkspace()
    defer { app.terminate() }
    let window = app.windows.firstMatch
    XCTAssertTrue(window.waitForExistence(timeout: 5))
    try await Task.sleep(for: .milliseconds(600))
    if !systemZoomEnabled(in: app) {
      clickGreen(in: app.windows.firstMatch)
      XCTAssertTrue(systemZoomEnabled(in: app))
    }
    let originalFrame = app.windows.firstMatch.frame

    clickGreen(in: app.windows.firstMatch, modifiers: .option)
    try await waitUntil("Option-click must enlarge the ordinary window without entering full screen") {
      let frame = app.windows.firstMatch.frame
      return frame.width * frame.height > originalFrame.width * originalFrame.height + 100
    }
    XCTAssertTrue(systemZoomEnabled(in: app))
    capture("Option-click — desktop zoom", window: app.windows.firstMatch)

    clickGreen(in: app.windows.firstMatch, modifiers: .option)
    try await waitUntil("A second Option-click must restore the previous frame") {
      self.framesMatch(app.windows.firstMatch.frame, originalFrame)
    }

    clickGreen(in: app.windows.firstMatch)
    XCTAssertFalse(systemZoomEnabled(in: app))
    XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5))
    capture("Plain click — full screen", window: app.windows.firstMatch)

    clickGreen(in: app.windows.firstMatch)
    try await waitUntil("The green button must leave full screen and restore the original frame") {
      self.framesMatch(app.windows.firstMatch.frame, originalFrame)
    }
    XCTAssertTrue(systemZoomEnabled(in: app))
  }

  @MainActor
  private func launchWorkspace() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchEnvironment["LENS_TEST_ISOLATION"] = "1"
    app.launchEnvironment["LENS_UI_TESTING"] = "1"
    app.launchEnvironment["LENS_RULE_FILTER_QA_WINDOW"] = "1"
    app.launchArguments += [
      "-ApplePersistenceIgnoreState",
      "YES",
      "-hasCompletedOnboarding",
      "YES",
      "-hasCompletedProxySetup",
      "YES",
      "-onboardingProgressMigrationVersion",
      "1",
      "-isCertWarningDismissed",
      "YES",
      "-hasShownDeviceSetup",
      "YES",
    ]
    app.launch()
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    XCTAssertTrue(app.buttons["sidebar-toggle"].waitForExistence(timeout: 5))
    return app
  }

  @MainActor
  private func clickGreen(in window: XCUIElement, modifiers: XCUIElement.KeyModifierFlags = []) {
    let green = window.buttons[XCUIIdentifierFullScreenWindow].firstMatch
    XCTAssertTrue(green.waitForExistence(timeout: 5))
    XCTAssertTrue(green.isHittable)
    let buttonFrame = green.frame
    let windowFrame = window.frame
    let point = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
      dx: buttonFrame.midX - windowFrame.minX,
      dy: buttonFrame.midY - windowFrame.minY,
    ))
    XCUIElement.perform(withKeyModifiers: modifiers) {
      point.click()
    }
  }

  @MainActor
  private func systemZoomEnabled(in app: XCUIApplication) -> Bool {
    app.menuBarItems["Window"].click()
    let zoom = app.menuItems["Zoom"].firstMatch
    XCTAssertTrue(zoom.waitForExistence(timeout: 5))
    let enabled = zoom.isEnabled
    app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.9)).click()
    return enabled
  }

  private func framesMatch(_ actual: CGRect, _ expected: CGRect) -> Bool {
    abs(actual.minX - expected.minX) <= 2 && abs(actual.minY - expected.minY) <= 2
      && abs(actual.width - expected.width) <= 2 && abs(actual.height - expected.height) <= 2
  }

  @MainActor
  private func waitUntil(_ message: String, condition: @MainActor () throws -> Bool) async throws {
    for _ in 0 ..< 100 {
      if try condition() {
        return
      }
      try await Task.sleep(for: .milliseconds(100))
    }
    XCTFail(message)
  }

  @MainActor
  private func capture(_ name: String, window: XCUIElement) {
    let attachment = XCTAttachment(screenshot: window.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
