import XCTest

final class LensUITests: XCTestCase {
  private var launchedApp: XCUIApplication?

  private var app: XCUIApplication {
    guard let launchedApp else {
      fatalError("LensUITests accessed the app before setUpWithError launched it.")
    }
    return launchedApp
  }

  override func setUpWithError() throws {
    continueAfterFailure = false
    launchedApp = MainActor.assumeIsolated { Self.launchApp() }
  }

  @MainActor
  private static func launchApp() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchEnvironment["LENS_TEST_ISOLATION"] = "1"
    app.launchEnvironment["LENS_UI_TESTING"] = "1"
    app.launchArguments += ["-isCertWarningDismissed", "YES"]
    app.launchArguments += ["-hasShownDeviceSetup", "YES"]
    app.launchArguments += ["-hasCompletedOnboarding", "YES"]
    app.launchArguments += ["-hasCompletedProxySetup", "YES", "-onboardingProgressMigrationVersion", "1"]
    app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
    app.launch()
    return app
  }

  @MainActor
  private func clickNavRow(_ title: String) {
    let row = app.buttons["nav-\(title)"]
    guard row.waitForExistence(timeout: 3) else {
      XCTFail("사이드바 nav 행 '\(title)'을 찾을 수 없음")
      return
    }
    row.click()
    usleep(400_000)
  }

  @MainActor
  func testMainWindowExists() {
    XCTAssertTrue(app.windows.count >= 1, "앱에 최소 하나의 윈도우가 있어야 함")
  }

  @MainActor
  func testFirstRunOnboardingInjectsSettingsRouter() {
    app.terminate()
    app.launchEnvironment["LENS_ONBOARDING_STEP"] = "certificate"
    app.launch()

    let certificateTitle = app.staticTexts.matching(
      NSPredicate(format: "value CONTAINS %@", "Install the Lens")
    ).firstMatch
    XCTAssertTrue(
      certificateTitle.waitForExistence(timeout: 5),
      "SettingsRouter를 사용하는 첫 ticket 단계가 크래시 없이 표시되어야 함",
    )
    XCTAssertEqual(app.state, .runningForeground)
  }

  @MainActor
  func testDeviceStatusCardShowsProxyStopped() {
    let card = app.buttons["deviceStatusCard"]
    XCTAssertTrue(card.waitForExistence(timeout: 3), "DeviceStatusCard가 존재해야 함")
    XCTAssertTrue(
      card.label.contains("Proxy Stopped"),
      "초기 상태에서 카드가 'Proxy Stopped'를 표시해야 함 (label: \(card.label))",
    )
  }

  @MainActor
  func testSidebarSpaceMenuExists() {
    XCTAssertTrue(
      app.descendants(matching: .any)["sidebarContextChip"].firstMatch.waitForExistence(timeout: 3),
      "사이드바 머리에 Space 이름 메뉴가 존재해야 함",
    )
  }

  @MainActor
  func testSidebarOverviewRowsExist() {
    for title in ["Traffic", "Sessions", "Collections"] {
      XCTAssertTrue(
        app.buttons["nav-\(title)"].waitForExistence(timeout: 3),
        "'\(title)' OVERVIEW 행이 존재해야 함",
      )
    }
  }

  @MainActor
  func testNavigateToSessionsShowsEmptyLibrary() {
    clickNavRow("Sessions")
    XCTAssertTrue(
      app.staticTexts["No Saved Sessions"].waitForExistence(timeout: 5),
      "비어 있는 Sessions 라이브러리가 표시되어야 함",
    )
  }

  @MainActor
  func testNavigateToCollectionsShowsLibrary() {
    clickNavRow("Collections")
    XCTAssertTrue(
      app.staticTexts["No Collections"].waitForExistence(timeout: 5),
      "비어 있는 Collections 라이브러리가 표시되어야 함",
    )
    let newCollection = app.buttons["New Collection"]
    XCTAssertTrue(newCollection.exists, "새 Collection 생성 버튼이 표시되어야 함")
    XCTAssertTrue(newCollection.isEnabled, "개인 Space에서 Collection을 생성할 수 있어야 함")
  }

  @MainActor
  func testSectionSwitchingRoundtrip() {
    clickNavRow("Sessions")
    XCTAssertTrue(
      app.staticTexts["No Saved Sessions"].waitForExistence(timeout: 5),
      "Sessions로 이동 확인",
    )
    clickNavRow("Traffic")
    XCTAssertTrue(
      app.staticTexts["No Traffic Captured"].waitForExistence(timeout: 5),
      "Traffic으로 돌아오면 빈 상태가 다시 표시되어야 함",
    )
  }

  @MainActor
  func testCaptureControlsExist() {
    for identifier in ["pauseCapture", "clearAll", "recordToggle"] {
      XCTAssertTrue(
        app.buttons[identifier].waitForExistence(timeout: 3),
        "'\(identifier)' 캡처 컨트롤이 존재해야 함",
      )
    }
  }

  @MainActor
  func testSearchFieldExists() {
    XCTAssertTrue(app.textFields["searchField"].waitForExistence(timeout: 3), "검색 필드가 존재해야 함")
  }

  @MainActor
  func testSearchFieldAcceptsInput() {
    let searchField = app.textFields["searchField"]
    XCTAssertTrue(searchField.waitForExistence(timeout: 3))
    searchField.click()
    usleep(200_000)

    searchField.typeText("a")
    let deadline = Date().addingTimeInterval(2)
    while (searchField.value as? String) != "a", Date() < deadline {
      usleep(50000)
    }
    XCTAssertEqual(searchField.value as? String, "a", "검색 필드가 입력을 반영해야 함")
  }

  @MainActor
  func testFilterChipsExist() {
    for chip in ["All", "API", "Errors", "Slow"] {
      XCTAssertTrue(app.buttons[chip].waitForExistence(timeout: 3), "'\(chip)' 필터 칩이 존재해야 함")
    }
  }

  @MainActor
  func testClearAllButtonClickable() {
    let clearButton = app.buttons["clearAll"]
    XCTAssertTrue(clearButton.waitForExistence(timeout: 3))
    XCTAssertTrue(clearButton.isEnabled, "Clear All 버튼은 항상 활성화 상태여야 함")
    clearButton.click()
    XCTAssertTrue(app.windows.count >= 1, "클릭 후에도 앱이 정상 동작해야 함")
  }

  @MainActor
  func testEmptyTrafficStateShowsMessage() {
    let noTraffic = app.staticTexts["No Traffic Captured"]
    XCTAssertTrue(noTraffic.waitForExistence(timeout: 3), "'No Traffic Captured' 메시지가 표시되어야 함")

    let description = app.staticTexts["Start the proxy and send requests to begin capturing traffic."]
    XCTAssertTrue(description.exists, "빈 상태 설명 텍스트가 표시되어야 함")
  }

  @MainActor
  func testSettingsShortcutOpensWindow() {
    let before = app.windows.count
    app.typeKey(",", modifierFlags: .command)

    let deadline = Date().addingTimeInterval(5)
    while app.windows.count <= before, Date() < deadline {
      usleep(200_000)
    }
    XCTAssertGreaterThan(app.windows.count, before, "⌘,가 Settings 윈도우를 열어야 함")
  }

  @MainActor
  func testLaunchPerformance() {
    measure(metrics: [XCTApplicationLaunchMetric()]) {
      app.launch()
    }
  }
}
