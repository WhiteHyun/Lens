import CloudKit
import CommandBarFeature
import ComposableArchitecture
import Dependencies
import FeatureTourUI
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import LensSync
import Logging
import ProxyEngine
import RulesClient
import SpaceAccessClient
import Sparkle
import SQLiteData
import SwiftUI
import ThemeUI
import TrafficFeature
import TransactionDetailUI
import WorkspaceStoreClient

@main
struct LensApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @Environment(\.openWindow) private var openWindow

  private let updater: SPUUpdater

  @State private var appState: AppState
  @State private var authSessionStore: AuthSessionStore
  @State private var personalSyncManager: PersonalSyncManager
  @State private var spaceSharingManager: SpaceSharingManager
  @State private var themeManager: ThemeManager
  @FocusedValue(\.isWorkspaceSidebarCollapsed) private var isSidebarCollapsed
  @State private var offlineRestoreRetryCoordinator: OfflineRestoreRetryCoordinator = .init()
  @State private var requestWindowPresenter: RequestWindowPresenter = .init()

  fileprivate static var isIsolatedTesting: Bool {
    #if DEBUG
    ProcessInfo.processInfo.environment["LENS_FIGMA_CAPTURE"] == "1"
      || ProcessInfo.processInfo.environment["LENS_TEST_ISOLATION"] == "1"
    #else
    false
    #endif
  }

  private static var startsUpdater: Bool {
    #if DEBUG
    ProcessInfo.processInfo.environment["LENS_SPARKLE"] == "1" && !isIsolatedTesting
    #else
    true
    #endif
  }

  private static var isUITesting: Bool {
    #if DEBUG
    ProcessInfo.processInfo.environment["LENS_UI_TESTING"] == "1" && isIsolatedTesting
    #else
    false
    #endif
  }

  init() {
    #if DEBUG
    if Self.isIsolatedTesting {
      precondition(
        ["com.whitehyun.Lens.FigmaCapture", "com.whitehyun.Lens.IntroQA"].contains(Bundle.main.bundleIdentifier),
        "Isolated tests require a dedicated FigmaCapture or IntroQA bundle identifier",
      )
    }
    #endif
    updater = SPUUpdater(
      hostBundle: .main,
      applicationBundle: .main,
      userDriver: UpdateCenter.shared,
      delegate: UpdateCenter.shared,
    )
    _themeManager = State(initialValue: ThemeManager())
    LoggingSystem.bootstrap { label in
      var handler = StreamLogHandler.standardError(label: label)
      handler.logLevel = .debug
      return handler
    }
    #if DEBUG
    if Self.isIsolatedTesting {
      let database: any DatabaseWriter
      do {
        database = try LensDatabase.makeTemporary()
      } catch {
        fatalError("Isolated test database initialization failed: \(error)")
      }
      let testUser = UUID()
      let session = AuthSession(
        accessToken: testUser.uuidString,
        refreshToken: "ui-test",
        identity: AuthIdentity(userID: testUser, sessionID: UUID()),
        expiresAt: Date().addingTimeInterval(3600),
      )
      let persistedSession: PersistedAuthSession? = ProcessInfo.processInfo.environment["LENS_UI_TEST_SIGNED_OUT"] == "1"
        ? nil
        : PersistedAuthSession(
          refreshToken: session.refreshToken,
          userID: session.identity.userID,
          sessionID: session.identity.sessionID,
          lastValidatedAt: Date(),
        )
      prepareDependencies {
        $0.defaultDatabase = database
        $0.spaceAccess = .personal
        $0.authAPIClient = Self.isUITesting
          ? AuthAPIClient(
            requestEmailOTP: { _ in },
            verifyEmailOTP: { _, _ in session },
            refreshSession: { _ in session },
            signOutCurrentSession: { _ in },
          )
          : .unavailable
        $0.authCredentialStore = Self.isUITesting
          ? AuthCredentialStoreClient(load: { persistedSession }, save: { _ in }, delete: {
          })
          : .unavailable
        $0.authAccountCache = .noop
        $0.googleSignInClient = .unavailable
      }
      let syncManager = PersonalSyncManager(accountStatusProvider: { .noAccount })
      _personalSyncManager = State(initialValue: syncManager)
      let sharingManager = SpaceSharingManager(database: database, syncManager: syncManager)
      _spaceSharingManager = State(initialValue: sharingManager)
      var isolatedSpaceAccess = SpaceAccessClient.personal
      isolatedSpaceAccess.personalSpaceCreated = { sharingManager.registerPersonalSpace($0) }
      prepareDependencies { $0.spaceAccess = isolatedSpaceAccess }
      let isolatedAuthSessionStore = AuthSessionStore()
      _authSessionStore = State(initialValue: isolatedAuthSessionStore)
      let isolatedAppState = AppState(
        persistence: PersistenceManager(database: database),
        spaceAccess: isolatedSpaceAccess,
        accountStore: AccountStore(
          client: .preview,
          accountID: Self.isUITesting ? session.identity.userID : nil,
        ),
        canStartProxy: { false },
        systemProxyManager: SystemProxyManager(initialHelperStatus: .notInstalled),
      )
      isolatedAppState.authSessionStore = isolatedAuthSessionStore
      isolatedAppState.personalSyncManager = syncManager
      isolatedAppState.spaceSharingManager = sharingManager
      _appState = State(initialValue: isolatedAppState)
      if Self.isUITesting, ProcessInfo.processInfo.environment["LENS_RULE_FILTER_QA"] == "1" {
        let includesTunnel = ProcessInfo.processInfo.environment["LENS_RULE_FILTER_QA_TUNNEL"] == "1"
        Task {
          await RuleFilterQAFixture.seed(isolatedAppState.coordinator.trafficStore, includesTunnel: includesTunnel)
        }
      }
      if Self.isUITesting {
        BreakpointQueueQAFixture.holdIfRequested(in: isolatedAppState)
      }
      return
    }
    #endif
    let personalSyncManager = PersonalSyncManager()
    let bootstrap: PersistenceBootstrapResult
    do {
      bootstrap = try PersistenceBootstrap.start(
        persistentStore: { try LensDatabase.make() },
        temporaryStore: { try LensDatabase.makeTemporary() },
      )
    } catch {
      fatalError("Temporary SQLite database initialization failed: \(error)")
    }
    let sqliteDatabase = bootstrap.database
    let persistenceHealth = PersistenceHealth(mode: bootstrap.mode)
    let didBootstrapPersistentDatabase = bootstrap.mode == .persistent
    let syncBootstrapError: String? =
      if case let .safeMode(reason) = bootstrap.mode {
        reason
      } else {
        nil
      }
    prepareDependencies { $0.defaultDatabase = sqliteDatabase }
    if
      didBootstrapPersistentDatabase,
      PersonalSyncEngine.currentProcessCanAccessContainer {
      do {
        let engine = try PersonalSyncEngine.make(database: sqliteDatabase, delegate: personalSyncManager)
        prepareDependencies { $0.defaultSyncEngine = engine }
        personalSyncManager.attach(
          syncEngine: engine,
          database: sqliteDatabase,
          reseedLocalData: { engine in
            try await PersonalSyncEngine.resetAccountMetadataAndReseed(
              database: sqliteDatabase,
              syncEngine: engine,
            )
          },
        )
      } catch {
        personalSyncManager.attach(
          syncEngine: nil,
          database: sqliteDatabase,
          bootstrapError: error,
        )
      }
    } else if didBootstrapPersistentDatabase {
      personalSyncManager.attach(
        syncEngine: nil,
        database: sqliteDatabase,
        bootstrapError: PersonalSyncConfigurationError.missingCloudKitEntitlement,
      )
    } else {
      personalSyncManager.attach(
        syncEngine: nil,
        database: sqliteDatabase,
        bootstrapError: syncBootstrapError.map(StoreUnavailable.init(message:)),
      )
    }
    _personalSyncManager = State(initialValue: personalSyncManager)
    let sharingRoute = SpaceSharingRoute()
    let spaceSharingManager = SpaceSharingManager(
      client: SpaceSharingClient.live(database: sqliteDatabase, syncManager: personalSyncManager)
        .routed(through: sharingRoute),
      presentation: .live(presenter: CloudSharingPresenter()),
    )
    _spaceSharingManager = State(initialValue: spaceSharingManager)
    let spaceAccessClient = SpaceAccessClient(
      manager: spaceSharingManager,
      syncManager: personalSyncManager,
    )
    prepareDependencies { $0.spaceAccess = spaceAccessClient }
    let persistence = PersistenceManager(database: sqliteDatabase)
    prepareDependencies {
      $0[WorkspaceStoreClient.self] = .routed(database: sqliteDatabase, route: persistence.route)
    }
    persistence.ensureDefaultSpace()
    persistence.prepareRuleOrder()
    let config = persistence.loadConfiguration()
    let spaces = persistence.loadSpaces()
    let resolvedSpaces = spaces.isEmpty ? [.makeDefault()] : spaces
    let storedActiveId = persistence.loadActiveSpaceId()
    let activeSpaceId = resolvedSpaces.contains { $0.id == storedActiveId } ? storedActiveId : Space.defaultID
    let rules = persistence.loadBreakpointRules(forSpace: activeSpaceId)
    let mapLocalRules = persistence.loadMapLocalRules(forSpace: activeSpaceId)
    let rewriteRules = persistence.loadRewriteRules(forSpace: activeSpaceId)
    let mutedHosts = persistence.loadMutedHosts(forSpace: activeSpaceId)

    let accountCacheCoordinator = AuthAccountCacheCoordinator()
    let authSessionStore = withDependencies {
      $0.authAccountCache = accountCacheCoordinator.client
    } operation: {
      AuthSessionStore()
    }
    let authorization = LensAuthorizationClient(
      accessToken: {
        try await authSessionStore.accessToken()
      },
      refreshAfterUnauthorized: { rejectedToken in
        try await authSessionStore.refreshAfterUnauthorized(rejectedAccessToken: rejectedToken)
      },
    )
    let accountStore = AccountStore(client: .live(authorization: authorization))
    accountCacheCoordinator.attach(accountStore)

    let appState = AppState(
      configuration: config,
      breakpointRules: rules,
      mapLocalRules: mapLocalRules,
      rewriteRules: rewriteRules,
      mutedHosts: mutedHosts,
      spaces: resolvedSpaces,
      activeSpaceId: activeSpaceId,
      persistence: persistence,
      persistenceHealth: persistenceHealth,
      spaceAccess: spaceAccessClient,
      accountStore: accountStore,
    )
    appState.authSessionStore = authSessionStore
    appState.personalSyncManager = personalSyncManager
    appState.spaceSharingManager = spaceSharingManager
    appState.sharingRoute = sharingRoute
    _appState = State(initialValue: appState)
    if Self.startsUpdater {
      UpdateCenter.shared.start(updater, appState: appState)
    }
    _authSessionStore = State(initialValue: authSessionStore)
    if !Self.isIsolatedTesting, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
      appState.beginCoreActivation()
      BreakpointDockIcon.shared.start(appState)
      AppTelemetry.start()
    }
  }

  private var sidebarToggleTitle: LocalizedStringKey {
    isSidebarCollapsed == true ? "Show Sidebar" : "Hide Sidebar"
  }

  var body: some Scene {
    WindowGroup(id: "lens-main") {
      rootView
        .frame(minWidth: MainWindow.minimumWindowWidth(for: appState), minHeight: 500)
        .environment(authSessionStore)
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .onOpenURL { urlOpened($0) }
        .onChange(of: appState.networkMonitor.pathAvailability) { _, current in
          guard
            offlineRestoreRetryCoordinator.pathDidChange(
              to: current,
              authState: authSessionStore.state,
            )
          else { return }
          Task { await authSessionStore.retryRestore() }
        }
        .onChange(of: authSessionStore.state, initial: true) { _, current in
          appState.teamAccountChanged(current)
        }
        .onChange(of: authSessionStore.state) { _, current in
          guard
            offlineRestoreRetryCoordinator.authStateDidChange(
              to: current,
              pathAvailability: appState.networkMonitor.pathAvailability,
            )
          else { return }
          Task { await authSessionStore.retryRestore() }
        }
    }
    .defaultLaunchBehavior(.presented)
    .onChange(of: appDelegate.startedWithoutMainWindow) {
      openWindow(id: "lens-main")
    }
    .defaultSize(width: 1100, height: 720)
    .windowStyle(.hiddenTitleBar)
    .commands {
      CommandGroup(replacing: .newItem) {
      }

      TrafficFileCommands(appState: appState)
      PageCommands(appState: appState)
      RequestCommands(appState: appState)
      CaptureCommands(appState: appState)

      CommandGroup(after: .appInfo) {
        CheckForUpdatesButton(updater: updater)
      }

      CommandGroup(after: .help) {
        Button("Send Feedback…") {
          openWindow(id: "lens-feedback")
        }
        Divider()
        Button("What's New in Lens") {
          if !appState.whatsNewMenuItemSelected() {
            openWindow(id: "lens-main")
          }
        }
        .disabled(WhatsNewLaunch.latestRelease == nil)
        Button("Explore Lens Features") {
          openWindow(id: "lens-feature-tour")
        }
        Button("Replay Welcome Intro") {
          NotificationCenter.default.post(name: .replayWelcomeIntro, object: nil)
        }
        Divider()
        Button("Open Source Licenses") {
          openThirdPartyNotices()
        }
      }

      CommandGroup(replacing: .sidebar) {
        Button(sidebarToggleTitle) {
          NotificationCenter.default.post(name: .toggleWorkspaceSidebar, object: nil)
        }
        .keyboardShortcut("s", modifiers: [.command, .control])
        .disabled(isSidebarCollapsed == nil)
      }

      CommandGroup(after: .toolbar) {
        Button("Enter Full Screen") {
          NSApp.keyWindow?.toggleFullScreen(nil)
        }
        .keyboardShortcut("f", modifiers: [.command, .control])
      }
    }

    Window("Live Traffic Analysis", id: "lens-traffic-analysis") {
      TrafficAnalysisView(store: appState.trafficMirror)
    }
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
    .windowStyle(.hiddenTitleBar)
    .windowResizability(.contentSize)
    .defaultPosition(.center)

    Window("Send Feedback", id: "lens-feedback") {
      FeedbackView()
    }
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
    .windowStyle(.hiddenTitleBar)
    .windowResizability(.contentSize)
    .defaultPosition(.center)

    Window("Explore Lens Features", id: "lens-feature-tour") {
      FeatureTourWindow()
        .modifier(WindowTheme(themeManager: themeManager, appliesTint: false))
    }
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
    .windowStyle(.hiddenTitleBar)
    .windowResizability(.contentSize)
    .defaultPosition(.center)

    Settings {
      SettingsRootView()
        .environment(appState)
        .environment(authSessionStore)
        .environment(appState.trafficMirror)
        .environment(appState.breakpointMirror)
        .environment(\.coreClient, appState.core)
        .environment(\.recordFeatureUse, AppTelemetry.record)
        .environment(\.trafficBodyLoader, appState.trafficBodyLoader)
        .environment(appState.accountStore)
        .environment(appState.networkMonitor)
        .environment(personalSyncManager)
        .environment(spaceSharingManager)
        .modifier(WindowTheme(themeManager: themeManager))
    }
    .windowResizability(.contentMinSize)
    .defaultSize(width: 840, height: 640)
  }

  @ViewBuilder
  private var rootView: some View {
    #if DEBUG
    if Self.isIsolatedTesting, !Self.isUITesting {
      EmptyView()
    } else if ProcessInfo.processInfo.environment["LENS_MAP_LOCAL_EDITOR_DEMO"] == "1" {
      MapLocalEditorDemoView()
    } else if ProcessInfo.processInfo.environment["LENS_LIST_SPIKE"] != nil {
      TrafficListPerfSpikeView()
    } else {
      mainWindow
    }
    #else
    mainWindow
    #endif
  }

  private func withAppEnvironment(_ view: some View) -> some View {
    AppEnvironment(
      appState: appState,
      personalSyncManager: personalSyncManager,
      spaceSharingManager: spaceSharingManager,
      themeManager: themeManager,
    ) { view }
  }

  private func connectRequestWindow() {
    let presenter = requestWindowPresenter
    let personalSyncManager = personalSyncManager
    let spaceSharingManager = spaceSharingManager
    let themeManager = themeManager
    appState.requestWindow = (
      show: { [weak appState] in
        guard let appState, appState.hasOpenRequest else { return }
        if let mainWindow = appState.mainWindow, mainWindow.alphaValue == 0 {
          return
        }
        presenter.present(
          content: {
            AppEnvironment(
              appState: appState,
              personalSyncManager: personalSyncManager,
              spaceSharingManager: spaceSharingManager,
              themeManager: themeManager,
            ) { RequestWindowContent() }
          },
          beside: appState.mainWindow,
          from: presenter.clickLocation(),
          onRequestClose: { [weak appState] in
            guard let appState, appState.hasOpenRequest else {
              presenter.dismiss()
              return
            }
            appState.requestWindowCloseRequested()
          },
        )
      },
      close: { presenter.dismiss() },
    )
    appState.openMainWindow = { [openWindow] in openWindow(id: "lens-main") }
  }

  private func openThirdPartyNotices() {
    guard let notices = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "txt") else { return }
    let copy = URL.temporaryDirectory.appending(path: "Lens Open Source Licenses.txt")
    guard (try? Data(contentsOf: notices).write(to: copy)) != nil else { return }
    NSWorkspace.shared.open(copy)
  }

  private func urlOpened(_ url: URL) {
    switch OpenedURL(url) {
    case let .harFile(file): appState.openHARFiles([file])
    case .otherFile: break
    case let .teamInvite(invite): appState.pendingTeamInvite = invite
    case let .authorizationCallback(callback): authSessionStore.receiveAuthorizationCallback(callback)
    }
  }

  private var mainWindow: some View {
    withAppEnvironment(MainWindow())
      .task { connectRequestWindow() }
      .task { [appState, themeManager, spaceSharingManager] in
        async let authRestore: Void = authSessionStore.restore()
        appDelegate.systemProxyManager = appState.systemProxyManager
        appDelegate.appState = appState
        appDelegate.themeManager = themeManager
        appDelegate.installCloudShareAcceptanceHandler { [weak spaceSharingManager] metadata in
          await spaceSharingManager?.cloudKitShareAccepted(metadata)
        }
        appState.networkMonitor.start()
        themeManager.applyAppearance()
        #if DEBUG
        let skipThemeRestore = ProcessInfo.processInfo.environment["LENS_THEME_DEMO"] != nil
        #else
        let skipThemeRestore = false
        #endif
        themeManager.selectSpace(
          appState.activeSpaceId,
          snapshot: skipThemeRestore ? nil : appState.theme(for: appState.activeSpaceId),
          persist: appState.storeTheme,
        )
        var themeSyncBaseline: ThemeManager.SpaceThemeSnapshot?
        personalSyncManager.configureCallbacks(
          onWillSynchronize: { [weak appState, weak themeManager] in
            guard let appState, let themeManager else { return }
            themeManager.selectSpace(
              appState.activeSpaceId,
              snapshot: appState.theme(for: appState.activeSpaceId),
              persist: appState.storeTheme,
            )
            themeManager.persistSpaceTheme(using: appState.storeTheme)
            themeSyncBaseline = themeManager.spaceSnapshot
            appState.prepareWorkspaceForSync()
          },
          onDidSynchronize: { [weak appState, weak themeManager, weak spaceSharingManager] in
            guard let appState, let themeManager else { return }
            let hasPendingLocalChanges = themeManager.spaceSnapshot.map {
              themeManager.hasPendingSpaceThemeChanges(comparedTo: appState.theme(for: $0.spaceID))
            } ?? false
            appState.reloadWorkspaceAfterSync()
            themeManager.reconcileSpaceThemeAfterSync(
              appState.activeSpaceId,
              snapshot: appState.theme(for: appState.activeSpaceId),
              baseline: themeSyncBaseline,
              hasPendingLocalChanges: hasPendingLocalChanges,
              canPersist: appState.canEditTheme(for: appState.activeSpaceId),
              persist: appState.storeTheme,
            )
            themeSyncBaseline = nil
            Task { @MainActor [weak appState, weak themeManager, weak spaceSharingManager] in
              guard let appState, let spaceSharingManager else { return }
              let didFallBack = await Self.reconcileSpaceAccessAfterSync(
                appState: appState,
                sharingManager: spaceSharingManager,
              )
              guard let themeManager else { return }
              if didFallBack {
                themeManager.selectSpace(
                  appState.activeSpaceId,
                  snapshot: appState.theme(for: appState.activeSpaceId),
                  persist: appState.storeTheme,
                )
              }
            }
          },
        )
        await appState.coreActivationSettledForSync()
        _ = await personalSyncManager.refreshAccountStatus()
        await spaceSharingManager.refreshAllAccess()
        await personalSyncManager.prepare()
        await spaceSharingManager.task()
        appState.fallBackFromUnavailableActiveSpace()

        let remoteChangeWatch = RemoteChangeWatch(
          interval: { [weak appState, weak spaceSharingManager] in
            guard
              let appState,
              let spaceSharingManager,
              spaceSharingManager.access(for: appState.activeSpaceId).isShared
            else { return nil }
            return NSApplication.shared.isActive ? RemoteChangeWatch.frontInterval : RemoteChangeWatch.backInterval
          },
          fetch: { [weak personalSyncManager] in
            await personalSyncManager?.fetchRemoteChanges()
          },
        )
        appDelegate.remoteChangeWatch = remoteChangeWatch
        remoteChangeWatch.restart(fetchingNow: false)

        appState.captureRunLibrary.purgeExpiredArchives()

        let port = appState.proxyConfiguration.port
        #if DEBUG
        let skipOrphanCheck = Self.isIsolatedTesting || ProcessInfo.processInfo.environment["LENS_SKIP_ORPHAN_CHECK"] != nil
        #else
        let skipOrphanCheck = false
        #endif
        if !skipOrphanCheck {
          _ = await appState.systemProxyManager.checkAndCleanOrphanedProxy(expectedPort: port)
        }

        await appState.captureRunLibrary.purgeEarlierDeletions()

        _ = await authRestore
      }
  }

  @MainActor
  static func reconcileSpaceAccessAfterSync(
    appState: AppState,
    sharingManager: SpaceSharingManager,
  ) async -> Bool {
    await sharingManager.reconcileAfterSync()
    return appState.fallBackFromUnavailableActiveSpace()
  }
}

