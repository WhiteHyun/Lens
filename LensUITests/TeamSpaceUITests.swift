import AppKit
import XCTest

final class TeamSpaceUITests: XCTestCase {
  private let linkCopied =
    "Copied. If it can't be clicked, use Team Spaces… › Paste Invite Link in a personal Space's menu."

  @MainActor
  private func workspace(board: String) throws -> XCUIApplication {
    continueAfterFailure = false
    guard let raw = ProcessInfo.processInfo.environment["LENS_TEAM_TEST_PORT"], let port = UInt16(raw), port != 0 else {
      throw XCTSkip("Run with the Team Space loopback server.")
    }
    let app = XCUIApplication()
    app.launchEnvironment = [
      "LENS_TEST_ISOLATION": "1",
      "LENS_UI_TESTING": "1",
      "LENS_RULE_FILTER_QA_WINDOW": "1",
      "LENS_TEAM_TEST_BOARD": board,
      "LENS_SUPABASE_URL": "http://127.0.0.1:\(port)",
      "LENS_SUPABASE_PUBLISHABLE_KEY": "sb_publishable_loopback_test",
    ]
    app.launchArguments = [
      "-AppleLanguages",
      "(en)",
      "-AppleLocale",
      "en_US",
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
    return app
  }

  @MainActor
  func testShareJoinAndApplyVersion() throws {
    let board = UUID().uuidString
    let app = try workspace(board: board)
    defer {
      app.terminate()
      NSPasteboard(name: .init("Lens.team-test." + board)).releaseGlobally()
    }

    launch(app, selecting: "Share with Team…")
    createTeamCopy(app)
    press("Copy Invite Link", in: app)
    XCTAssertTrue(app.staticTexts[linkCopied].waitForExistence(timeout: 6))
    press("Copy New Link", in: app)
    XCTAssertTrue(app.staticTexts["The previous link will stop working."].waitForExistence(timeout: 6))
    press("Cancel", in: app)
    teamOption("Advanced Settings", in: app)
    press("Add Mock", in: app)
    press("Save Draft", in: app)
    press("Publish Space", in: app)
    XCTAssertTrue(app.buttons["Version 1"].waitForExistence(timeout: 6))
    app.terminate()

    launch(app, selecting: "Team Spaces…")
    press("Paste Invite Link", in: app)
    press("Join Team", in: app)
    XCTAssertTrue(app.buttons["team-workspace"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.sheets.firstMatch.exists)
    press("Default, Personal Space", in: app)
    XCTAssertTrue(app.buttons["team-share"].waitForExistence(timeout: 8))
    openMenu(app, selecting: "Team Spaces…")
    XCTAssertTrue(app.buttons["Versions"].waitForExistence(timeout: 6))
    XCTAssertFalse(app.buttons["Save Draft"].exists)
    press("Versions", in: app)
    press("Version 1", in: app)
    press("Apply Version", in: app)
    press("Resume Personal Rules", in: app)
    XCTAssertTrue(app.staticTexts["Select a published version to run on this Mac."].waitForExistence(timeout: 6))
    press("Done", in: app)
  }

  @MainActor
  func testNormalEditorsSyncToInvitedViewer() throws {
    let board = UUID().uuidString
    let app = try workspace(board: board)
    defer {
      app.terminate()
      NSPasteboard(name: .init("Lens.team-test." + board)).releaseGlobally()
    }
    func replace(_ id: String, with text: String) {
      let field = app.textFields[id].firstMatch
      if app.state != .runningForeground {
        app.activate()
      }
      XCTAssertTrue(field.waitForExistence(timeout: 5))
      field.click()
      field.typeKey("a", modifierFlags: .command)
      field.typeText(text)
    }

    launch(app, selecting: "Team Spaces…")
    press("New Team", in: app)
    press("Create Team Space", in: app)
    press("Copy Invite Link", in: app)
    XCTAssertTrue(app.staticTexts[linkCopied].waitForExistence(timeout: 6))
    press("Done", in: app)
    XCTAssertTrue(app.buttons["team-workspace"].waitForExistence(timeout: 8))
    press("nav-Rules", in: app)
    press("quick-filter-Breakpoint", in: app)
    press("New Rule", in: app)
    press("Create Rule", in: app)
    replace("Rule name", with: "4201")
    replace("URL pattern", with: "127.0.0.1/*")
    press("Save Rule", in: app)
    XCTAssertTrue(app.textFields["URL pattern"].firstMatch.waitForNonExistence(timeout: 6))
    press("nav-Collections", in: app)
    press("New Collection", in: app)
    let name = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Untitled Collection'")).firstMatch
    XCTAssertTrue(name.waitForExistence(timeout: 5))
    name.click()
    name.typeKey("a", modifierFlags: .command)
    name.typeText("4202")
    name.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(name.waitForNonExistence(timeout: 6))
    let saved = app.descendants(matching: .any).matching(
      NSPredicate(format: "value == '4202' OR label == '4202' OR label == 'Collapse 4202' OR label == 'Expand 4202'")
    ).firstMatch
    XCTAssertTrue(saved.waitForExistence(timeout: 6), app.windows.firstMatch.debugDescription)
    app.terminate()

    launch(app, selecting: "Team Spaces…")
    press("Paste Invite Link", in: app)
    press("Join Team", in: app)
    XCTAssertTrue(app.buttons["team-workspace"].waitForExistence(timeout: 8))
    press("nav-Rules", in: app)
    XCTAssertTrue(app.buttons["Open 4201"].firstMatch.waitForExistence(timeout: 6), app.windows.firstMatch.debugDescription)
    press("nav-Collections", in: app)
    XCTAssertTrue(saved.waitForExistence(timeout: 6), app.windows.firstMatch.debugDescription)
    press("team-workspace", in: app)
    XCTAssertFalse(app.buttons["Copy Invite Link"].exists)
    capture(app, "viewer", popover: true)
    press("Edit Theme Color…", in: app)
    try editTheme(app, name: "viewer")
  }

  @MainActor
  private func editTheme(_ app: XCUIApplication, name: String) throws {
    let pad = app.descendants(matching: .any)["Color pad"].firstMatch
    XCTAssertTrue(pad.waitForExistence(timeout: 6))
    let before = try colorSpread(pad)
    let y: CGFloat = name.contains("E9E7F2") ? 0.30 : 0.65
    pad.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: y)).click()
    let picked = try colorSpread(pad)
    XCTAssertGreaterThan(picked, before + 0.05)
    let editor = app.descendants(matching: .any)["theme-editor"].firstMatch
    XCTAssertTrue(editor.waitForExistence(timeout: 5))
    attach(editor, "\(name)-theme")
    app.buttons["workspace-Traffic"].firstMatch.click()
    XCTAssertTrue(editor.waitForNonExistence(timeout: 6))
    openMenu(app, selecting: "Edit Theme Color…")
    XCTAssertTrue(pad.waitForExistence(timeout: 6))
    XCTAssertEqual(try colorSpread(pad), picked, accuracy: 0.05)
    app.buttons["workspace-Traffic"].firstMatch.click()
    XCTAssertTrue(editor.waitForNonExistence(timeout: 6))
  }

