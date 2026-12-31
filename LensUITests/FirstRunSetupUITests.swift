import XCTest

final class FirstRunSetupUITests: XCTestCase {
  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  func testIntroThroughFirstRunSetupCompletes() {
    let app = launchSetup(step: "intro", fixture: "fresh", signedOut: true)
    defer { app.terminate() }
    completeFirstRun(in: app, capturePrefix: "Light")
  }

  @MainActor
  func testDarkReducedMotionCompletesTheSameFirstRunFlow() {
    let app = launchSetup(step: "intro", fixture: "fresh", signedOut: true, reduceMotion: true, appearance: "dark")
    defer { app.terminate() }
    completeFirstRun(in: app, capturePrefix: "Dark reduced motion")
  }

  @MainActor
  func testBackGoesThroughTheGuideAndPendingCaptureCannotAdvance() {
    let app = launchSetup(step: "certificate", fixture: "ready", capturePending: true)
    defer { app.terminate() }
    let window = app.windows["Welcome to Lens"]
    let next = window.buttons["setup-next"]

    assertCopy("Install the Lens", in: window)
    click(next)
    assertCopy("Route your traffic", in: window)
    click(next)
    click(window.buttons["iOS Physical Device"])
    click(next)

    let scenes = Self.iPhoneScenes
    goOn(from: scenes[0], in: window)
    assertScene(scenes[1], in: window)
    click(window.buttons["setup-back"])
    for scene in scenes {
      goOn(from: scene, in: window)
    }

    XCTAssertTrue(window.staticTexts["Open the verification page"].waitForExistence(timeout: 5))
    XCTAssertFalse(next.isEnabled)
    XCTAssertFalse(window.staticTexts["HTTPS capture verified"].exists)
    let prematureAdvance = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"),
      object: next,
    )
    prematureAdvance.isInverted = true
    XCTAssertEqual(XCTWaiter.wait(for: [prematureAdvance], timeout: 2), .completed)
    attach(window, named: "Pending verification keeps Next disabled")

    click(window.buttons["setup-back"])
    goOn(from: scenes[2], in: window)
    XCTAssertTrue(window.staticTexts["Open the verification page"].waitForExistence(timeout: 5))
    XCTAssertFalse(next.isEnabled)