@MainActor
private final class AuthAccountCacheCoordinator {
  private weak var accountStore: AccountStore?

  var client: AuthAccountCacheClient {
    AuthAccountCacheClient(
      clear: { [self] accountID in
        accountStore?.clearAccount(accountID)
      },
      refresh: { [self] accountID in
        await accountStore?.bootstrapAccount(for: accountID)
      },
      bindOffline: { [self] accountID in
        accountStore?.enterOfflineLocal(for: accountID)
      },
    )
  }

  func attach(_ accountStore: AccountStore) {
    self.accountStore = accountStore
  }
}

@MainActor
final class DeferredAsyncEventQueue<Event> {
  private var pendingEvents: [Event] = []
  private var handler: ((Event) async -> Void)?
  private var drainTask: Task<Void, Never>?

  func enqueue(_ event: Event) {
    pendingEvents.append(event)
    startDrainingIfNeeded()
  }

  func installHandler(_ handler: @escaping (Event) async -> Void) {
    self.handler = handler
    startDrainingIfNeeded()
  }

  func waitUntilIdle() async {
    while let drainTask {
      await drainTask.value
    }
  }

  private func startDrainingIfNeeded() {
    guard drainTask == nil, handler != nil, !pendingEvents.isEmpty else { return }
    drainTask = Task { @MainActor [weak self] in
      guard let self else { return }
      while let handler, !pendingEvents.isEmpty {
        await handler(pendingEvents.removeFirst())
      }
      drainTask = nil
      startDrainingIfNeeded()
    }
  }
}