  @MainActor
  private func colorSpread(_ pad: XCUIElement) throws -> CGFloat {
    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: pad.screenshot().pngRepresentation))
    var spread: CGFloat = 0
    for y in stride(from: bitmap.pixelsHigh / 4, to: bitmap.pixelsHigh * 3 / 4, by: 4) {
      for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
        let r = color.redComponent
        let g = color.greenComponent
        let b = color.blueComponent
        spread = max(spread, max(r, g, b) - min(r, g, b))
      }
    }
    return spread
  }

  @MainActor
  private func teamOption(_ title: String, in app: XCUIApplication) {
    let options = app.descendants(matching: .any)["team-options"].firstMatch
    XCTAssertTrue(options.waitForExistence(timeout: 6))
    options.click()
    let item = app.menuItems[title]
    XCTAssertTrue(item.waitForExistence(timeout: 5))
    item.click()
  }

  @MainActor
  private func createTeamCopy(_ app: XCUIApplication, captureAs name: String? = nil) {
    press("Review Shared Content", in: app)
    let review = app.descendants(matching: .any)["I’ve reviewed this content for credentials and private data"].firstMatch
    XCTAssertTrue(review.waitForExistence(timeout: 6))
    XCTAssertFalse(review.isEnabled)
    XCTAssertFalse(app.buttons["Create Team Copy"].isEnabled)
    press("team-copy-details", in: app)
    XCTAssertTrue(review.wait(for: \.isEnabled, toEqual: true, timeout: 6))
    if let name {
      capture(app, "\(name)-review", popover: true)
    }
    review.click()
    press("Create Team Copy", in: app)
    XCTAssertTrue(app.buttons["team-workspace"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["team-members"].waitForExistence(timeout: 8))
  }

  @MainActor
  func testEmptyTeamInKorean() throws {
    let app = try workspace(board: UUID().uuidString)
    defer { app.terminate() }
    app.launchArguments = app.launchArguments.map { $0 == "(en)" ? "(ko)" : $0 == "en_US" ? "ko_KR" : $0 }
    app.launch()
    let menu = app.descendants(matching: .any)["newSpaceMenu"].firstMatch
    XCTAssertTrue(menu.waitForExistence(timeout: 8))
    menu.click()
    let item = app.menuItems["새 팀 Space"]
    XCTAssertTrue(item.waitForExistence(timeout: 5))
    item.click()
    let field = app.popovers.textFields.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["생성"].firstMatch.isEnabled)
    field.click()
    field.typeText("2026")
    capture(app, "ko-empty", popover: true)
    press("생성", in: app)
    XCTAssertTrue(app.buttons["team-members"].waitForExistence(timeout: 8))
    capture(app, "ko-invite", popover: true)
    press("team-members", in: app)
    capture(app, "ko-members", popover: true)
    press("사용자 ID로 초대", in: app)
    capture(app, "ko-id", popover: true)
  }

  @MainActor
  func testTeamSheetsFollowAppAppearance() throws {
    let app = try workspace(board: UUID().uuidString)
    let arguments = app.launchArguments
    for (appearance, theme) in [
      ("light", "accent:#1A2390"),
      ("light", "accent:#E9E7F2"),
      ("dark", "accent:#1A2390"),
      ("dark", "accent:#E9E7F2"),
      ("auto", "empty"),
    ] {
      let name = "\(appearance)-\(theme.suffix(6))"
      app.launchArguments = arguments + ["-appearancePreference", appearance]
      app.launchEnvironment["LENS_THEME_DEMO"] = theme
      defer { app.terminate() }
      launch(app, selecting: "Team Spaces…")
      press("New Team", in: app)
      press("Copy Rules and Collections from This Space", in: app)
      let preview = app.buttons["Preview Copy"].firstMatch
      XCTAssertTrue(preview.wait(for: \.isHittable, toEqual: true, timeout: 8))
      capture(app, "\(name)-share")
      try assertReadable(app.staticTexts["Team Spaces"].firstMatch, appearance: appearance)
      try assertReadable(preview, appearance: appearance)
      press("Preview Copy", in: app)
      let heading = app.staticTexts["Rules and Collections"].firstMatch
      XCTAssertTrue(heading.waitForExistence(timeout: 6))
      capture(app, "\(name)-preview")
      try assertReadable(heading, appearance: appearance)
      try assertReadable(app.buttons["team-copy-preview-done"].firstMatch, appearance: appearance)
      press("team-copy-preview-done", in: app)
      XCTAssertTrue(heading.waitForNonExistence(timeout: 6))
      press("Cancel", in: app)
      press("Done", in: app)
      XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 6))
      openMenu(app, selecting: "Team Spaces…")
      let paste = app.buttons["Paste Invite Link"].firstMatch
      XCTAssertTrue(paste.wait(for: \.isHittable, toEqual: true, timeout: 8))
      capture(app, "\(name)-manage")
      try assertReadable(app.staticTexts["Team Spaces"].firstMatch, appearance: appearance)
      try assertReadable(app.buttons["Draft"].firstMatch, appearance: appearance)
      try assertReadable(paste, appearance: appearance)
      press("Done", in: app)
      XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 6))
      try assertReadable(app.buttons["team-share"].firstMatch, appearance: "auto")
      press("team-share", in: app)
      try assertReadable(app.staticTexts["Create Team Space"].firstMatch, appearance: appearance)
      capture(app, "\(name)-personal", popover: true)
      createTeamCopy(app, captureAs: name)
      try assertReadable(app.buttons["team-members"].firstMatch, appearance: appearance)
      capture(app, "\(name)-invite", popover: true)
      press("team-members", in: app)
      try assertReadable(app.staticTexts["Members"].firstMatch, appearance: appearance)
      capture(app, "\(name)-members", popover: true)
      press("team-back", in: app)
      teamOption("Edit Theme Color…", in: app)
      try editTheme(app, name: name)
      try assertReadable(app.buttons["team-workspace"].firstMatch, appearance: "auto")
      press("team-workspace", in: app)
      try assertReadable(app.buttons["team-members"].firstMatch, appearance: appearance)
      capture(app, "\(name)-custom", popover: true)
      attach(app.windows.firstMatch, "\(name)-window")
      press("team-close", in: app)
    }
  }

  @MainActor
  private func capture(_ app: XCUIApplication, _ name: String, popover: Bool = false) {
    let element = popover ? app.popovers.firstMatch : app.sheets.firstMatch
    XCTAssertTrue(element.waitForExistence(timeout: 5))
    attach(element, name)
  }

  @MainActor
  private func attach(_ element: XCUIElement, _ name: String) {
    let attachment = XCTAttachment(screenshot: element.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  @MainActor
  private func assertReadable(_ element: XCUIElement, appearance: String) throws {
    XCTAssertTrue(element.waitForExistence(timeout: 5))
    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: element.screenshot().pngRepresentation))
    var shades = [CGFloat]()
    for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
      for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
        if let gray = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.genericGray) {
          shades.append(gray.whiteComponent)
        }
      }
    }
    shades.sort()
    let last = try XCTUnwrap(shades.indices.last)
    let trim = shades.count / (element.identifier.hasPrefix("team-") ? 100 : 50)
    XCTAssertGreaterThan(shades[last - trim] - shades[trim], 0.35, "\(appearance) \(element.label)")
    if appearance != "auto" {
      XCTAssertEqual(shades[last / 2] > 0.5, appearance == "light", element.label)
    }
  }

  @MainActor
  private func launch(_ app: XCUIApplication, selecting title: String) {
    app.launch()
    openMenu(app, selecting: title)
  }

  @MainActor
  private func openMenu(_ app: XCUIApplication, selecting title: String) {
    let traffic = app.buttons["nav-Traffic"]
    XCTAssertTrue(traffic.waitForExistence(timeout: 10))
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    XCTAssertTrue(traffic.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let middle = app.windows.firstMatch.frame.midY
    traffic.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5))
      .withOffset(CGVector(dx: 0, dy: middle - traffic.frame.midY)).rightClick()
    let item = app.menuItems[title]
    XCTAssertTrue(item.waitForExistence(timeout: 5), app.menuItems.debugDescription)
    item.click()
  }

  @MainActor
  private func press(_ title: String, in app: XCUIApplication) {
    if app.state != .runningForeground {
      app.activate()
    }
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    let button = app.buttons[title].firstMatch
    XCTAssertTrue(button.exists || button.waitForExistence(timeout: 6), "Missing \(title)")
    XCTAssertTrue(button.isEnabled || button.wait(for: \.isEnabled, toEqual: true, timeout: 6), "Disabled \(title)")
    if app.state != .runningForeground {
      app.activate()
    }
    guard button.isHittable || button.wait(for: \.isHittable, toEqual: true, timeout: 5) else {
      XCTFail("Cannot reach \(title) in the foreground Lens window")
      return
    }
    button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
  }
}
