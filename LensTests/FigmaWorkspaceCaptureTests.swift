#if os(macOS)
import AppFeature
import AppKit
import BreakpointQueueFeature
import CloudKit
import ComposableArchitecture
import Darwin
import Dependencies
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import LensSync
import NIOCore
import NIOPosix
import SettingsFeature
import SettingsUI
import SQLiteData
import StructuredQueries
import SwiftUI
import ThemeUI
import TrafficFeature
import WorkspaceChromeUI
import XCTest
@testable import Lens
@testable import ProxyEngine

final class FigmaWorkspaceCaptureTests: XCTestCase {
  override func setUp() {
    super.setUp()
    guard ProcessInfo.processInfo.environment["LENS_FIGMA_CAPTURE"] == "1" else { return }
    prepareDependencies {
      $0.uuid = UUIDGenerator { UUID() }
    }
  }

  @MainActor
  func testCaptureProductionWorkspace() async throws {
    guard ProcessInfo.processInfo.environment["LENS_FIGMA_CAPTURE"] == "1" else {
      throw XCTSkip("Set LENS_FIGMA_CAPTURE=1 to export production workspace views.")
    }
    let artifactRoot = ProcessInfo.processInfo.environment["LENS_FIGMA_ARTIFACT_DIR"] ?? "/tmp/lens-figma-actual"
    let directory = URL(fileURLWithPath: artifactRoot, isDirectory: true)
      .appendingPathComponent("workspace", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let keys = [
      "LENS_FIGMA_RULE_EDITOR",
      "LENS_FIGMA_SETTINGS_SEARCH",
      "LENS_FIGMA_COLLECTION_DETAIL",
      "LENS_FIGMA_DETAIL_TAB",
      "LENS_FIGMA_REQUEST_HEADERS",
      "LENS_FIGMA_EDIT_REPEAT",
      "LENS_ONBOARDING_STEP",
      "LENS_SIDEBAR_COLLAPSED",
      "LENS_DEVICE_DEMO",
      "LENS_MAP_LOCAL_EDITOR_DEMO",
      "LENS_THEME_DEMO",
      "LENS_MAIN_SNAPSHOT",
    ]
    let previous = keys.map { ($0, ProcessInfo.processInfo.environment[$0]) }
    for key in keys {
      unsetenv(key)
    }
    defer {
      for (key, value) in previous {
        if let value {
          setenv(key, value, 1)
        } else {
          unsetenv(key)
        }
      }
    }

    let suite = "com.whitehyun.Lens.FigmaCapture.Workspace.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: "hasCompletedOnboarding")
    defaults.set(true, forKey: "hasCompletedProxySetup")
    defaults.set(true, forKey: "hasShownDeviceSetup")
    defaults.set(1, forKey: "onboardingProgressMigrationVersion")
    defaults.set(false, forKey: "deviceStatusCardExpanded")

    let database = try LensDatabase.makeTemporary()
    let identity = AuthIdentity(userID: UUID(), sessionID: UUID())
    let session = AuthSession(
      accessToken: "isolated-fixture-access",
      refreshToken: "isolated-fixture-refresh",
      identity: identity,
      expiresAt: Date().addingTimeInterval(3600),
    )
    let storedSession = PersistedAuthSession(
      refreshToken: session.refreshToken,
      userID: identity.userID,
      sessionID: identity.sessionID,
      lastValidatedAt: Date(),
    )
    try await withDependencies {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
      $0.date.now = Date()
      $0.authAPIClient = AuthAPIClient(
        requestEmailOTP: { _ in },
        verifyEmailOTP: { _, _ in session },
        refreshSession: { _ in session },
        signOutCurrentSession: { _ in },
      )
      $0.authCredentialStore = AuthCredentialStoreClient(
        load: { storedSession },
        save: { _ in },
        delete: {
        },
      )
      $0.authAccountCache = .noop
      $0.googleSignInClient = .unavailable
    } operation: {
      let auth = AuthSessionStore()
      await auth.restore()
      XCTAssertTrue(auth.state.isAuthenticated)
      let account = AccountStore(client: .preview, accountID: identity.userID)
      let persistence = PersistenceManager(database: database)
      persistence.ensureDefaultSpace()
      let server = WorkspaceCaptureServer()
      let coordinator = ProxyCoordinator(
        advertisedHostProvider: { _ in "127.0.0.1" },
        proxyServerFactory: { _, _, _, _, _ in server },
      )
      let appState = AppState(
        persistence: persistence,
        accountStore: account,
        canStartProxy: { false },
        coordinator: coordinator,
        systemProxyManager: SystemProxyManager(
          clientFactory: { throw AuthAPIError.configuration },
          ownershipStore: WorkspaceCaptureOwnershipStore(),
          initialHelperStatus: .notInstalled,
          manualHelperPlistExists: { false },
        ),
      )
      let sync = PersonalSyncManager(userDefaults: defaults, accountStatusProvider: { .available })
      let fixture = WorkspaceCaptureEnvironment(
        appState: appState,
        auth: auth,
        account: account,
        defaults: defaults,
        sync: sync,
        sharing: SpaceSharingManager(database: database, syncManager: sync),
      )
      var manifest = [WorkspaceCaptureEntry]()

      @MainActor
      func main(_ name: String, _ scenario: String) async throws {
        try await manifest.append(capture(
          fixture.inject(MainWindow()),
          named: name,
          scenario: scenario,
          source: "Lens/Views/MainWindow.swift",
          size: NSSize(width: 1200, height: 780),
          in: directory,
        ))
      }

      appState.selectedSidebarSection = .allTraffic
      try await main("01-traffic-empty", "Traffic with no captured requests; proxy stopped")
      appState.selectedSidebarSection = .sessions
      try await main("02-sessions-empty", "Sessions before any captures have been saved")
      appState.selectedSidebarSection = .collections
      try await main("03-collections-empty", "Collections before any requests have been saved")

      appState.selectedSidebarSection = .rules
      try await main("04-rules-empty", "Rules page with no rules or folders")

      let traffic = appState.coordinator.trafficStore
      let transactionIDs = try await seedTraffic(traffic)
      appState.selectedSidebarSection = .allTraffic
      try await main("07-traffic-populated", "Synthetic HTTP responses in the production traffic table; proxy stopped")
      appState.appStore.send(.traffic(.selectionChanged(transactionIDs[0])))
      try await main("08-traffic-detail", "Selected request in the production bottom detail dock")
      appState.dismissDetail()
      appState.appStore.send(.traffic(.binding(.set(\.filter.searchText, "unmatched-endpoint"))))
      try await main("09-traffic-no-results", "Traffic search with no matching URLs")
      appState.appStore.send(.traffic(.binding(.set(\.filter.searchText, ""))))

      await appState.replaceBreakpointRules(Self.breakpoints, forSpace: appState.activeSpaceId)
      await appState.replaceMapLocalRules(Self.mapLocal, forSpace: appState.activeSpaceId)
      await appState.replaceRewriteRules(Self.rewrites, forSpace: appState.activeSpaceId)
      appState.selectedSidebarSection = .rules
      unsetenv("LENS_FIGMA_RULE_EDITOR")
      try await main("10-rules-collapsed", "Rules page with every kind's cards collapsed")
      for (index, editor) in ["breakpoints", "map-local", "rewrite"].enumerated() {
        setenv("LENS_FIGMA_RULE_EDITOR", editor, 1)
        try await main(
          String(format: "%02d-%@-expanded", 11 + index, editor),
          "First \(editor) rule selected in its actual inline editor",
        )
        unsetenv("LENS_FIGMA_RULE_EDITOR")
      }

      let run = try XCTUnwrap(appState.captureRunLibrary.saveCapture(
        metadata: CaptureMetadata(
          name: "Checkout investigation",
          tags: ["checkout", "fixture"],
          environment: "Staging",
          deviceLabel: "Demo Mac",
        ),
        transactions: traffic.transactions,
        spaceId: appState.activeSpaceId,
        ruleSnapshot: CapturedRuleSet(
          rewriteRules: Self.rewrites,
          mapLocalRules: Self.mapLocal,
          breakpointRules: Self.breakpoints,
        ),
      ))
      appState.selectedSidebarSection = .sessions
      try await main("16-sessions-populated", "Saved capture in the Sessions library")
      appState.captureRunLibrary.openRun(run)
      try await main("17-sessions-snapshot", "Saved capture opened as the actual read-only snapshot table")
      appState.captureRunLibrary.closeRun()

      let collection = SavedRequestCollection(
        id: UUID(),
        spaceId: appState.activeSpaceId,
        name: "Checkout API",
        sortOrder: 0,
        createdAtTimeInterval: 0,
      )
      let headers = try JSONEncoder().encode([OrderedRequestHeader(name: "Accept", value: "application/json")])
      let savedRequests = [
        SavedRequest(
          id: UUID(),
          collectionId: collection.id,
          name: "List products",
          method: "GET",
          urlString: "https://api.example.com/v1/products",
          headersData: headers,
          bodyData: nil,
          sortOrder: 0,
          createdAtTimeInterval: 0,
        ),
        SavedRequest(
          id: UUID(),
          collectionId: collection.id,
          name: "Create checkout",
          method: "POST",
          urlString: "https://api.example.com/v1/checkout",
          headersData: headers,
          bodyData: Data(#"{"items":[{"product_id":"demo-001","quantity":2}]}"#.utf8),
          sortOrder: 1,
          createdAtTimeInterval: 1,
        ),
      ]
      try await database.write { db in
        try SavedRequestCollection.insert { collection }.execute(db)
        try SavedRequest.insert { savedRequests }.execute(db)
      }
      appState.selectedSidebarSection = .collections
      try await main("18-collections-populated", "Collection containing two saved synthetic requests")
      setenv("LENS_FIGMA_COLLECTION_DETAIL", "1", 1)
      try await main(
        "19-collections-request-detail",
        "First saved request selected through the production Collections navigation",
      )
      unsetenv("LENS_FIGMA_COLLECTION_DETAIL")

      _ = appState.createSpace(name: "Staging", colorHex: "#69926B")
      appState.selectedSidebarSection = .allTraffic
      appState.isManagingSpaces = true
      try await main("20-spaces-manager", "Manage Spaces surface with Default and Staging spaces")
      appState.isManagingSpaces = false
      appState.isEditingTheme = true
      try await main("21-space-theme", "Actual Space theme editor over the MainWindow canvas")
      appState.isEditingTheme = false

      for (index, tab) in SettingsTab.allCases.enumerated() {
        fixture.appState.appStore.send(.settings(.select(tab)))
        try await manifest.append(capture(
          fixture.inject(SettingsRootView()),
          named: String(format: "%02d-settings-%@", index + 22, tab.rawValue),
          scenario: "Settings > \(tab.title)",
          source: "Lens/Views/Settings/SettingsRootView.swift",
          size: NSSize(width: 840, height: 640),
          in: directory,
        ))
      }
      for (index, query) in ["certificate", "unmatched-setting"].enumerated() {
        setenv("LENS_FIGMA_SETTINGS_SEARCH", query, 1)
        try await manifest.append(capture(
          fixture.inject(SettingsRootView()),
          named: index == 0 ? "27-settings-search" : "28-settings-search-empty",
          scenario: "Actual Settings search results for \(query)",
          source: "Lens/Views/Settings/SettingsRootView.swift",
          size: NSSize(width: 840, height: 640),
          in: directory,
        ))
      }
      unsetenv("LENS_FIGMA_SETTINGS_SEARCH")

      appState.selectedSidebarSection = .allTraffic
      appState.appStore.send(.traffic(.selectionChanged(transactionIDs[0])))
      appState.appStore.send(.traffic(.dockResized(fraction: 0.6)))
      setenv("LENS_FIGMA_DETAIL_TAB", "request", 1)
      setenv("LENS_FIGMA_REQUEST_HEADERS", "1", 1)
      try await main("29-traffic-request-headers", "Request tab > Headers in the actual expanded bottom dock")
      unsetenv("LENS_FIGMA_REQUEST_HEADERS")
      setenv("LENS_FIGMA_DETAIL_TAB", "response", 1)
      try await main("30-traffic-response-body", "Response tab > Body with the production JSON viewer")
      setenv("LENS_FIGMA_DETAIL_TAB", "timeline", 1)
      try await main(
        "31-traffic-timeline",
        "Timeline tab with measured fixture request/response times and actual unavailable-phase states",
      )
      unsetenv("LENS_FIGMA_DETAIL_TAB")
      appState.dismissDetail()

      appState.isSavingCapture = true
      try await main("32-save-capture-sheet", "Actual Save Capture sheet over the Traffic workspace")
      appState.isSavingCapture = false
      appState.beginRecordingSetup()
      try await main("33-start-recording-sheet", "Actual Start Recording metadata sheet; no Start action submitted")
      appState.isSettingUpRecording = false
      setenv("LENS_FIGMA_EDIT_REPEAT", "1", 1)
      try await main(
        "34-edit-repeat-sheet",
        "Actual Edit & Repeat sheet opened from a synthetic traffic transaction; request not sent",
      )
      unsetenv("LENS_FIGMA_EDIT_REPEAT")

      try await coordinator.startProxy()
      appState.isProxyRunning = true
      appState.startRecording(CaptureMetadata(name: "Checkout recording", environment: "Staging"))
      for transaction in traffic.transactions {
        appState.captureRecorder.handle(.request(TrafficRow(transaction), requestBody: transaction.requestBody))
      }
      try await main(
        "35-recording-active",
        "Active CaptureRecorder with six synthetic requests; server is an in-process test double",
      )
      await appState.stopRecording()
      appState.selectedSidebarSection = .allTraffic

      let eventLoops = MultiThreadedEventLoopGroup(numberOfThreads: 1)
      let interceptionID = UUID()
      let engine = coordinator.breakpointEngine
      engine.isArmed = true
      let resolution = engine.publishInterception(
        interceptionId: interceptionID,
        transactionId: transactionIDs[1],
        phase: .request,
        rule: Self.breakpoints[0],
        method: "POST",
        url: "https://api.example.com/v1/checkout",
        headers: [("Content-Type", "application/json"), ("Accept", "application/json")],
        body: Data(#"{"product_id":"demo-001","quantity":2}"#.utf8),
        eventLoop: eventLoops.next(),
      )
      do {
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(engine.activeInterceptions.count, 1)
        appState.appStore.send(.traffic(.queue(.openRequested(orderedIds: [interceptionID]))))
        appState.appStore.send(.traffic(.selectionChanged(transactionIDs[1])))
        try await main(
          "36-breakpoint-paused-queue",
          "Real BreakpointEngine interception queue and request editor backed by an in-process NIO promise; no network traffic",
        )
      } catch {
        engine.resumeOriginal(interceptionId: interceptionID)
        _ = try? await resolution.get()
        try? await eventLoops.shutdownGracefully()
        throw error
      }
      engine.resumeOriginal(interceptionId: interceptionID)
      _ = try await resolution.get()
      try await eventLoops.shutdownGracefully()
      appState.appStore.send(.traffic(.queue(.dismissed)))
      appState.dismissDetail()
      appState.isProxyRunning = false
      try await coordinator.stopProxy()

      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      try encoder.encode(manifest).write(to: directory.appendingPathComponent("manifest.json"))
    }
  }

  @MainActor
  private func seedTraffic(_ traffic: TrafficStore) async throws -> [UUID] {
    let fixtures: [(String, String, Int, String)] = [
      (
        "GET",
        "https://api.example.com/v1/products",
        200,
        #"{"products":[{"id":"demo-001","name":"Notebook","price":12.5}],"total":1}"#,
      ),
      ("POST", "https://api.example.com/v1/checkout", 201, #"{"checkout_id":"demo-checkout","status":"created"}"#),
      ("GET", "https://api.example.com/v1/profile", 200, #"{"name":"Demo developer","role":"engineer"}"#),
      ("GET", "https://cdn.example.com/assets/app-config.json", 304, ""),
      ("POST", "https://api.example.com/v1/payments", 500, #"{"error":"upstream_unavailable","retryable":true}"#),
      ("GET", "https://api.example.com/v1/cart", 200, #"{"items":[],"total":0}"#),
    ]
    var ids = [UUID]()
    for (method, urlString, code, body) in fixtures {
      let id = UUID()
      let url = try XCTUnwrap(URL(string: urlString))
      ids.append(id)
      traffic.recordNewRequest(
        id: id,
        method: method,
        url: url,
        host: url.host ?? "api.example.com",
        headers: [("Accept", "application/json"), ("User-Agent", "Lens-Demo/1.0")],
        body: method == "POST" ? Data(#"{"product_id":"demo-001"}"#.utf8) : nil,
        isHTTPS: true,
        requestSentTime: Date(),
        clientAddress: "127.0.0.1",
      )
      await Task.yield()
      traffic.recordResponse(
        transactionId: id,
        statusCode: code,
        statusMessage: code < 400 ? "OK" : "Internal Server Error",
        headers: [("Content-Type", "application/json"), ("Cache-Control", "no-store")],
        body: Data(body.utf8),
        firstByteTime: Date(),
      )
      await Task.yield()
    }
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(traffic.transactions.count, fixtures.count)
    return ids
  }

  @MainActor
  private func capture(
    _ view: some View,
    named name: String,
    scenario: String,
    source: String,
    size: NSSize,
    in directory: URL,
  ) async throws -> WorkspaceCaptureEntry {
    let isSettings = source == "Lens/Views/Settings/SettingsRootView.swift"
    let hosting = NSHostingView(rootView: view)
    hosting.sizingOptions = []
    if !isSettings {
      hosting.safeAreaRegions = []
    }
    hosting.frame = NSRect(origin: .zero, size: size)
    var styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
    if !isSettings {
      styleMask.insert(.fullSizeContentView)
    }
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: styleMask,
      backing: .buffered,
      defer: false,
    )
    window.title = isSettings ? "Settings" : "Lens"
    if !isSettings {
      window.titleVisibility = .hidden
      window.titlebarAppearsTransparent = true
      window.setFrame(NSRect(origin: window.frame.origin, size: size), display: false)
    }
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .aqua)
    window.contentView = hosting
    if !isSettings {
      window.setFrame(NSRect(origin: window.frame.origin, size: size), display: false)
    } else {
      window.setContentSize(size)
    }
    window.center()
    NSApp.setActivationPolicy(.regular)
    NSApp.activate()
    NSRunningApplication.current.activate(options: .activateAllWindows)
    window.makeKeyAndOrderFront(nil)
    defer {
      if let sheet = window.attachedSheet {
        window.endSheet(sheet)
        sheet.orderOut(nil)
      }
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    try await Task.sleep(for: .milliseconds(1000))
    if !isSettings {
      window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
    } else {
      window.setContentSize(size)
    }
    NSApp.activate()
    NSRunningApplication.current.activate(options: .activateAllWindows)
    if let sheet = window.attachedSheet {
      sheet.makeKeyAndOrderFront(nil)
    } else {
      window.makeKeyAndOrderFront(nil)
    }
    try await Task.sleep(for: .milliseconds(200))
    window.displayIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    let filename = name + ".png"
    let pixelSize = try await FigmaWindowCapture.capture(
      window: window,
      to: directory.appendingPathComponent(filename),
    )
    return WorkspaceCaptureEntry(
      filename: filename,
      scenario: scenario,
      source: source,
      viewportWidth: Double(size.width),
      viewportHeight: Double(size.height),
      windowNumber: window.windowNumber,
      applicationActive: NSApp.isActive,
      captureWindowKey: window.isKeyWindow || window.attachedSheet?.isKeyWindow == true,
      windowWidth: Double(window.frame.width),
      windowHeight: Double(window.frame.height),
      imageWidth: Int(pixelSize.width),
      imageHeight: Int(pixelSize.height),
      attachedSheetRect: window.attachedSheet.map { sheet in
        [
          "x": Double(sheet.frame.minX - window.frame.minX),
          "y": Double(sheet.frame.minY - window.frame.minY),
          "width": Double(sheet.frame.width),
          "height": Double(sheet.frame.height),
        ]
      },
      context: "Production SwiftUI/AppKit captured by ScreenCaptureKit from this process's verified own window, including native child sheets and WindowServer materials; no shadow or cursor. Isolated temporary database, synthetic records, authenticated fixture, Pro entitlement; no proxy listener or live account operations. No bitmap or manual-compositing fallback.",
    )
  }

  private static let breakpoints: [BreakpointRule] = [
    BreakpointRule(name: "Inspect checkout", matchPattern: "*api.example.com/v1/checkout*", matchMethod: "POST"),
    BreakpointRule(
      name: "Inspect payment response",
      matchPattern: "*api.example.com/v1/payments*",
      interceptRequest: false,
      interceptResponse: true,
    ),
    BreakpointRule(isEnabled: false, name: "Pause profile requests", matchPattern: "*api.example.com/v1/profile*"),
  ]

  private static let mapLocal: [MapLocalRule] = [
    MapLocalRule(
      name: "Product fixture",
      matchPattern: "*api.example.com/v1/products*",
      matchMethod: "GET",
      responseSource: .inlineBody,
      responseBody: "{\n  \"products\": [],\n  \"total\": 0\n}",
      responseContentType: "application/json",
      statusCode: 200,
    ),
    MapLocalRule(
      name: "Offline checkout fixture",
      matchPattern: "*api.example.com/v1/checkout*",
      responseSource: .localFile,
      localPath: "/Fixtures/checkout.json",
      statusCode: 200,
    ),
  ]

  private static let rewrites: [RewriteRule] = [
    RewriteRule(
      name: "Force maintenance response",
      matchPattern: "*api.example.com/v1/payments*",
      actions: [RewriteAction(type: .setStatusCode, phase: .response, statusCode: 503)],
    ),
    RewriteRule(
      name: "Add staging header",
      matchPattern: "*api.example.com/*",
      actions: [RewriteAction(type: .addHeader, phase: .request, headerName: "X-Environment", headerValue: "staging")],
    ),
  ]
}

@MainActor
private struct WorkspaceCaptureEnvironment {
  let appState: AppState
  let auth: AuthSessionStore
  let account: AccountStore
  let defaults: UserDefaults
  let sync: PersonalSyncManager
  let sharing: SpaceSharingManager
  let theme: ThemeManager = .init()

  func inject(_ view: some View) -> some View {
    view
      .environment(appState)
      .environment(auth)
      .environment(account)
      .environment(sync)
      .environment(sharing)
      .environment(theme)
      .environment(\.lensThemePalette, theme.palette)
      .tint(theme.accentColor)
      .environment(appState.networkMonitor)
      .environment(appState.coordinator.trafficStore)
      .environment(appState.coordinator.breakpointEngine)
      .environment(appState.coordinator.mapLocalEngine)
      .environment(appState.coordinator.rewriteEngine)
      .environment(\.colorScheme, .light)
      .defaultAppStorage(defaults)
  }
}

private struct WorkspaceCaptureEntry: Encodable {
  let filename: String
  let scenario: String
  let source: String
  let viewportWidth: Double
  let viewportHeight: Double
  let windowNumber: Int
  let applicationActive: Bool
  let captureWindowKey: Bool
  let windowWidth: Double
  let windowHeight: Double
  let imageWidth: Int
  let imageHeight: Int
  let attachedSheetRect: [String: Double]?
  let context: String
}

private nonisolated struct WorkspaceCaptureOwnershipStore: SystemProxyOwnershipStoring {
  func load() throws -> SystemProxyOwnershipRecord? {
    nil
  }

  func save(_: SystemProxyOwnershipRecord) throws {
  }

  func clear() throws {
  }
}

@MainActor
private final class WorkspaceCaptureServer: ProxyServerControlling {
  let boundEndpoint: ProxyEndpoint? = ProxyEndpoint(host: "127.0.0.1", port: 9090)
  let certificateStore: CertificateStore? = nil
  let certificateAuthority: CertificateAuthority? = nil
  let certificateExporter: CertificateExporter? = nil

  func start() async throws {
  }

  func stop() async throws {
  }
}
#endif