@MainActor
@Observable
final class AppDelegate: NSObject, NSApplicationDelegate {
  // macOS: after a crash or a restart it can bring Lens back without a main window.
  private(set) var startedWithoutMainWindow = false
  var systemProxyManager: SystemProxyManager?
  var appState: AppState?
  var themeManager: ThemeManager?
  var remoteChangeWatch: RemoteChangeWatch?
  @ObservationIgnored var currentAppleEvent: () -> NSAppleEventDescriptor? = {
    NSAppleEventManager.shared().currentAppleEvent
  }

  @ObservationIgnored var replyToLogout: (_ quits: Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }
  private let wheelScroller: MouseWheelScroller = .init()
  private let shareAcceptanceQueue = DeferredAsyncEventQueue<CKShare.Metadata>()

  func application(
    _: NSApplication,
    userDidAcceptCloudKitShareWith metadata: CKShare.Metadata,
  ) {
    shareAcceptanceQueue.enqueue(metadata)
  }

  func installCloudShareAcceptanceHandler(
    _ handler: @escaping (CKShare.Metadata) async -> Void
  ) {
    shareAcceptanceQueue.installHandler(handler)
  }

  func applicationDidFinishLaunching(_: Notification) {
    wheelScroller.install()
    startedWithoutMainWindow = Self.isMainWindowMissing(from: NSApp.windows)
  }

