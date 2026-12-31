import Carbon.HIToolbox
import XCTest

final class RuleFilterUXUITests: XCTestCase {
  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  func testSidebarCanBeReopenedFromTrafficAndRuleWorkspace() {
    let app = launchWorkspace()
    defer { app.terminate() }

    for section in ["Traffic", "Sessions", "Rules", "Collections"] {
      click(app.buttons["nav-\(section)"], in: app)
      let toggle = app.buttons["sidebar-toggle"].firstMatch
      assertLabel("Hide Sidebar", on: toggle)
      click(toggle, in: app)
      assertLabel("Show Sidebar", on: toggle)
      XCTAssertTrue(toggle.isHittable, "The reopening control must remain visible outside the collapsed sidebar.")
      XCTAssertFalse(app.buttons["nav-Traffic"].exists)
      XCTAssertTrue(app.windows.firstMatch.frame.contains(toggle.frame))
      capture("\(section) — sidebar collapsed", in: app)

      click(toggle, in: app)
      assertLabel("Hide Sidebar", on: toggle)
      let control = section == "Collections" ? "collectionsNewMenu" : "nav-Rules"
      XCTAssertTrue(app.descendants(matching: .any)[control].firstMatch.waitForExistence(timeout: 5))
    }

    click(app.buttons["workspace-Traffic"], in: app)
    XCTAssertTrue(app.buttons["quick-filter-Breakpoint"].waitForExistence(timeout: 5))
    click(app.buttons["nav-Traffic"], in: app)
    let toggle = app.buttons["sidebar-toggle"].firstMatch
    app.typeKey("s", modifierFlags: .command)
    assertLabel("Hide Sidebar", on: toggle)
    app.typeKey("s", modifierFlags: [.control, .command])
    assertLabel("Show Sidebar", on: toggle)
    XCTAssertTrue(toggle.isHittable)
    XCTAssertFalse(app.buttons["nav-Traffic"].exists)
    app.typeKey("s", modifierFlags: [.control, .command])
    assertLabel("Hide Sidebar", on: toggle)
    XCTAssertTrue(app.buttons["nav-Traffic"].waitForExistence(timeout: 5))
  }

