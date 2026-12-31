import XCTest

final class FeatureTourUITests: XCTestCase {
  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  private func launchRequiredSetup(reduceMotion: Bool = false) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchEnvironment["LENS_TEST_ISOLATION"] = "1"
    app.launchEnvironment["LENS_UI_TESTING"] = "1"
    app.launchEnvironment["LENS_SETUP_FIXTURE"] = "ready"
    app.launchEnvironment["LENS_ONBOARDING_STEP"] = "theme"
    app.launchEnvironment["LENS_SETUP_REDUCE_MOTION"] = reduceMotion ? "1" : "0"
    app.launchEnvironment["LENS_TOUR_REDUCE_MOTION"] = reduceMotion ? "1" : "0"
    app.launchArguments += [
      "-ApplePersistenceIgnoreState",
      "YES",
      "-hasCompletedOnboarding",
      "NO",
      "-hasCompletedProxySetup",
      "NO",
    ]
    app.launch()
    app.activate()
    XCTAssertTrue(app.windows["Welcome to Lens"].buttons["setup-next"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["tour-chapter-0"].exists)
    return app
  }

  @MainActor
  private func openHelpTour(in app: XCUIApplication) -> XCUIElement {
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    let helpMenu = app.menuBars.menuBarItems["Help"]
    helpMenu.click()
    helpMenu.menuItems["Explore Lens Features"].click()
    let window = app.windows["Explore Lens Features"]
    XCTAssertTrue(window.waitForExistence(timeout: 5))
    XCTAssertTrue(window.buttons["tour-chapter-0"].waitForExistence(timeout: 5))
    return window
  }

  @MainActor
  func testHelpTourAutomaticallyAdvancesAndKeepsManualSelectionPaused() {
    let app = launchRequiredSetup()
    defer { app.terminate() }
    let replayWindow = openHelpTour(in: app)

    let spacesSelected = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "selected == true"),
      object: replayWindow.buttons["tour-chapter-1"],
    )
    XCTAssertEqual(XCTWaiter.wait(for: [spacesSelected], timeout: 14), .completed)

    let toggle = replayWindow.buttons["tour-playback-toggle"]
    toggle.click()
    XCTAssertEqual(toggle.label, "Resume tour")
    let replay = replayWindow.buttons["tour-chapter-3"]
    replay.click()
    XCTAssertTrue(replay.isSelected)
    let unexpectedAdvance = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "selected == false"),
      object: replay,
    )
    unexpectedAdvance.isInverted = true
    XCTAssertEqual(XCTWaiter.wait(for: [unexpectedAdvance], timeout: 9), .completed)

    toggle.click()
    let inspectSelected = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "selected == true"),
      object: replayWindow.buttons["tour-chapter-0"],
    )
    XCTAssertEqual(XCTWaiter.wait(for: [inspectSelected], timeout: 12), .completed)

    let attachment = XCTAttachment(screenshot: replayWindow.screenshot())
    attachment.name = "Optional Help tour"
    attachment.lifetime = .keepAlways
    add(attachment)
    replayWindow.buttons["tour-continue"].click()
    assertDismissed(replayWindow)
    assertRequiredThemeStillPresent(in: app)
  }

  @MainActor
  func testBackgroundTourSuspendsAndResumesWithoutSkippingChapters() {
    let app = launchRequiredSetup()
    defer { app.terminate() }
    let window = openHelpTour(in: app)
    let inspect = window.buttons["tour-chapter-0"]
    inspect.click()

    XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
    XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
    let unexpectedAdvance = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "selected == false"),
      object: inspect,
    )
    unexpectedAdvance.isInverted = true
    XCTAssertEqual(XCTWaiter.wait(for: [unexpectedAdvance], timeout: 10), .completed)

    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    window.click()
    XCTAssertTrue(inspect.isSelected)
    let resumed = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "selected == true"),
      object: window.buttons["tour-chapter-1"],
    )
    XCTAssertEqual(XCTWaiter.wait(for: [resumed], timeout: 12), .completed)
  }

  @MainActor
  func testReducedMotionAndHelpReplayDoNotCompleteRequiredOnboarding() {
    let app = launchRequiredSetup(reduceMotion: true)
    defer { app.terminate() }
    let replayWindow = openHelpTour(in: app)

    XCTAssertFalse(replayWindow.buttons["tour-playback-toggle"].exists)
    for index in 0 ..< 4 {
      let chapter = replayWindow.buttons["tour-chapter-\(index)"]
      chapter.click()
      XCTAssertTrue(chapter.isSelected)
    }
    replayWindow.buttons["tour-continue"].click()
    assertDismissed(replayWindow)
    assertRequiredThemeStillPresent(in: app)

    _ = openHelpTour(in: app)
    app.typeKey(.escape, modifierFlags: [])
    assertDismissed(replayWindow)
    assertRequiredThemeStillPresent(in: app)

    let setupWindow = app.windows["Welcome to Lens"]
    setupWindow.buttons["setup-next"].click()
    let finalAction = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label == %@", "Get Started"),
      object: setupWindow.buttons["setup-next"],
    )
    XCTAssertEqual(XCTWaiter.wait(for: [finalAction], timeout: 5), .completed)
    XCTAssertFalse(setupWindow.buttons["tour-chapter-0"].exists)
  }

  @MainActor
  private func assertRequiredThemeStillPresent(in app: XCUIApplication) {
    let window = app.windows["Welcome to Lens"]
    XCTAssertTrue(window.buttons["setup-next"].exists)
    XCTAssertEqual(window.buttons["setup-next"].label, "Next")
    XCTAssertTrue(window.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Add some flair", "Add some flair")
    ).firstMatch.exists)
  }

  @MainActor
  private func assertDismissed(_ window: XCUIElement) {
    let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: window)
    XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
  }
}