  static func isMainWindowMissing(from windows: [NSWindow]) -> Bool {
    !windows.contains { $0.identifier?.rawValue.hasPrefix("lens-main") == true }
  }

  nonisolated func applicationDidBecomeActive(_: Notification) {
    MainActor.assumeIsolated {
      remoteChangeWatch?.restart(fetchingNow: true)
    }
  }

  nonisolated func applicationDidResignActive(_: Notification) {
    MainActor.assumeIsolated {
      wheelScroller.cancel()
      remoteChangeWatch?.restart(fetchingNow: false)
    }
  }

  func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
    guard let appState, !appState.discardTabsOnQuit, !LensApp.isIsolatedTesting else { return .terminateNow }
    let endsSession = currentAppleEvent()?.endsSession == true
    let reply = appState.quitRequested(answerLogout: endsSession ? replyToLogout : nil)
    if reply != .terminateNow {
      appState.activate()
    }
    return reply
  }

  nonisolated func applicationWillTerminate(_: Notification) {
    MainActor.assumeIsolated {
      wheelScroller.remove()
      guard !LensApp.isIsolatedTesting else { return }
      if let appState, let themeManager {
        themeManager.persistSpaceTheme(using: appState.storeTheme)
        appState.flushActiveSpaceRuntime()
      }
      appState?.cancelRequestsBeforeQuitting()
      appState?.mcp.deactivate()
      guard let manager = systemProxyManager, manager.shouldAttemptCleanup else { return }
      _ = manager.disableSystemProxyBlocking()
    }
  }
}