  @MainActor
  func testWorkspacesPreserveTrafficSelectionAndUnsavedEditor() {
    let app = launchWorkspace(trafficFixture: true, comparisonFixture: true)
    defer { app.terminate() }
    assertRequestCount("3 requests", in: app)
    click(app.buttons["quick-filter-errors"], in: app)
    click(app.buttons["/api/missing"].firstMatch, in: app)
    click(app.buttons["transactionOpenInCollections"], in: app)
    let url = app.textFields["editRepeatURL"]
    XCTAssertTrue(url.waitForExistence(timeout: 5))
    XCTAssertEqual(url.value as? String, "https://qa.lens.test/api/missing")
    XCTAssertFalse(app.buttons["nav-Sessions"].exists)
    XCTAssertFalse(app.buttons["transactionEditRepeat"].exists)
    let edited = "https://qa.lens.test/orders/3"
    click(url, in: app)
    url.typeKey(.rightArrow, modifierFlags: .command)
    url.typeKey(.leftArrow, modifierFlags: [.command, .shift])
    url.typeText(edited)
    XCTAssertEqual(url.value as? String, edited)
    XCTAssertFalse(app.buttons["nav-Rules"].exists)
    XCTAssertTrue(app.descendants(matching: .any)["collectionsNewMenu"].firstMatch.exists)
    click(app.buttons["workspace-Traffic"], in: app)
    assertRequestCount("1 / 3 requests", in: app)
    XCTAssertTrue(app.staticTexts["/api/missing"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["transactionEditRepeat"].exists)
    click(app.buttons["sidebar-toggle"].firstMatch, in: app)
    click(app.buttons["nav-Collections"], in: app)
    XCTAssertTrue(url.waitForExistence(timeout: 5))
    XCTAssertEqual(url.value as? String, edited)
    click(app.buttons["editRepeatSend"], in: app)
    click(app.buttons["requestWindowShowInTraffic"], in: app)
    XCTAssertTrue(app.staticTexts["/orders/3"].waitForExistence(timeout: 5))
    click(app.buttons["trafficReturn"], in: app)
    XCTAssertTrue(app.buttons["requestWindowShowInTraffic"].waitForExistence(timeout: 5))
    XCTAssertEqual(url.value as? String, edited)
    app.typeKey("[", modifierFlags: .command)
    assertRequestCount("1 / 4 requests", in: app)
    XCTAssertTrue(app.staticTexts["/api/missing"].waitForExistence(timeout: 5))
    click(app.buttons["nav-Collections"], in: app)
    XCTAssertTrue(app.buttons["requestWindowShowInTraffic"].waitForExistence(timeout: 5))
    XCTAssertEqual(url.value as? String, edited)
    click(app.buttons["sidebar-toggle"].firstMatch, in: app)
  }

  @MainActor
  func testKoreanFilterRevealAndDuplicateCommand() {
    let app = launchWorkspace(captureGroups: true, korean: true)
    defer { app.terminate() }
    let safari = "nav-device-this-mac-app-com.apple.Safari"
    let disclosure = app.buttons[safari + "-disclosure"]
    click(disclosure, in: app)
    click(app.buttons[safari + "-qa.lens.test"], in: app)
    click(disclosure, in: app)
    let reveal = app.buttons[safari + "-reveal"]
    assertLabel("현재 필터 보기", on: reveal)
    click(reveal, in: app)

    click(app.buttons["/api/users"].firstMatch, in: app)
    click(app.buttons["transactionOpenInCollections"], in: app)
    click(app.buttons["requestWindowSave"], in: app)
    let saved = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH 'savedRequestRow-'")).firstMatch
    XCTAssertTrue(saved.waitForExistence(timeout: 5))
    saved.rightClick()
    XCTAssertTrue(app.menuItems["복제"].firstMatch.waitForExistence(timeout: 4))
    XCTAssertFalse(app.menuItems["중복"].exists)
    app.typeKey(.escape, modifierFlags: [])
  }

  @MainActor
  func testCaptureGroupsKeepFiltersSeparateFromDisclosure() {
    let app = launchWorkspace(captureGroups: true)
    defer { app.terminate() }
    let mac = "nav-device-this-mac"
    let safari = mac + "-app-com.apple.Safari"
    let appHost = app.buttons[safari + "-qa.lens.test"]
    let domains = app.buttons["nav-Domains"]
    let globalHost = app.buttons["nav-qa.lens.test"]
    let phoneRequest = app.buttons["/api/missing"].firstMatch
    let otherRequest = app.buttons["/contact"].firstMatch
    XCTAssertTrue(phoneRequest.waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons[safari].waitForExistence(timeout: 5))

    let label = CGVector(dx: 0.2, dy: 0.5)
    app.buttons[mac].coordinate(withNormalizedOffset: label).click()
    XCTAssertTrue(phoneRequest.waitForNonExistence(timeout: 4))
    click(app.buttons[safari + "-disclosure"], in: app)
    XCTAssertTrue(appHost.waitForExistence(timeout: 4))
    XCTAssertTrue(otherRequest.exists)
    app.buttons[safari].coordinate(withNormalizedOffset: label).click()
    XCTAssertTrue(otherRequest.waitForNonExistence(timeout: 4))

    click(appHost, in: app)
    click(app.buttons[safari + "-disclosure"], in: app)
    XCTAssertTrue(app.buttons[safari + "-reveal"].waitForExistence(timeout: 4))
    XCTAssertFalse(app.buttons["nav-Domains-reveal"].exists)
    click(app.buttons[mac + "-disclosure"], in: app)
    XCTAssertTrue(app.buttons[safari + "-reveal"].waitForNonExistence(timeout: 4))
    click(app.buttons[mac + "-reveal"], in: app)
    XCTAssertTrue(appHost.waitForExistence(timeout: 4))
    XCTAssertFalse(otherRequest.exists)

    if !globalHost.exists {
      click(domains, in: app)
    }
    XCTAssertTrue(globalHost.waitForExistence(timeout: 4))
    capture("Capture groups with selected app host", in: app)
    click(globalHost, in: app)
    XCTAssertTrue(phoneRequest.waitForExistence(timeout: 4))
    click(domains, in: app)
    click(app.buttons["nav-Domains-reveal"], in: app)
    XCTAssertTrue(globalHost.waitForExistence(timeout: 4))
    XCTAssertTrue(phoneRequest.exists)

    let captureSection = app.buttons["nav-Capture"]
    XCTAssertFalse(app.buttons["nav-Capture-reveal"].exists)
    click(captureSection, in: app)
    XCTAssertTrue(globalHost.waitForNonExistence(timeout: 4))
    XCTAssertFalse(app.buttons[mac].exists)
    click(app.buttons["nav-Capture-reveal"], in: app)
    XCTAssertTrue(globalHost.waitForExistence(timeout: 4))
  }

  @MainActor
  func testSidebarRowsHaveTheirOwnMenus() {
    let app = launchWorkspace(captureGroups: true)
    defer { app.terminate() }
    let mac = "nav-device-this-mac"
    let safari = mac + "-app-com.apple.Safari"
    let phone = "nav-device-192.0.2.1"
    let spaceItem = app.menuItems["Manage Spaces…"].firstMatch
    XCTAssertTrue(app.buttons[safari].waitForExistence(timeout: 5))
    for (row, title) in [
      (mac, "Clear Traffic for This Mac"),
      (safari, "Clear Traffic for Safari"),
      (phone, "Copy Address"),
      (phone + "-qa.lens.test", "Mute Host"),
    ] {
      app.buttons[row].coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).rightClick()
      XCTAssertTrue(app.menuItems[title].firstMatch.waitForExistence(timeout: 4), title)
      XCTAssertFalse(spaceItem.exists, title)
      app.typeKey(.escape, modifierFlags: [])
    }
    app.buttons["nav-Rules"].rightClick()
    XCTAssertFalse(spaceItem.waitForExistence(timeout: 1))

    let new = app.descendants(matching: .any)["newSpaceMenu"].firstMatch
    let emptyArea = new.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -20))
    emptyArea.rightClick()
    XCTAssertTrue(spaceItem.waitForExistence(timeout: 4))
    app.typeKey(.escape, modifierFlags: [])

    click(app.buttons["nav-Collections"], in: app)
    XCTAssertTrue(app.descendants(matching: .any)["collectionsSidebar"].firstMatch.waitForExistence(timeout: 5))
    emptyArea.rightClick()
    XCTAssertTrue(spaceItem.waitForExistence(timeout: 4))
    app.typeKey(.escape, modifierFlags: [])
  }

  @MainActor
  func testWorkspaceSidebarsAcrossThemes() {
    for (appearance, theme) in workspaceThemes {
      let name = "\(appearance)-\(theme.suffix(6))"
      let app = launchWorkspace(appearance: appearance, theme: theme, trafficFixture: true)
      defer { app.terminate() }
      assertRequestCount("3 requests", in: app)
      click(app.buttons["/api/users"].firstMatch, in: app)
      let open = app.buttons["transactionOpenInCollections"]
      XCTAssertTrue(open.waitForExistence(timeout: 5))
      app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.65)).hover()
      capture("\(name)-traffic", in: app)
      click(open, in: app)
      let url = app.textFields["editRepeatURL"]
      XCTAssertTrue(url.waitForExistence(timeout: 5))
      app.typeKey("s", modifierFlags: .command)
      XCTAssertTrue(app.buttons["requestWindowSaveChanges"].waitForExistence(timeout: 6))
      let saved = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'savedRequestRow-'"))
      XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 6))
      let toggle = app.buttons["sidebar-toggle"].firstMatch
      XCTAssertLessThan(saved.firstMatch.frame.maxX, url.frame.minX)
      XCTAssertFalse(app.buttons["nav-Rules"].exists)
      XCTAssertFalse(app.buttons["nav-Traffic"].exists)
      XCTAssertTrue(app.buttons["workspace-Traffic"].isHittable)
      XCTAssertTrue(app.buttons["Change"].waitForNonExistence(timeout: 8))
      capture("\(name)-collections", in: app)
      click(toggle, in: app)
      XCTAssertTrue(app.buttons["workspace-Traffic"].wait(for: \.isHittable, toEqual: true, timeout: 3))
      click(app.buttons["workspace-Traffic"], in: app)
      XCTAssertTrue(open.waitForExistence(timeout: 5))
      click(toggle, in: app)
      XCTAssertTrue(app.buttons["nav-Traffic"].waitForExistence(timeout: 5))
      XCTAssertTrue(app.buttons["nav-Rules"].isHittable)
    }
  }

  private var workspaceThemes: [(String, String)] {
    [
      ("light", "accent:#1A2390"),
      ("light", "accent:#E9E7F2"),
      ("dark", "accent:#1A2390"),
      ("dark", "accent:#E9E7F2"),
      ("auto", "empty"),
    ]
  }

  @MainActor
  func testQuickMarkerGapClickSelectsRequest() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    assertRequestCount("3 requests", in: app)
    let edge = markerGap(in: app, between: "201", and: "200")
    app.buttons["workspace-Traffic"].hover()
    edge.click()
    XCTAssertTrue(app.staticTexts["/contact"].waitForExistence(timeout: 4))
    XCTAssertFalse(app.textFields["trafficMarkerName"].exists)
    XCTAssertFalse(app.buttons["activeTrafficMarker"].exists)

    let insert = app.buttons["insertTrafficMarker"]
    edge.hover()
    XCTAssertTrue(insert.waitForExistence(timeout: 3))
    app.buttons["workspace-Traffic"].hover()
    XCTAssertTrue(insert.waitForNonExistence(timeout: 3))
    edge.withOffset(CGVector(dx: 0, dy: 4)).click()
    XCTAssertTrue(app.staticTexts["/api/users"].waitForExistence(timeout: 4))
    XCTAssertFalse(app.textFields["trafficMarkerName"].exists)
  }

  @MainActor
  func testInlineMarkersAcrossThemes() {
    for (appearance, theme) in workspaceThemes {
      let name = "\(appearance)-\(theme.suffix(6))"
      let app = launchWorkspace(appearance: appearance, theme: theme, trafficFixture: true)
      defer { app.terminate() }
      assertRequestCount("3 requests", in: app)
      let contact = app.buttons["/contact"].firstMatch
      let users = app.buttons["/api/users"].firstMatch
      XCTAssertTrue(contact.waitForExistence(timeout: 5))
      XCTAssertTrue(users.waitForExistence(timeout: 5))
      let edge = markerGap(in: app, between: "201", and: "200")
      edge.hover()
      XCTAssertTrue(app.buttons["insertTrafficMarker"].waitForExistence(timeout: 3))
      capture("\(name)-gap", in: app)
      edge.click()
      let field = app.textFields["trafficMarkerName"]
      XCTAssertTrue(field.waitForExistence(timeout: 4))
      replaceText(in: field, with: "Checkout", app: app)
      field.typeKey(.return, modifierFlags: [])
      let marker = app.buttons["activeTrafficMarker"].firstMatch
      XCTAssertTrue(marker.waitForExistence(timeout: 4))
      XCTAssertEqual(marker.label, "Checkout")
      XCTAssertGreaterThan(marker.frame.midY, contact.frame.midY)
      XCTAssertLessThan(marker.frame.midY, users.frame.midY)
      XCTAssertFalse(app.buttons["Add Traffic Marker"].exists)
      let traffic = app.buttons["workspace-Traffic"]
      let collections = app.buttons["nav-Collections"]
      traffic.hover()
      capture("\(name)-inline", in: app)
      let center = CGVector(dx: 0.5, dy: 0.5)
      traffic.coordinate(withNormalizedOffset: center).click(
        forDuration: 0.15,
        thenDragTo: collections.coordinate(withNormalizedOffset: center),
      )
      XCTAssertTrue(app.descendants(matching: .any)["collectionsNewMenu"].firstMatch.waitForExistence(timeout: 4))
      capture("\(name)-switched", in: app)
      click(traffic, in: app)
      XCTAssertTrue(marker.waitForExistence(timeout: 4))
      XCTAssertEqual(marker.label, "Checkout")
      click(app.buttons["trafficMarkerFocus-1"], in: app)
      XCTAssertTrue(users.waitForNonExistence(timeout: 3))
      XCTAssertTrue(contact.exists)
      click(app.buttons["trafficMarkerShowAll"], in: app)
      XCTAssertTrue(users.waitForExistence(timeout: 4))
    }
  }

  @MainActor
  private func markerGap(in app: XCUIApplication, between upper: String, and lower: String) -> XCUICoordinate {
    let a = app.buttons[upper].firstMatch
    let b = app.buttons[lower].firstMatch
    return a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      .withOffset(CGVector(dx: 0, dy: (b.frame.midY - a.frame.midY) / 2 - 2))
  }

  @MainActor
  func testMoveRenameAndRemoveInlineMarker() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    assertRequestCount("3 requests", in: app)
    app.buttons["/contact"].firstMatch.rightClick()
    app.menuItems["Start Marker Here"].firstMatch.click()
    let name = app.buttons["activeTrafficMarker"].firstMatch
    click(name, in: app)
    let field = app.textFields["trafficMarkerName"]
    XCTAssertTrue(field.waitForExistence(timeout: 4))
    field.click()
    field.typeKey(.rightArrow, modifierFlags: [])
    field.typeKey(.delete, modifierFlags: [.command])
    field.typeText("123")
    field.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(name.waitForExistence(timeout: 4))
    let flag = app.descendants(matching: .any)["trafficMarkerFlag-1"].firstMatch
    XCTAssertTrue(flag.waitForExistence(timeout: 3))
    let options = app.descendants(matching: .any)["trafficMarkerMenu-1"].firstMatch
    click(options, in: app)
    app.menuItems["Color"].firstMatch.hover()
    click(app.menuItems["Violet"].firstMatch, in: app)
    app.activate()
    capture("Traffic — Violet marker", in: app)
    let middle = flag.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      .withOffset(CGVector(dx: (options.frame.midX - flag.frame.midX) / 2, dy: 0))
    middle.click(
      forDuration: 0.3,
      thenDragTo: markerGap(in: app, between: "404", and: "201"),
    )
    let moved = app.descendants(matching: .any)["trafficMarkerMenu-2"].firstMatch
    XCTAssertTrue(moved.waitForExistence(timeout: 4))
    XCTAssertEqual(name.label, "123")
    click(moved, in: app)
    click(app.menuItems["Traffic Waterfall"].firstMatch, in: app)
    XCTAssertTrue(app.buttons["waterfall-3"].waitForExistence(timeout: 4))
    XCTAssertFalse(app.buttons["waterfall-2"].exists)
    click(app.buttons["trafficToolsDone"], in: app)
    click(moved, in: app)
    click(app.menuItems["Remove Marker"].firstMatch, in: app)
    XCTAssertTrue(name.waitForNonExistence(timeout: 4))
    assertRequestCount("3 requests", in: app)
  }

  @MainActor
  func testCollectionsStayWithTheirSpace() {
    let app = launchWorkspace(appearance: "dark", theme: "accent:#1A2390", trafficFixture: true)
    defer { app.terminate() }
    click(app.buttons["nav-Collections"], in: app)
    click(app.buttons["collectionsStartNewCollection"], in: app)
    let field = app.textFields["collectionNameField"].firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.typeText("1234")
    field.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    let row = app.groups.matching(NSPredicate(format: "identifier BEGINSWITH 'collectionRow-'")).firstMatch
    click(row, in: app)
    capture("Collections — Dark selection", in: app)
    click(app.descendants(matching: .any)["newSpaceMenu"].firstMatch, in: app)
    app.menuItems["New Space"].firstMatch.click()
    let name = app.textFields["newSpace-nameField"]
    click(name, in: app)
    name.typeText("2026")
    click(app.buttons["newSpace-createButton"], in: app)
    XCTAssertTrue(name.waitForNonExistence(timeout: 6))
    let empty = app.buttons["collectionsStartNewCollection"]
    XCTAssertTrue(empty.waitForExistence(timeout: 6))
    XCTAssertFalse(row.exists)
    click(app.buttons["Default, Personal Space"], in: app)
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    let spaceName = app.descendants(matching: .any)["sidebarContextChip"].firstMatch
    XCTAssertEqual(spaceName.title, "Default, Personal Space")
    click(app.buttons["2026, Personal Space"], in: app)
    XCTAssertTrue(empty.waitForExistence(timeout: 5))
    XCTAssertTrue(spaceName.waitForExistence(timeout: 5))
    XCTAssertEqual(spaceName.title, "2026, Personal Space")
    XCTAssertFalse(row.exists)
  }

  @MainActor
  func testCollectionKeyboardEditingAndDeletion() {
    let app = launchWorkspace(theme: "accent:#E9E7F2", trafficFixture: true)
    defer { app.terminate() }
    click(app.buttons["nav-Collections"], in: app)
    click(app.buttons["collectionsStartNewCollection"].firstMatch, in: app)
    let field = app.textFields["collectionNameField"].firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.typeText("1234")
    field.typeKey(.return, modifierFlags: [])
    let row = app.groups.matching(NSPredicate(format: "identifier BEGINSWITH 'collectionRow-'")).firstMatch
    XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    click(row, in: app)
    XCTAssertTrue(app.buttons["New Collection Inside"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Rename"].exists)
    XCTAssertFalse(app.buttons["Delete Collection…"].exists)
    capture("Collections — Selected folder", in: app)
    app.typeKey(.delete, modifierFlags: [])
    XCTAssertTrue(row.waitForNonExistence(timeout: 4))
    app.typeKey("z", modifierFlags: .command)
    XCTAssertTrue(row.waitForExistence(timeout: 4))
    click(row, in: app)
    app.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(field.waitForExistence(timeout: 4))
    field.typeKey(.delete, modifierFlags: [])
    XCTAssertNotEqual(field.value as? String, "1234")
    _ = app.buttons["InputSource"].firstMatch.waitForNonExistence(timeout: 4)
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(field.waitForNonExistence(timeout: 4))
    XCTAssertTrue(app.staticTexts["1234"].firstMatch.exists)
    click(row, in: app)
    app.typeKey(.delete, modifierFlags: [])
    XCTAssertTrue(row.waitForNonExistence(timeout: 4))
  }

  @MainActor
  func testDraggingOverCollectionsKeepsItOpenAfterRelease() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    let row = app.buttons["/api/users"].firstMatch
    click(row, in: app)
    XCTAssertTrue(app.buttons["transactionEditRepeat"].waitForExistence(timeout: 5))
    let center = CGVector(dx: 0.5, dy: 0.5)
    let destination = app.buttons["nav-Collections"].coordinate(withNormalizedOffset: center)
    row.coordinate(withNormalizedOffset: center).click(
      forDuration: 0.25,
      thenDragTo: destination,
      withVelocity: .slow,
      thenHoldForDuration: 1,
    )
    let newFolder = app.buttons["collectionsStartNewCollection"]
    XCTAssertTrue(newFolder.waitForExistence(timeout: 5))
    XCTAssertFalse(newFolder.waitForNonExistence(timeout: 1))
    XCTAssertFalse(app.groups.matching(NSPredicate(format: "identifier BEGINSWITH 'savedRequestRow-'")).firstMatch.exists)
    click(app.buttons["workspace-Traffic"], in: app)
    XCTAssertTrue(app.staticTexts["/api/users"].waitForExistence(timeout: 5))
  }

  @MainActor
  func testCollapsedFolderHoverAndChoose() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    click(app.buttons["/api/users"].firstMatch, in: app)
    click(app.buttons["transactionOpenInCollections"], in: app)
    click(app.buttons["requestWindowSave"], in: app)
    let folder = app.groups.matching(NSPredicate(format: "identifier BEGINSWITH 'collectionRow-'")).firstMatch
    XCTAssertTrue(folder.waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Change"].waitForNonExistence(timeout: 7))
    click(app.buttons["requestClose"], in: app)
    click(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Collapse '")).firstMatch, in: app)
    app.buttons["workspaceNewRequest"].hover()
    folder.hover()
    let item = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'previewRequest-'")).firstMatch
    XCTAssertTrue(item.waitForExistence(timeout: 4))
    capture("Folder preview", in: app)
    app.buttons["workspaceNewRequest"].hover()
    XCTAssertTrue(item.waitForNonExistence(timeout: 4))
    XCTAssertFalse(app.textFields["requestName"].exists)
    folder.hover()
    XCTAssertTrue(item.waitForExistence(timeout: 4))
    item.click()
    XCTAssertTrue(app.textFields["requestName"].waitForExistence(timeout: 4))
  }

  @MainActor
  func testRecentRequestsAndDraftSearch() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    click(app.buttons["nav-Collections"], in: app)
    let title = app.textFields["requestName"]
    func titleIs(_ name: String) -> Bool {
      let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", name), object: title)
      return XCTWaiter.wait(for: [match], timeout: 4) == .completed
    }
    for number in ["101", "202", "303"] {
      click(app.buttons["workspaceNewRequest"], in: app)
      click(title, in: app)
      title.typeText(number)
      title.typeKey(.return, modifierFlags: [])
    }
    click(app.buttons["openRequest101"], in: app)
    app.typeKey(.tab, modifierFlags: .control)
    XCTAssertTrue(titleIs("303"))
    app.typeKey(.tab, modifierFlags: .control)
    XCTAssertTrue(titleIs("101"))
    app.typeKey("l", modifierFlags: .command)
    let search = app.textFields["commandQuery"]
    XCTAssertTrue(search.waitForExistence(timeout: 4))
    search.typeText("202")
    XCTAssertEqual(search.value as? String, "202")
    XCTAssertTrue(app.buttons["openRequest101"].exists)
    capture("Find unsaved request", in: app)
    search.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(titleIs("202"))
    XCTAssertTrue(app.buttons["openRequest101"].exists)
  }

  @MainActor
  func testTabRenameAndRevealNestedRequest() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    click(app.buttons["/api/users"].firstMatch, in: app)
    click(app.buttons["transactionOpenInCollections"], in: app)
    click(app.buttons["requestWindowSave"], in: app)
    let request = app.groups.matching(NSPredicate(format: "identifier BEGINSWITH 'savedRequestRow-'")).firstMatch
    XCTAssertTrue(request.waitForExistence(timeout: 6))
    XCTAssertTrue(app.buttons["Change"].waitForNonExistence(timeout: 8))
    click(app.buttons["workspaceNewRequest"], in: app)
    let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'openRequestCopy'")).firstMatch
    XCTAssertTrue(first.waitForExistence(timeout: 4))
    first.doubleClick()
    let name = app.textFields["savedRequestNameField"].firstMatch
    XCTAssertTrue(name.waitForExistence(timeout: 4))
    name.typeKey(.rightArrow, modifierFlags: .command)
    name.typeKey(.delete, modifierFlags: .command)
    name.typeText("319")
    capture("Tab inline rename", in: app)
    name.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(request.staticTexts["319"].waitForExistence(timeout: 4))
    XCTAssertTrue(app.buttons["openRequest319"].exists)
    click(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Collapse '")).firstMatch, in: app)
    let reveal = app.buttons["revealActiveRequest"]
    XCTAssertTrue(reveal.waitForExistence(timeout: 4))
    capture("Collapsed current request", in: app)
    click(reveal, in: app)
    XCTAssertTrue(request.staticTexts["319"].waitForExistence(timeout: 4))
    let search = app.textFields["collectionsSearch"].firstMatch
    click(search, in: app)
    search.typeText("000")
    _ = app.buttons["InputSource"].firstMatch.waitForNonExistence(timeout: 4)
    click(app.buttons["revealFilteredRequest"], in: app)
    XCTAssertTrue(request.staticTexts["319"].waitForExistence(timeout: 4))
  }

  @MainActor
  func testRenameRequestAndClickAwayFromFolder() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    click(app.buttons["/api/users"].firstMatch, in: app)
    click(app.buttons["transactionOpenInCollections"], in: app)
    click(app.buttons["requestWindowSave"], in: app)
    let request = app.groups.matching(NSPredicate(format: "identifier BEGINSWITH 'savedRequestRow-'")).firstMatch
    let folder = app.groups.matching(NSPredicate(format: "identifier BEGINSWITH 'collectionRow-'")).firstMatch
    let inline = app.textFields["savedRequestNameField"]
    let folderName = app.textFields["collectionNameField"]
    let title = app.textFields["requestName"]
    XCTAssertTrue(request.waitForExistence(timeout: 6))
    XCTAssertTrue(app.buttons["Change"].waitForNonExistence(timeout: 8))

    func replaceName(_ field: XCUIElement, with name: String) {
      XCTAssertTrue(field.waitForExistence(timeout: 4))
      field.click()
      field.typeKey(.rightArrow, modifierFlags: .command)
      field.typeKey(.delete, modifierFlags: .command)
      field.typeText(name)
      XCTAssertEqual(field.value as? String, name)
    }

    request.doubleClick()
    replaceName(inline, with: "1234")
    capture("Collections — Request rename", in: app)
    inline.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(inline.waitForNonExistence(timeout: 4))
    XCTAssertEqual(title.value as? String, "1234")
    replaceName(title, with: "5678")
    title.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(request.staticTexts["5678"].waitForExistence(timeout: 4))
    XCTAssertEqual(app.textFields["editRepeatURL"].value as? String, "https://qa.lens.test/api/users")
    app.buttons["requestClose"].click()
    XCTAssertTrue(title.waitForNonExistence(timeout: 4))

    folder.doubleClick()
    replaceName(folderName, with: "2026")
    app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.8)).click()
    XCTAssertTrue(folderName.waitForNonExistence(timeout: 4))
    XCTAssertTrue(folder.staticTexts["2026"].waitForExistence(timeout: 4))
    folder.doubleClick()
    replaceName(folderName, with: "2027")
    request.click()
    XCTAssertTrue(folderName.waitForNonExistence(timeout: 4))
    XCTAssertTrue(folder.staticTexts["2027"].waitForExistence(timeout: 4))
    XCTAssertTrue(title.waitForExistence(timeout: 4))
    XCTAssertEqual(title.value as? String, "5678")
    capture("Collections — Renamed folder and saved request", in: app)
    click(request, in: app)
    app.typeKey(.return, modifierFlags: [])
    replaceName(inline, with: "9999")
    inline.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(inline.waitForNonExistence(timeout: 4))
    XCTAssertTrue(request.staticTexts["5678"].exists)
  }

  @MainActor
  func testDeleteSavedRequestFromOutline() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    click(app.buttons["/api/users"].firstMatch, in: app)
    click(app.buttons["transactionOpenInCollections"], in: app)
    click(app.buttons["requestWindowSave"], in: app)
    let saved = app.groups.matching(NSPredicate(format: "identifier BEGINSWITH 'savedRequestRow-'"))
    XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 6))
    let search = app.textFields["collectionsSearch"]
    click(search, in: app)
    search.typeText("1")
    search.typeKey(.delete, modifierFlags: [])
    XCTAssertEqual(search.value as? String, "")
    search.typeKey(.escape, modifierFlags: [])
    click(saved.firstMatch, in: app)
    let url = app.textFields["editRepeatURL"]
    XCTAssertTrue(url.waitForExistence(timeout: 5))
    app.typeKey(.delete, modifierFlags: [])
    XCTAssertTrue(saved.firstMatch.waitForNonExistence(timeout: 5))
    XCTAssertTrue(url.waitForNonExistence(timeout: 5))
    let folders = app.groups.matching(NSPredicate(format: "identifier BEGINSWITH 'collectionRow-'"))
    XCTAssertTrue(folders.firstMatch.exists)
    capture("Collections — deleted, with Undo", in: app)

    click(app.buttons["Undo"], in: app)
    XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 5))
    XCTAssertTrue(url.waitForExistence(timeout: 5))
    capture("Collections — brought back", in: app)
  }

  @MainActor
  func testCollectionsSelectImportRequests() {
    let app = launchWorkspace()
    defer { app.terminate() }
    click(app.buttons["nav-Collections"], in: app)
    click(app.buttons["Import Collection or Environment…"], in: app)
    chooseImportFile("lens-orders.postman_collection.json", in: app)

    let approve = app.buttons["collectionImportApprove"]
    let rows = app.checkBoxes.matching(identifier: "collectionImportRequest")
    let variables = app.checkBoxes["collectionImportEnvironment"]
    let clear = app.descendants(matching: .any)["collectionImportSelectNone"].firstMatch
    let saved = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'savedRequestRow-'"))
    XCTAssertEqual(rows.count, 3)
    XCTAssertEqual(String(describing: rows.element(boundBy: 1).value ?? ""), "0")
    XCTAssertEqual(String(describing: variables.value ?? ""), "1")
    click(clear, in: app)
    XCTAssertFalse(approve.isEnabled)
    click(rows.element(boundBy: 2), in: app)
    click(variables, in: app)
    click(approve, in: app)
    XCTAssertTrue(approve.waitForNonExistence(timeout: 5))
    XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 8))
    let original = saved.firstMatch.identifier
    XCTAssertEqual(Set(saved.allElementsBoundByIndex.map(\.identifier)).count, 1)
    click(saved.firstMatch, in: app)
    let url = app.textFields["editRepeatURL"]
    XCTAssertTrue(url.waitForExistence(timeout: 5))
    XCTAssertEqual(url.value as? String, "https://qa.lens.test/shop")

    click(app.descendants(matching: .any)["collectionsNewMenu"].firstMatch, in: app)
    click(app.menuItems["Import Collection or Environment…"], in: app)
    chooseImportFile("lens-orders.postman_collection.json", in: app)
    XCTAssertEqual(String(describing: rows.element(boundBy: 0).value ?? ""), "1")
    XCTAssertEqual(String(describing: rows.element(boundBy: 2).value ?? ""), "0")
    XCTAssertEqual(String(describing: variables.value ?? ""), "0")
    click(clear, in: app)
    XCTAssertFalse(approve.isEnabled)
    click(rows.element(boundBy: 2), in: app)
    click(approve, in: app)
    XCTAssertTrue(approve.waitForNonExistence(timeout: 5))
    let copy = saved.matching(NSPredicate(format: "identifier != %@", original)).firstMatch
    XCTAssertTrue(copy.waitForExistence(timeout: 8))
    XCTAssertTrue(saved[original].exists)
    XCTAssertEqual(Set(saved.allElementsBoundByIndex.map(\.identifier)).count, 2)
  }

  @MainActor
  func testCollectionsCancelAndReopenOpenAPIFile() {
    let app = launchWorkspace()
    defer { app.terminate() }
    click(app.buttons["nav-Collections"], in: app)
    let start = app.buttons["Import Collection or Environment…"]
    let approve = app.buttons["collectionImportApprove"]
    let saved = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'savedRequestRow-'"))
    click(start, in: app)
    chooseImportFile("lens-orders.openapi.yaml", in: app)
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(approve.waitForNonExistence(timeout: 5))
    XCTAssertFalse(saved.firstMatch.exists)
    click(start, in: app)
    chooseImportFile("lens-orders.openapi.yaml", in: app)
    click(approve, in: app)
    XCTAssertTrue(approve.waitForNonExistence(timeout: 5))
    click(saved.firstMatch, in: app)
    let url = app.textFields["editRepeatURL"]
    XCTAssertTrue(url.waitForExistence(timeout: 5))
    XCTAssertEqual(url.value as? String, "https://qa.lens.test/v1/orders?page=2")
  }

  @MainActor
  private func chooseImportFile(_ name: String, in app: XCUIApplication) {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    let panel = app.sheets.firstMatch
    XCTAssertTrue(panel.waitForExistence(timeout: 5))
    panel.typeKey("g", modifierFlags: [.command, .shift])
    let path = app.sheets["GoToWindow"]
    XCTAssertTrue(path.waitForExistence(timeout: 5))
    path.typeText(file.path)
    path.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(path.waitForNonExistence(timeout: 5))
    let item = panel.descendants(matching: .any).matching(
      NSPredicate(format: "value == %@ OR label == %@", name, name)
    ).firstMatch
    XCTAssertTrue(item.waitForExistence(timeout: 5))
    click(panel.buttons["OKButton"], in: app)
    XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["collectionImportApprove"].waitForExistence(timeout: 8))
  }

  @MainActor
  func testCollectionsCompareHistoryAndReopenCapture() {
    let app = launchWorkspace(comparisonFixture: true)
    defer { app.terminate() }
    click(app.buttons["nav-Collections"], in: app)
    click(app.buttons["workspaceNewRequest"], in: app)
    let url = app.textFields["editRepeatURL"]
    let path = "https://qa.lens.test/orders/"
    for number in 1 ... 3 {
      click(url, in: app)
      url.typeKey(.rightArrow, modifierFlags: .command)
      if number == 1 {
        url.typeText("qa.lens.test/orders/")
      } else {
        url.typeKey(.delete, modifierFlags: [])
      }
      url.typeText(String(number))
      XCTAssertEqual(url.value as? String, path + String(number))
      click(app.buttons["editRepeatSend"], in: app)
      XCTAssertTrue(app.buttons["requestWindowShowInTraffic"].waitForExistence(timeout: 5))
    }
    let controls = app.descendants(matching: .any)
    click(controls["requestHistory"].firstMatch, in: app)
    click(app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "#1 ·")).firstMatch, in: app)
    let more = controls["requestResponseMore"].firstMatch
    click(more, in: app)
    click(app.menuItems["Pin as Baseline"], in: app)
    click(app.buttons["requestCompare"], in: app)
    XCTAssertTrue(controls["requestComparison-1-3"].firstMatch.waitForExistence(timeout: 5))
    let field = controls["difference-Response.body.requestId"].firstMatch
    let ignore = app.buttons["requestIgnore-Response.body.requestId"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    XCTAssertFalse(ignore.exists, "A field offers to be hidden only under the pointer.")
    let comparison = controls["requestComparison-1-3"].firstMatch
    let traffic = app.buttons["requestWindowShowInTraffic"]
    let compare = app.buttons["requestCompare"]
    let frame = app.windows.firstMatch.frame
    for control in [comparison, compare, traffic, more] {
      XCTAssertTrue(frame.contains(control.frame))
      XCTAssertTrue(control.isHittable)
    }
    XCTAssertLessThanOrEqual(comparison.frame.maxX, compare.frame.minX)
    XCTAssertLessThanOrEqual(compare.frame.maxX, traffic.frame.minX)
    XCTAssertLessThanOrEqual(traffic.frame.maxX, more.frame.minX)
    field.hover()
    click(ignore, in: app)
    XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    click(controls["requestIgnoredFields"].firstMatch, in: app)
    click(app.menuItems["Show All Fields"], in: app)
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    click(more, in: app)
    XCTAssertTrue(app.menuItems["Unpin Baseline"].waitForExistence(timeout: 5))
    click(app.menuItems["Open Request in New Tab"], in: app)
    XCTAssertTrue(app.buttons["requestCompare"].waitForNonExistence(timeout: 5))
    XCTAssertEqual(url.value as? String, path + "1")
    app.typeKey("[", modifierFlags: [.command, .shift])
    XCTAssertEqual(url.value as? String, path + "3")
    XCTAssertTrue(controls["requestComparison-1-3"].firstMatch.waitForExistence(timeout: 5))
  }

  @MainActor
  func testCollectionsShortcutsPreserveDraftAndSave() {
    let app = launchWorkspace()
    defer { app.terminate() }
    click(app.buttons["nav-Collections"], in: app)
    XCTAssertTrue(app.buttons["workspaceNewRequest"].waitForExistence(timeout: 5))
    app.typeKey("t", modifierFlags: .command)
    let url = app.textFields["editRepeatURL"]
    XCTAssertTrue(url.waitForExistence(timeout: 5))
    replaceText(in: url, with: "https://example.org/users?page=1", app: app)
    replaceText(in: app.textFields["requestName"], with: "Orders", app: app)
    click(app.buttons["requestTabParams"], in: app)
    app.typeKey("t", modifierFlags: .command)
    let first = app.buttons["openRequestOrders"]
    XCTAssertTrue(first.waitForExistence(timeout: 5))
    app.typeKey("[", modifierFlags: [.command, .shift])
    XCTAssertEqual(url.value as? String, "https://example.org/users?page=1")
    app.typeKey("]", modifierFlags: [.command, .shift])
    XCTAssertEqual(url.value as? String, "https://")
    click(first, in: app)
    XCTAssertEqual(url.value as? String, "https://example.org/users?page=1")
    app.typeKey("s", modifierFlags: .command)
    XCTAssertTrue(app.buttons["requestWindowSaveChanges"].waitForExistence(timeout: 5))
    assertLabel("Hide Sidebar", on: app.buttons["sidebar-toggle"])
    XCTAssertNotEqual(first.value as? String, "Unsaved changes", "A saved tab should lose its unsaved dot.")
    capture("Collections — saved query and second tab", in: app)
    app.typeKey("w", modifierFlags: .command)
    XCTAssertTrue(app.buttons["requestWindowSave"].waitForExistence(timeout: 5))
  }

  @MainActor
  func testBreakpointRulePreviewUsesTheCurrentDraftAndValidatesInput() {
    let app = launchWorkspace()
    defer { app.terminate() }
    openRuleDraft("Breakpoint", in: app)
    replaceText(in: app.textFields["Rule name"], with: "QA matching preview", app: app)
    exerciseMatching(in: app, screenshotName: "Breakpoint — matching preview")

    click(app.textFields["rule-test-url"], in: app)
    app.textFields["rule-test-url"].typeKey(.return, modifierFlags: [])
    assertRuleResult("Matches", in: app)
    XCTAssertTrue(app.textFields["URL pattern"].exists)
    XCTAssertTrue(app.buttons["Save Rule"].exists, "Return in the tester must leave the draft unsaved.")

    replaceText(in: app.textFields["rule-test-url"], with: "not a URL", app: app)
    assertRuleResult("Check URL", in: app)
    replaceText(in: app.textFields["rule-test-url"], with: "https://api.example.com/users", app: app)

    choose("Regex", from: app.popUpButtons["Match as"], in: app)
    replaceText(in: app.textFields["URL pattern"], with: "[", app: app)
    assertRuleResult("Check Pattern", in: app)
    capture("Breakpoint — invalid pattern feedback", in: app)
  }

  @MainActor
  func testMapLocalRulePreviewWorksBeforeSavingAResponse() {
    let app = launchWorkspace()
    defer { app.terminate() }
    openRuleDraft("Map Local", in: app)
    exerciseMatching(in: app, screenshotName: "Map Local — matching preview")
  }

  @MainActor
  func testRewriteRulePreviewWorksBeforeAddingAnAction() {
    let app = launchWorkspace()
    defer { app.terminate() }
    openRuleDraft("Rewrite", in: app)
    exerciseMatching(in: app, screenshotName: "Rewrite — matching preview")
  }

  @MainActor
  func testDeletedRuleComesBackWithTheToastAndTheKeyboard() {
    let app = launchWorkspace()
    defer { app.terminate() }
    openRuleDraft("Breakpoint", in: app)
    replaceText(in: app.textFields["Rule name"], with: "QA undo", app: app)
    click(app.buttons["Save Rule"], in: app)
    let row = app.buttons["Open QA undo"].firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 5))

    row.rightClick()
    click(app.menuItems["Delete Rule"], in: app)
    let undo = app.buttons["Undo"]
    XCTAssertTrue(undo.waitForExistence(timeout: 5))
    XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    capture("Rules — deleted, with Undo", in: app)
    click(undo, in: app)
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    capture("Rules — brought back", in: app)

    row.rightClick()
    click(app.menuItems["Delete Rule"], in: app)
    XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    app.typeKey("z", modifierFlags: .command)
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    app.typeKey("z", modifierFlags: [.command, .shift])
    XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    app.typeKey("z", modifierFlags: .command)
    XCTAssertTrue(row.waitForExistence(timeout: 5))
  }

  @MainActor
  func testDuplicatedRuleGoesUnderTheOriginalAndOutWithTheKeyboard() {
    let app = launchWorkspace()
    defer { app.terminate() }
    openRuleDraft("Breakpoint", in: app)
    replaceText(in: app.textFields["Rule name"], with: "QA copy", app: app)
    click(app.buttons["Save Rule"], in: app)
    let row = app.buttons["Open QA copy"].firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 5))

    row.rightClick()
    click(app.menuItems["Duplicate Rule"], in: app)
    let copy = app.buttons["Open Copy of QA copy"].firstMatch
    XCTAssertTrue(copy.waitForExistence(timeout: 5))
    XCTAssertGreaterThan(copy.frame.minY, row.frame.minY)
    capture("Rules — duplicated", in: app)

    app.typeKey("z", modifierFlags: .command)
    XCTAssertTrue(copy.waitForNonExistence(timeout: 5))
    XCTAssertTrue(row.exists)
    app.typeKey("z", modifierFlags: [.command, .shift])
    XCTAssertTrue(copy.waitForExistence(timeout: 5))
  }

  @MainActor
  func testAddTrafficMarkerShortcut() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    assertRequestCount("3 requests", in: app)
    let layout = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
    let identifier = TISGetInputSourceProperty(layout, kTISPropertyInputSourceID).map {
      Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
    }
    let key = identifier == "com.apple.keylayout.2SetHangul" ? "ㅡ" : "m"
    app.typeKey(key, modifierFlags: [.control, .option])
    XCTAssertTrue(app.buttons["activeTrafficMarker"].waitForExistence(timeout: 4))
  }

  @MainActor
  func testRequestMenuIsAboutTheSelectedRequest() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    assertRequestCount("3 requests", in: app)
    click(app.buttons["/contact"].firstMatch, in: app)
    let request = app.menuBars.menuBarItems["Request"]
    let file = app.menuBars.menuBarItems["File"]
    request.click()
    let copyURL = request.menuItems["Copy URL"]
    XCTAssertTrue(copyURL.waitForExistence(timeout: 4))
    XCTAssertTrue(copyURL.isEnabled)
    for title in ["Edit and Repeat…", "Previous Request", "Next Request", "Reopen Closed Request"] {
      XCTAssertTrue(request.menuItems[title].exists, title)
      XCTAssertFalse(file.menuItems[title].exists, title)
    }
    app.typeKey(.escape, modifierFlags: [])
    app.typeKey("n", modifierFlags: [.command, .shift])
    XCTAssertTrue(app.staticTexts["New Rule"].firstMatch.waitForExistence(timeout: 5))
  }

  @MainActor
  func testTrafficToolsMarkerWaterfallAndSnapshot() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    assertRequestCount("3 requests", in: app)
    let menu = app.descendants(matching: .any)["trafficTools"].firstMatch
    func chooseTool(_ name: String) {
      XCTAssertTrue(menu.waitForExistence(timeout: 5))
      menu.click()
      let item = app.menuItems[name].firstMatch
      XCTAssertTrue(item.waitForExistence(timeout: 4))
      item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
    }
    app.menuBars.menuBarItems["File"].click()
    app.menuItems["Add Traffic Marker"].firstMatch.click()
    XCTAssertTrue(app.buttons["activeTrafficMarker"].waitForExistence(timeout: 4))
    click(app.buttons["nav-Collections"], in: app)
    click(app.buttons["workspace-Traffic"], in: app)
    XCTAssertTrue(app.buttons["activeTrafficMarker"].waitForExistence(timeout: 4))
    chooseTool("Traffic Waterfall")
    let done = app.buttons["trafficToolsDone"].firstMatch
    XCTAssertTrue(done.waitForExistence(timeout: 4))
    XCTAssertTrue(app.buttons["waterfall-1"].firstMatch.exists)
    capture("Traffic — Waterfall", in: app)
    choose("Marker 1", from: app.popUpButtons["waterfallScope"].firstMatch, in: app)
    XCTAssertTrue(app.buttons["waterfall-1"].firstMatch.waitForNonExistence(timeout: 4))
    done.click()
    XCTAssertTrue(done.waitForNonExistence(timeout: 4))
    let row = app.buttons["/contact"].firstMatch
    app.buttons["/api/missing"].firstMatch.rightClick()
    let report = app.menuItems["Debug Snapshot…"].firstMatch
    XCTAssertTrue(report.waitForExistence(timeout: 4))
    report.click()
    XCTAssertTrue(app.buttons["Copy Debug Report"].waitForExistence(timeout: 4))
    let draft = app.textViews["trafficReportDraft"].firstMatch
    XCTAssertTrue(draft.waitForExistence(timeout: 4))
    XCTAssertTrue((draft.value as? String)?.contains("[redacted]") == true)
    capture("Traffic — Debug Snapshot", in: app)
    done.click()
    XCTAssertTrue(done.waitForNonExistence(timeout: 4))
    row.rightClick()
    app.menuItems["Why This Rule?"].firstMatch.click()
    let hit = app.staticTexts["ruleHitRow"].firstMatch
    XCTAssertTrue(hit.waitForExistence(timeout: 4))
    XCTAssertEqual(hit.value as? String, "QA breakpoint, Breakpoint, Request, Deleted")
    capture("Traffic — Applied rules", in: app)
    done.click()
    XCTAssertTrue(done.waitForNonExistence(timeout: 4))
    menu.click()
    XCTAssertFalse(app.menuItems["Floating Traffic"].firstMatch.isHittable)
    XCTAssertFalse(app.menuItems["Add Traffic Marker"].firstMatch.isHittable)
    app.typeKey(.escape, modifierFlags: [])
    app.menuBars.menuBarItems["Window"].click()
    click(app.menuItems["Floating Traffic"].firstMatch, in: app)
    let floating = app.dialogs["lens.floatingTraffic"].firstMatch
    XCTAssertTrue(floating.waitForExistence(timeout: 5))
    let target = floating.descendants(matching: .any)["floatingRow-2"].firstMatch
    XCTAssertTrue(target.waitForExistence(timeout: 5))
    app.activate()
    let titleBar = floating.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.05))
    titleBar.click(forDuration: 0.15, thenDragTo: titleBar.withOffset(CGVector(dx: -380, dy: 90)))
    let originalFrame = floating.frame
    let attachment = XCTAttachment(screenshot: floating.screenshot())
    attachment.name = "Traffic — Floating Traffic"
    attachment.lifetime = .keepAlways
    add(attachment)
    target.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).click()
    let close = floating.buttons["trafficPeekClose"].firstMatch
    XCTAssertTrue(close.waitForExistence(timeout: 5))
    XCTAssertEqual(floating.staticTexts["trafficPeekPath"].value as? String, "/contact")
    close.click()
    XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    XCTAssertEqual(floating.frame, originalFrame)
    target.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).doubleClick()
    XCTAssertTrue(app.buttons["transactionEditRepeat"].waitForExistence(timeout: 5))
  }

  @MainActor
  func testTrafficArrivalsWhileReadingEarlierRows() {
    let app = launchWorkspace(arrivalsFixture: true)
    defer { app.terminate() }
    let row = app.buttons["/orders/60"].firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 8))
    let newest = app.buttons["jumpToNewestTraffic"].firstMatch
    XCTAssertFalse(newest.exists)
    app.activate()
    row.scroll(byDeltaX: 0, deltaY: -540)
    XCTAssertTrue(newest.waitForExistence(timeout: 8))
    XCTAssertTrue(newest.label.contains("new request"))
    let errors = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+ errors?")).firstMatch
    XCTAssertTrue(errors.waitForExistence(timeout: 5))
    capture("Traffic — Arrivals", in: app)
    click(newest, in: app)
    XCTAssertTrue(newest.waitForNonExistence(timeout: 4))
    let updated = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "/updates/")).firstMatch
    XCTAssertTrue(updated.waitForExistence(timeout: 5))
    XCTAssertTrue(updated.isHittable)
  }

  @MainActor
  func testLiveTrafficFieldsAndSegment() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    assertRequestCount("3 requests", in: app)
    let row = app.buttons["/api/missing"].firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    XCUIElement.perform(withKeyModifiers: .shift) {
      row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
    }
    let close = app.buttons["trafficPeekClose"].firstMatch
    XCTAssertTrue(close.waitForExistence(timeout: 5))
    let body = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "missing")).firstMatch
    XCTAssertTrue(body.waitForExistence(timeout: 5))
    for command in ["Watch Value", "Add as Column"] {
      body.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 42, dy: 29)).rightClick()
      let item = app.menuItems[command].firstMatch
      XCTAssertTrue(item.waitForExistence(timeout: 4))
      item.click()
    }
    close.click()
    XCTAssertTrue(close.waitForNonExistence(timeout: 4))
    let value = app.staticTexts["trafficWatchValue"].firstMatch
    XCTAssertTrue(value.waitForExistence(timeout: 4))
    XCTAssertEqual(value.value as? String, "missing")
    XCTAssertTrue(app.buttons["Remove Column"].firstMatch.exists)
    capture("Traffic — Watch and column", in: app)
    row.rightClick()
    app.menuItems["Start Marker Here"].firstMatch.click()
    let active = app.buttons["activeTrafficMarker"].firstMatch
    XCTAssertTrue(active.waitForExistence(timeout: 4))
    let options = app.descendants(matching: .any)["trafficMarkerMenu-2"].firstMatch
    capture("Traffic — Marker", in: app)
    click(options, in: app)
    let save = app.menuItems["Save Segment…"].firstMatch
    XCTAssertTrue(save.waitForExistence(timeout: 4))
    XCTAssertTrue(save.isEnabled)
    save.click()
    XCTAssertTrue(app.staticTexts["Save Capture"].firstMatch.waitForExistence(timeout: 5))
    XCTAssertTrue(app.textFields.matching(NSPredicate(format: "value == %@", "Marker 1")).firstMatch.exists)
    app.typeKey(.escape, modifierFlags: [])
  }

  @MainActor
  func testArrowsGoOnInTrafficAfterTheCommandBar() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    let query = app.textFields["commandQuery"]
    func body(_ text: String) -> XCUIElement {
      app.textViews.matching(NSPredicate(format: "value CONTAINS %@", text)).firstMatch
    }
    click(app.buttons["/api/missing"].firstMatch, in: app)
    XCTAssertTrue(body("missing").waitForExistence(timeout: 5))

    app.typeKey("l", modifierFlags: .command)
    XCTAssertTrue(query.waitForExistence(timeout: 4))
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(query.waitForNonExistence(timeout: 4))
    app.typeKey(.downArrow, modifierFlags: [])
    XCTAssertTrue(body("Created").waitForExistence(timeout: 5))

    app.typeKey("l", modifierFlags: .command)
    XCTAssertTrue(query.waitForExistence(timeout: 4))
    app.typeKey("l", modifierFlags: .command)
    XCTAssertTrue(query.waitForNonExistence(timeout: 4))
    app.typeKey(.downArrow, modifierFlags: [])
    XCTAssertTrue(body("users").waitForExistence(timeout: 5))
  }

  @MainActor
  func testTrafficPeekComparesAndReturnsToSelection() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    click(app.buttons["/api/users"].firstMatch, in: app)
    XCTAssertTrue(app.buttons["transactionEditRepeat"].waitForExistence(timeout: 5))
    let row = app.buttons["/contact"].firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    let point = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    XCUIElement.perform(withKeyModifiers: .shift) { point.click() }
    XCTAssertTrue(app.buttons["trafficPeekClose"].waitForExistence(timeout: 5))
    let compare = app.buttons["trafficPeekCompare"]
    XCTAssertTrue(compare.waitForExistence(timeout: 5))
    compare.click()
    let path = app.staticTexts["difference-Request.path"]
    XCTAssertTrue(path.waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["difference-Request.method"].exists)
    XCTAssertFalse(app.staticTexts["difference-Request.host"].exists)
    capture("Traffic — Compare", in: app)
    compare.click()
    XCTAssertTrue(app.buttons["sideBySideRequestSection-body"].waitForExistence(timeout: 5))
    compare.click()
    XCTAssertTrue(path.waitForExistence(timeout: 5))
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(compare.waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["/api/users"].waitForExistence(timeout: 5))
  }

  @MainActor
  func testTrafficShiftClickPreviewsWithoutReplacingDockSelection() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    assertRequestCount("3 requests", in: app)
    let close = app.buttons["trafficPeekClose"]
    let dock = app.buttons["transactionEditRepeat"]
    let row = app.buttons["/contact"].firstMatch
    func preview() {
      XCTAssertTrue(row.waitForExistence(timeout: 5))
      let point = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      XCUIElement.perform(withKeyModifiers: .shift) { point.click() }
      XCTAssertTrue(close.waitForExistence(timeout: 5))
      XCTAssertTrue(app.buttons["sideBySideRequestSection-body"].exists)
      XCTAssertTrue(app.buttons["sideBySideResponseSection-body"].exists)
      XCTAssertEqual(app.staticTexts["trafficPeekPath"].value as? String, "/contact")
    }

    preview()
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    XCTAssertFalse(dock.exists)

    click(app.buttons["/api/users"].firstMatch, in: app)
    XCTAssertTrue(dock.waitForExistence(timeout: 5))
    preview()
    capture("Traffic — Peek above existing detail", in: app)
    click(close, in: app)
    XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    XCTAssertTrue(dock.waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["/api/users"].exists)

    preview()
    let header = app.staticTexts["trafficPeekPath"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    header.click(forDuration: 0.15, thenDragTo: header.withOffset(CGVector(dx: 120, dy: 0)))
    XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    XCTAssertTrue(dock.exists)
  }

  @MainActor
  func testAdvancedFiltersNarrowTrafficAndCanBeRemovedFromVisibleChips() {
    let app = launchWorkspace(trafficFixture: true)
    defer { app.terminate() }
    assertRequestCount("3 requests", in: app)

    click(app.buttons["advancedFiltersButton"], in: app)
    choose("JSON", from: app.popUpButtons["advancedContentType"], in: app)
    assertRequestCount("3 requests", in: app)
    click(app.buttons["applyAdvancedFilters"], in: app)
    assertRequestCount("2 / 3 requests", in: app)
    XCTAssertTrue(app.buttons["removeContentTypeFilter"].exists)

    click(app.buttons["advancedFiltersButton"], in: app)
    XCTAssertTrue(app.textFields["filterValue-0"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["applyAdvancedFilters"].isEnabled)
    replaceText(in: app.textFields["filterValue-0"], with: "/api/users", app: app)
    click(app.buttons["applyAdvancedFilters"], in: app)
    assertRequestCount("1 / 3 requests", in: app)
    capture("Traffic — JSON and URL filters", in: app)

    click(app.buttons["removeContentTypeFilter"], in: app)
    assertRequestCount("1 / 3 requests", in: app)
    click(app.buttons["clearAdvancedFilters"], in: app)
    assertRequestCount("3 requests", in: app)

    click(app.buttons["quick-filter-errors"], in: app)
    assertRequestCount("1 / 3 requests", in: app)
    click(app.buttons["advancedFiltersButton"], in: app)
    choose("JSON", from: app.popUpButtons["advancedContentType"], in: app)
    click(app.buttons["applyAdvancedFilters"], in: app)
    assertRequestCount("1 / 3 requests", in: app)
    click(app.buttons["clearAdvancedFilters"], in: app)
    assertRequestCount("1 / 3 requests", in: app)
    click(app.buttons["quick-filter-all"], in: app)
    assertRequestCount("3 requests", in: app)

    click(app.buttons["advancedFiltersButton"], in: app)
    click(app.descendants(matching: .any)["advancedBreakpointOnly"].firstMatch, in: app)
    click(app.buttons["applyAdvancedFilters"], in: app)
    assertRequestCount("1 / 3 requests", in: app)
    XCTAssertTrue(app.buttons["/contact"].exists)
    capture("Traffic — recorded breakpoint hit", in: app)
  }

  @MainActor
  func testAdvancedFilterDraftCancellationAndValidationInDarkAppearance() {
    let app = launchWorkspace(appearance: "dark", trafficFixture: true)
    defer { app.terminate() }
    assertRequestCount("3 requests", in: app)

    click(app.buttons["advancedFiltersButton"], in: app)
    choose("JSON", from: app.popUpButtons["advancedContentType"], in: app)
    click(app.buttons["cancelAdvancedFilters"], in: app)
    assertRequestCount("3 requests", in: app)
    XCTAssertFalse(app.buttons["removeContentTypeFilter"].exists)

    click(app.buttons["advancedFiltersButton"], in: app)
    choose("Duration", from: app.popUpButtons["filterProperty-0"], in: app)
    replaceText(in: app.textFields["filterValue-0"], with: "not a number", app: app)
    XCTAssertFalse(app.buttons["applyAdvancedFilters"].isEnabled)
    XCTAssertTrue(app.descendants(matching: .any)["filterValidation-0"].exists)
    capture("Advanced filters — numeric validation in dark appearance", in: app)
    click(app.buttons["cancelAdvancedFilters"], in: app)
    assertRequestCount("3 requests", in: app)

    click(app.buttons["advancedFiltersButton"], in: app)
    choose("JSON", from: app.popUpButtons["advancedContentType"], in: app)
    click(app.buttons["applyAdvancedFilters"], in: app)
    assertRequestCount("2 / 3 requests", in: app)
    capture("Traffic — active JSON filter in dark appearance", in: app)
  }

  @MainActor
  func testUninspectedTunnelAndRuleOfferInspectHost() {
    let app = launchWorkspace(trafficFixture: true, tunnelFixture: true)
    defer { app.terminate() }
    assertRequestCount("3 requests", in: app)
    let notInspected = NSPredicate(format: "label == 'Not inspected'")
    XCTAssertFalse(app.descendants(matching: .any).matching(notInspected).firstMatch.exists)
    capture("Traffic — uninspected connections folded", in: app)
    click(app.buttons["showUninspectedConnections"], in: app)

    let tunnel = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Not inspected'")).firstMatch
    XCTAssertTrue(tunnel.waitForExistence(timeout: 5))
    capture("Traffic — uninspected tunnel", in: app)

    tunnel.rightClick()
    let menuItem = app.menuItems["Inspect This Host"]
    XCTAssertTrue(menuItem.waitForExistence(timeout: 5))
    XCTAssertTrue(menuItem.isEnabled)
    app.typeKey(.escape, modifierFlags: [])

    click(tunnel, in: app)
    let inspect = app.buttons["transactionInspectHost"]
    XCTAssertTrue(inspect.waitForExistence(timeout: 5))
    capture("Traffic — tunnel detail", in: app)
    click(inspect, in: app)
    let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == false"), object: inspect)
    XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 5), .completed)
    capture("Traffic — host inspected", in: app)

    tunnel.rightClick()
    XCTAssertTrue(menuItem.waitForExistence(timeout: 5))
    XCTAssertFalse(menuItem.isEnabled, "An inspected host has nothing to add.")
    app.typeKey(.escape, modifierFlags: [])

    click(app.buttons["nav-Traffic"], in: app)
    let request = app.descendants(matching: .any).matching(NSPredicate(format: "label == '/api/users'")).firstMatch
    XCTAssertTrue(request.waitForExistence(timeout: 5))
    request.rightClick()
    click(app.menuItems["Create Rule"], in: app)
    click(app.menuItems["Breakpoint…"], in: app)
    let notice = app.buttons["rule-inspect-host"]
    XCTAssertTrue(notice.waitForExistence(timeout: 5))
    capture("Rule — uninspected host notice", in: app)
    click(notice, in: app)
    let added = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: notice)
    XCTAssertEqual(XCTWaiter.wait(for: [added], timeout: 5), .completed)
    capture("Rule — host inspected", in: app)

    app.typeKey(",", modifierFlags: .command)
    let capturePage = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label == 'Capture' AND identifier != 'nav-Capture'")).firstMatch
    if capturePage.waitForExistence(timeout: 5) {
      capturePage.click()
      XCTAssertTrue(app.buttons["Remove pinned.lens.test"].waitForExistence(timeout: 5))
      XCTAssertTrue(app.buttons["Remove qa.lens.test"].exists)
    }
    let settings = XCTAttachment(screenshot: app.windows.element(boundBy: 0).screenshot())
    settings.name = "Settings — inspected hosts"
    settings.lifetime = .keepAlways
    add(settings)
  }

  @MainActor
  private func launchWorkspace(
    appearance: String = "light",
    theme: String? = nil,
    trafficFixture: Bool = false,
    captureGroups: Bool = false,
    tunnelFixture: Bool = false,
    comparisonFixture: Bool = false,
    arrivalsFixture: Bool = false,
    korean: Bool = false,
  ) -> XCUIApplication {
    let app = XCUIApplication()
    if korean {
      app.launchArguments += ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
    }
    app.launchEnvironment["LENS_TEST_ISOLATION"] = "1"
    app.launchEnvironment["LENS_UI_TESTING"] = "1"
    app.launchEnvironment["LENS_RULE_FILTER_QA_WINDOW"] = "1"
    app.launchEnvironment["LENS_APPEARANCE"] = appearance
    app.launchEnvironment["LENS_THEME_DEMO"] = theme
    if comparisonFixture {
      app.launchEnvironment["LENS_COMPARISON_QA"] = "1"
    }
    if captureGroups {
      app.launchEnvironment["LENS_CAPTURE_GROUPS_QA"] = "1"
    }
    if trafficFixture || arrivalsFixture || captureGroups {
      app.launchEnvironment["LENS_RULE_FILTER_QA"] = "1"
    }
    if arrivalsFixture {
      app.launchEnvironment["LENS_TRAFFIC_ARRIVALS_QA"] = "1"
    }
    if tunnelFixture {
      app.launchEnvironment["LENS_RULE_FILTER_QA_TUNNEL"] = "1"
    }
    app.launchArguments += [
      "-ApplePersistenceIgnoreState",
      "YES",
      "-appearancePreference",
      appearance,
      "-hasCompletedOnboarding",
      "YES",
      "-trafficShowsUninspectedConnections",
      "NO",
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
    XCTAssertTrue(app.buttons["nav-Traffic"].waitForExistence(timeout: 5))
    if captureGroups, !app.buttons["nav-device-this-mac"].waitForExistence(timeout: 5) {
      click(app.buttons["nav-Capture"], in: app)
    }
    return app
  }

  @MainActor
  private func openRuleDraft(_ kind: String, in app: XCUIApplication) {
    click(app.buttons["nav-Rules"], in: app)
    click(app.buttons["quick-filter-\(kind)"], in: app)
    click(app.buttons.matching(identifier: "New Rule").firstMatch, in: app)
    click(app.buttons["Create Rule"], in: app)
    XCTAssertTrue(app.textFields["URL pattern"].waitForExistence(timeout: 5))
    replaceText(in: app.textFields["URL pattern"], with: "api.example.com/*", app: app)
    click(app.buttons["rule-test-toggle"], in: app)
    XCTAssertTrue(app.textFields["rule-test-url"].waitForExistence(timeout: 5))
  }

  @MainActor
  private func exerciseMatching(in app: XCUIApplication, screenshotName: String) {
    replaceText(in: app.textFields["rule-test-url"], with: "https://api.example.com/users", app: app)
    assertRuleResult("Matches", in: app)
    capture(screenshotName, in: app)

    replaceText(in: app.textFields["rule-test-url"], with: "https://other.example.com/users", app: app)
    assertRuleResult("Does Not Match", in: app)
    replaceText(in: app.textFields["rule-test-url"], with: "https://api.example.com/users", app: app)
    assertRuleResult("Matches", in: app)

    replaceText(in: app.textFields["URL pattern"], with: "other.example.com/*", app: app)
    assertRuleResult("Does Not Match", in: app)
    replaceText(in: app.textFields["URL pattern"], with: "api.example.com/*", app: app)
    assertRuleResult("Matches", in: app)
    XCTAssertTrue(app.buttons["Save Rule"].exists, "Testing an unsaved draft must not save the rule.")
  }

  @MainActor
  private func assertRuleResult(_ title: String, in app: XCUIApplication) {
    XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
  }

  @MainActor
  private func assertRequestCount(_ count: String, in app: XCUIApplication) {
    let label = NSPredicate(
      format: "label == %@ OR value == %@ OR label BEGINSWITH %@ OR value BEGINSWITH %@ OR label == %@ OR value == %@",
      count,
      count,
      count + " · ",
      count + " · ",
      "· " + count,
      "· " + count,
    )
    XCTAssertTrue(app.staticTexts.matching(label).firstMatch.waitForExistence(timeout: 5))
    if !count.contains("/") {
      let filtered = NSPredicate(format: "label BEGINSWITH '· ' AND label ENDSWITH ' requests' AND label CONTAINS ' / '")
      let gone = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "exists == false"),
        object: app.staticTexts.matching(filtered).firstMatch,
      )
      XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed)
    }
  }

  @MainActor
  private func assertLabel(_ label: String, on element: XCUIElement) {
    let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
    XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
  }

  @MainActor
  private func click(_ element: XCUIElement, in app: XCUIApplication) {
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    XCTAssertTrue(element.waitForExistence(timeout: 5))
    XCTAssertTrue(element.isEnabled)
    element.click()
  }

  @MainActor
  private func replaceText(in field: XCUIElement, with value: String, app: XCUIApplication) {
    click(field, in: app)
    field.typeKey("a", modifierFlags: .command)
    field.typeText(value)
  }

  @MainActor
  private func choose(_ value: String, from picker: XCUIElement, in app: XCUIApplication) {
    click(picker, in: app)
    click(app.menuItems[value], in: app)
  }

  @MainActor
  private func capture(_ name: String, in app: XCUIApplication) {
    let surface = app.sheets.firstMatch.exists ? app.sheets.firstMatch : app.windows.firstMatch
    let attachment = XCTAttachment(screenshot: surface.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