    click(window.buttons["setup-skip"])
    assertCopy("Add some flair", in: window)
    click(window.buttons["setup-back"])
    assertScene(scenes[0], in: window)
    click(window.buttons["setup-skip"])
    assertCopy("Add some flair", in: window)
    click(window.buttons["setup-skip"])
    assertFinalCard(in: window)
    XCTAssertFalse(window.staticTexts["HTTPS capture verified"].exists)
    attach(window, named: "Optional device setup skipped to Lens Card")
  }

  @MainActor
  func testOtherDeviceBranchesReachVerificationAndTheme() {
    for device in ["iOS Simulator", "Android Emulator", "Android Physical Device"] {
      let app = launchSetup(step: "devicesSelect", fixture: "ready")
      let window = app.windows["Welcome to Lens"]
      let next = window.buttons["setup-next"]
      let deviceChoice = window.buttons[device]
      click(deviceChoice)
      XCTAssertTrue(deviceChoice.isSelected)
      click(next)
      let pickerDismissed = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "exists == false"),
        object: deviceChoice,
      )
      XCTAssertEqual(XCTWaiter.wait(for: [pickerDismissed], timeout: 5), .completed)
      if device == "iOS Simulator" {
        attach(window, named: "\(device) — Setup")
        click(next)
      } else {
        let isEmulator = device == "Android Emulator"
        let scenes = [
          isEmulator ? "gear next to AndroidWifi" : "gear next to your network",
          isEmulator ? "Open this address in Chrome" : "Scan with your phone",
          "Follow these steps in Settings",
          "Chrome trusts the certificate you installed",
        ]
        for (number, scene) in scenes.enumerated() {
          goOn(from: scene, in: window, captureName: "\(device) — Setup \(number + 1)")
        }
      }
      XCTAssertTrue(window.staticTexts["HTTPS capture verified"].waitForExistence(timeout: 8))
      click(next)
      assertCopy("Add some flair", in: window)
      app.terminate()
    }
  }

  @MainActor
  private func completeFirstRun(in app: XCUIApplication, capturePrefix: String) {
    let window = app.windows["Welcome to Lens"]
    let introContinue = window.buttons["welcome-intro-continue"]
    XCTAssertTrue(introContinue.waitForExistence(timeout: 15))
    let introFrame = window.frame
    attach(window, named: "\(capturePrefix) — Intro ready")
    click(introContinue)

    let next = window.buttons["setup-next"]
    assertCopy("Install the Lens", in: window)
    XCTAssertTrue(next.waitForExistence(timeout: 5))
    XCTAssertEqual(window.frame.width, introFrame.width, accuracy: 1)
    XCTAssertEqual(window.frame.height, introFrame.height, accuracy: 1)
    XCTAssertFalse(next.isEnabled)
    XCTAssertFalse(window.buttons["setup-skip"].exists)
    click(window.buttons["Install & Trust"])
    XCTAssertTrue(window.staticTexts["Installed & trusted"].waitForExistence(timeout: 5))
    attach(window, named: "\(capturePrefix) — Certificate ready")
    click(next)

    assertCopy("Route your traffic", in: window)
    XCTAssertFalse(next.isEnabled)
    click(window.buttons["setup-system-proxy-toggle"])
    attach(window, named: "\(capturePrefix) — System proxy ready")
    click(next)

    let physicalDevice = window.buttons["iOS Physical Device"]
    click(physicalDevice)
    XCTAssertTrue(physicalDevice.isSelected)
    attach(window, named: "\(capturePrefix) — Device selection")
    click(next)

    for (number, scene) in Self.iPhoneScenes.enumerated() {
      goOn(from: scene, in: window, captureName: "\(capturePrefix) — iPhone \(number + 1)")
    }
    XCTAssertTrue(window.staticTexts["HTTPS capture verified"].waitForExistence(timeout: 8))
    attach(window, named: "\(capturePrefix) — Fixture capture verified")
    click(next)

    assertCopy("Add some flair", in: window)
    assertInside(window, element: next)
    attach(window, named: "\(capturePrefix) — Theme")
    click(next)
    assertFinalCard(in: window)
    XCTAssertFalse(window.buttons["tour-chapter-0"].exists)
    attach(window, named: "\(capturePrefix) — Lens Card")
    click(next)

    XCTAssertTrue(app.buttons["nav-Traffic"].waitForExistence(timeout: 8))
    let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: window)
    XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed)
    attach(app.windows.firstMatch, named: "\(capturePrefix) — Main workspace")

    app.activate()
    let appMenu = app.menuBars.menuBarItems["Lens"]
    appMenu.click()
    appMenu.menuItems["Quit Lens"].click()
    XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
    app.launchEnvironment.removeValue(forKey: "LENS_SETUP_RESET_PROGRESS")
    app.launch()
    app.activate()
    XCTAssertTrue(app.buttons["nav-Traffic"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.windows["Welcome to Lens"].exists)
    XCTAssertFalse(app.windows["Explore Lens Features"].exists)
  }

  @MainActor
  private func launchSetup(
    step: String,
    fixture: String,
    signedOut: Bool = false,
    reduceMotion: Bool = false,
    appearance: String = "light",
    capturePending: Bool = false,
  ) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchEnvironment["LENS_TEST_ISOLATION"] = "1"
    app.launchEnvironment["LENS_UI_TESTING"] = "1"
    app.launchEnvironment["LENS_SETUP_FIXTURE"] = fixture
    if step == "intro" {
      app.launchEnvironment["LENS_SETUP_RESET_PROGRESS"] = "1"
    } else {
      app.launchEnvironment["LENS_ONBOARDING_STEP"] = step
      app.launchArguments += ["-hasCompletedOnboarding", "NO", "-hasCompletedProxySetup", "NO"]
    }
    app.launchEnvironment["LENS_UI_TEST_SIGNED_OUT"] = signedOut ? "1" : "0"
    app.launchEnvironment["LENS_SETUP_REDUCE_MOTION"] = reduceMotion ? "1" : "0"
    app.launchEnvironment["LENS_INTRO_REDUCE_MOTION"] = reduceMotion ? "1" : "0"
    if capturePending {
      app.launchEnvironment["LENS_SETUP_CAPTURE"] = "pending"
    }
    app.launchArguments += [
      "-ApplePersistenceIgnoreState",
      "YES",
      "-onboardingProgressMigrationVersion",
      "1",
      "-appearancePreference",
      appearance,
      "-isCertWarningDismissed",
      "YES",
      "-hasShownDeviceSetup",
      "YES",
    ]
    app.launch()
    app.activate()
    XCTAssertTrue(app.windows["Welcome to Lens"].waitForExistence(timeout: 5))
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    return app
  }

  private static let iPhoneScenes = ["Configure Proxy", "install profile", "Certificate Trust"]

  @MainActor
  private func goOn(from scene: String, in window: XCUIElement, captureName: String? = nil) {
    assertScene(scene, in: window)
    if let captureName {
      attach(window, named: captureName)
    }
    click(window.buttons["setup-next"])
  }

  @MainActor
  private func assertScene(_ text: String, in window: XCUIElement) {
    let copy = window.descendants(matching: .any).matching(
      NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)
    ).firstMatch
    XCTAssertTrue(copy.waitForExistence(timeout: 5))
  }

  @MainActor
  private func click(_ element: XCUIElement) {
    XCTAssertTrue(element.waitForExistence(timeout: 5))
    XCUIApplication().activate()
    let actionable = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"),
      object: element,
    )
    XCTAssertEqual(XCTWaiter.wait(for: [actionable], timeout: 5), .completed)
    element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
  }

  @MainActor
  private func assertCopy(_ prefix: String, in window: XCUIElement) {
    let title = window.staticTexts.matching(
      NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", prefix, prefix)
    ).firstMatch
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    assertInside(window, element: title)
  }

  @MainActor
  private func assertFinalCard(in window: XCUIElement) {
    assertCopy("Welcome to", in: window)
    let next = window.buttons["setup-next"]
    let ready = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label == %@ AND enabled == true", "Get Started"),
      object: next,
    )
    XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
    XCTAssertFalse(window.buttons["setup-back"].exists)
    XCTAssertFalse(window.buttons["setup-skip"].exists)
    assertInside(window, element: next)
  }

  @MainActor
  private func assertInside(_ window: XCUIElement, element: XCUIElement) {
    XCTAssertGreaterThan(element.frame.width, 0)
    XCTAssertGreaterThan(element.frame.height, 0)
    XCTAssertTrue(window.frame.insetBy(dx: -1, dy: -1).contains(element.frame), "Setup content must fit its native window")
  }

  @MainActor
  private func attach(_ window: XCUIElement, named name: String) {
    let attachment = XCTAttachment(screenshot: window.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