private struct TrafficFileCommands: Commands {
  @Environment(\.openWindow) private var openWindow
  let appState: AppState
  @FocusedValue(\.newCollectionFromSelection) private var newCollectionFromSelection
  @FocusedValue(\.trafficCommands) private var trafficCommands
  @FocusedValue(\.isWorkspaceSidebarCollapsed) private var isSidebarCollapsed

  var body: some Commands {
    CommandGroup(before: .windowList) {
      if let trafficCommands {
        Button("Floating Traffic") { trafficCommands.showFloatingTraffic() }
      }
    }

    CommandGroup(after: .newItem) {
      Button("New Request") {
        appState.newRequestButtonTapped()
      }
      .keyboardShortcut("t", modifiers: .command)

      Button("New Rule") {
        appState.newRuleMenuItemSelected()
      }
      .keyboardShortcut("n", modifiers: [.command, .shift])
      .disabled(!appState.canMakeNewItems)

      Button("New Collection") {
        appState.newCollectionMenuItemSelected()
      }
      .disabled(!appState.canMakeNewItems)

      Divider()

      Button("Command Bar…") {
        if !appState.toggleCommandBar() {
          openWindow(id: "lens-main")
        }
      }
      .keyboardShortcut("l", modifiers: .command)

      Button("New Collection from Selection") {
        newCollectionFromSelection?.callAsFunction()
      }
      .keyboardShortcut("n", modifiers: [.command, .control])
      .disabled(newCollectionFromSelection == nil)

      Button(appState.clearTrafficTitle) {
        appState.clearTrafficMenuItemSelected()
      }
      .keyboardShortcut("k", modifiers: .command)
      .disabled(isSidebarCollapsed == nil || !appState.canClearTrafficPage)

      if let trafficCommands {
        Button("Add Traffic Marker") { trafficCommands.addMarker() }
          .keyboardShortcut("m", modifiers: [.control, .option])
      }

      Divider()

      Button("Lens Chat") {
        appState.chatButtonTapped()
      }
      .keyboardShortcut("j", modifiers: .command)
      .disabled(isSidebarCollapsed == nil)

      Button("New Chat") {
        appState.newChatMenuItemSelected()
      }
      .keyboardShortcut("j", modifiers: [.command, .shift])
      .disabled(isSidebarCollapsed == nil || appState.trafficChat.isExecuting)

      Button("Analyze Live Traffic…") {
        openWindow(id: "lens-traffic-analysis")
      }
      .disabled(appState.trafficMirror.isEmpty)

      Button("Import HAR…") {
        appState.importHARMenuItemSelected()
      }
      .keyboardShortcut("o", modifiers: .command)

      Button("Save Current Capture…") {
        appState.beginCaptureSave()
      }
      .keyboardShortcut("s", modifiers: [.command, .shift])
      .disabled(appState.trafficMirror.isEmpty)
    }
  }
}

private struct AppEnvironment<Content: View>: View {
  let appState: AppState
  let personalSyncManager: PersonalSyncManager
  let spaceSharingManager: SpaceSharingManager
  let themeManager: ThemeManager
  @ViewBuilder let content: Content

  var body: some View {
    content
      .environment(appState)
      .environment(appState.trafficMirror)
      .environment(appState.trafficContentSearch)
      .environment(appState.trafficPlaces)
      .environment(appState.trafficUndo)
      .environment(appState.breakpointMirror)
      .environment(\.coreClient, appState.core)
      .environment(\.recordFeatureUse, AppTelemetry.record)
      .environment(\.inspectedHosts, appState.inspectedHostsContext)
      .environment(\.trafficBodyLoader, appState.trafficBodyLoader)
      .environment(appState.accountStore)
      .environment(appState.networkMonitor)
      .environment(personalSyncManager)
      .environment(spaceSharingManager)
      .modifier(WindowTheme(themeManager: themeManager))
  }
}

struct WindowTheme: ViewModifier {
  let themeManager: ThemeManager
  var appliesTint = true

  func body(content: Content) -> some View {
    let palette = themeManager.palette
    let themed = content
      .environment(themeManager)
      .environment(\.lensThemePalette, palette)
    if appliesTint {
      themed.tint(palette.fillAccent)
    } else {
      themed
    }
  }
}
