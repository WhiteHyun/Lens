import AlertUI
import AppFeature
import BreakpointQueueFeature
import ButtonsUI
import CodeEditorUI
import CollectionsFeature
import CommandBarFeature
import ComposableArchitecture
import DesignTokens
import DeviceStatusFeature
import LensCoreKit
import LensDatabase
import LensFoundation
import LensSync
import LensTelemetry
import ManageSpacesFeature
import MotionUI
import OnboardingFeature
import ProxyEngine
import RequestWindowFeature
import RulesFeature
import SaveRequestFeature
import SessionsFeature
import SettingsFeature
import SettingsUI
import SpaceAccessClient
import SpacesFeature
import SwiftUI
import ThemeUI
import ToastUI
import TrafficFeature
import TransactionDetailUI
import WorkspaceChromeUI

struct MainWindow: View {
  @Environment(AppState.self) private var appState
  @Environment(TrafficStore.self) private var trafficStore
  @Environment(BreakpointEngine.self) private var breakpointEngine
  @Environment(ThemeManager.self) private var themeManager
  @Environment(SpaceSharingManager.self) private var spaceSharingManager
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.openSettings) private var openSettings
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var debouncer: ChangeDebouncer = .init()
  @State private var seedThemeEditor: SeedThemeEditorSession = .init()
  @AppStorage("hasShownDeviceSetup") private var hasShownDeviceSetup = false
  @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
  @AppStorage("hasCompletedProxySetup") private var hasCompletedProxySetup = false
  @AppStorage("hasSeenWelcomeIntro") private var hasSeenWelcomeIntro = false
  @AppStorage("onboardingProgressMigrationVersion") private var onboardingProgressMigrationVersion = 0
  @State private var onboardingPresenter: OnboardingWindowPresenter = .init()
  @State private var welcomeReplayPresenter: OnboardingWindowPresenter = .init()
  @State private var hostWindow: NSWindow?
  @State private var restoreSidebarAfterChat = false
  @State private var isMainWindowRevealed = false
  @AppStorage(TelemetrySettings.noticeShownKey) private var hasSeenPrivacyNotice = false
  @AppStorage(TelemetrySettings.noticeRevisionKey) private var seenPrivacyNoticeRevision = 0
  @AppStorage(TelemetrySettings.shareAnalyticsKey) private var sharesAnalytics = true
  @State private var isPrivacyNoticePresented = false
  @State private var presentedPrivacyNotice: PrivacyNotice = .introduction
  @State private var chromeController: WindowChromeController = .init()
  @State private var frameKeeper: MainWindowFrameKeeper = .init()
  @State private var creationDraft: ShellSpaceCreationDraft?
  @State private var spaceManagerKeys: SpaceManagerKeys = .init()
  @State private var creationTask: Task<Void, Never>?
  @State private var creationEntryStartedAt: TimeInterval?
  @State private var creationReturnOffset = 0.0
  @State private var creationReturnTask: Task<Void, Never>?
  @State private var spaceMotion: ShellSpaceMotion = .init()
  @State private var spaceClock: ShellSpaceDisplayLink = .init()
  @State private var motionThemes: [UUID: ThemeRenderState] = [:]
  @State private var motionPages: [UUID: ShellSpacePageSnapshot] = [:]
  @State private var motionBlendTransition: ClosedRange<Int>?
  @State private var pendingSpaceAppearances: [UUID: ThemeManager.AppearancePreference] = [:]

  @State private var swipeMonitor: SidebarSwipeMonitor = .init()
  @State private var sidebarLayout: SidebarLayout = .init()
  @State private var sidebarReveal: SidebarReveal = .init()
  @State private var suppressSpaceSelectionMotion = false

  @State private var importingCollection = false
  @State private var harFileDrop: HARFileDrop = .init()
  @State private var columnVisibility: NavigationSplitViewVisibility = {
    #if DEBUG
    if ProcessInfo.processInfo.environment["LENS_SIDEBAR_COLLAPSED"] != nil {
      return .detailOnly
    }
    #endif
    return .all
  }()

  var body: some View {
    themePersistenceContent
      .focusedSceneValue(
        \.isWorkspaceSidebarCollapsed,
        hasCompletedProxySetup ? sidebarCollapsed : nil,
      )
      .onReceive(NotificationCenter.default.publisher(for: .toggleWorkspaceSidebar)) { _ in
        if hasCompletedProxySetup {
          toggleSidebar()
        }
      }
      .lensToastHost()
      .commandBarHost(appState.commandBarStore)
      .modifier(AppFeatureHost(store: appState.appStore))
      .onChange(of: appState.appStore.collections.collectionEditor?.id) { _, id in
        if id != nil, sidebarCollapsed, !sidebarReveal.isShown {
          toggleSidebar()
        }
      }
      .modifier(
        UpdateNoticeSurface(
          window: hostWindow,
          showsSidebar: hasCompletedProxySetup && !sidebarCollapsed,
        )
      )
      .modifier(
        WhatsNewHost(
          window: hostWindow,
          isMainWindowRevealed: isMainWindowRevealed,
          isOnboardingPresented: { [onboardingPresenter, welcomeReplayPresenter] in
            onboardingPresenter.isPresented || welcomeReplayPresenter.isPresented
          },
          isPrivacyNoticePending: isPrivacyNoticePresented || duePrivacyNotice != nil,
        )
      )
      .onAppear {
        appState.isSidebarInSight = { !sidebarCollapsed || sidebarReveal.isShown }
        appState.mainWindowOpened(commands: windowCommands)
      }
      .task {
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
        #if DEBUG
        if ProcessInfo.processInfo.environment["LENS_THEME_SAVE"] != nil {
          appState.storeTheme(themeManager.snapshot(), for: appState.activeSpaceId)
        }
        if ProcessInfo.processInfo.environment["LENS_THEME_EDITOR"] != nil {
          appState.isEditingTheme = true
        }
        if ProcessInfo.processInfo.environment["LENS_MANAGE_SPACES"] != nil {
          appState.isManagingSpaces = true
        }
        #endif
        if appState.isEditingTheme, !seedThemeEditor.isOpen {
          openThemeEditor()
        }
      }
  }

  private var themePersistenceContent: some View {
    themeObservedContent
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
        welcomeReplayPresenter.dismiss()
        onboardingPresenter.dismiss()
        seedThemeEditor.close()
        debouncer.cancel(key: "theme")
        persistActiveSpaceTheme()
      }
      .onChange(of: activeSpaceAccess) { _, access in
        activeSpaceAccessChanged(to: access)
      }
      .modifier(SpaceThemePersistence(debouncer: debouncer))
  }

  private var themeObservedContent: some View {
    windowContent
      .environment(\.lensAppColorScheme, colorScheme)
      .environment(\.ruleEditorRules, appState.rulesClient)
      .environment(appState.pageKeyboard)
      .background(WindowAccessor(onWindow: adoptHostWindow))
      .onChange(of: hasCompletedProxySetup) { _, _ in reconcileOnboardingPresentation() }
      .onReceive(NotificationCenter.default.publisher(for: .replayWelcomeIntro)) { _ in
        replayWelcomeIntro()
      }
      .onChange(of: appState.activeSpaceId) { oldID, newID in
        seedThemeEditor.close()
        appState.isEditingTheme = false
        if creationDraft != nil {
          cancelSpaceCreation()
        }
        if suppressSpaceSelectionMotion {
          suppressSpaceSelectionMotion = false
        } else {
          animateSpaceSelection(from: oldID, to: newID)
        }
        debouncer.cancel(key: "theme")
        themeManager.selectSpace(newID, snapshot: appState.theme(for: newID), persist: appState.storeTheme)
        applyPendingSpaceAppearance(for: newID)
        if appState.themeEditSpaceID == newID {
          appState.isEditingTheme = true
        }
        appState.themeEditSpaceID = nil
      }
      .onChange(of: appState.workspaceMutationNotice) { _, notice in
        guard notice != nil else { return }
        seedThemeEditor.close()
        appState.isEditingTheme = false
        themeManager.reloadSpaceTheme(
          appState.activeSpaceId,
          snapshot: appState.theme(for: appState.activeSpaceId),
          persist: appState.storeTheme,
        )
      }
      .onChange(of: appState.isEditingTheme) { _, presented in
        if presented {
          openThemeEditor()
        } else {
          seedThemeEditor.close()
        }
      }
      .onChange(of: colorScheme) { _, scheme in
        seedThemeEditor.state.systemIsDark = scheme == .dark
      }
  }

  private var windowContent: some View {
    ZStack {
      if hasCompletedProxySetup {
        observedShell
      } else {
        Color.lensBackgroundDefault
      }
    }
  }

  private var observedShell: some View {
    workspacePresentedShell
      .ignoresSafeArea(.container, edges: .top)
      .overlay { themeEditorOverlay }
      .overlay { manageSpacesOverlay }
      .modifier(
        SpaceManagerKeyboard(
          keys: spaceManagerKeys,
          window: appState.isManagingSpaces ? hostWindow : nil,
          page: appState.pageKeyboard,
          isInFront: { !appState.commandBarStore.isPresented },
          escapePressed: dismissSpaceManager,
        )
      )
      .modifier(HistoryMouseButtons(buttonPressed: appState.mouseButtonPressed))
      .modifier(HARFileOpening(appState: appState, drop: harFileDrop))
  }

  private var workspacePresentedShell: some View {
    @Bindable var appState = appState
    @Bindable var spaceSharingManager = spaceSharingManager

    return capturePresentedShell
      .lensAlert(isPresented: $isPrivacyNoticePresented) { privacyNotice }
      .onChange(of: isMainWindowRevealed, initial: true) { presentPrivacyNoticeIfNeeded() }
      .lensAlert(
        isPresented: $spaceSharingManager.isSensitiveDataDisclosurePresented,
        title: { sharingDisclosureTitle },
        message: {
          """
          People you invite, including Viewers, can read and copy rules, request bodies, headers, \
          Authorization and Cookie values, and Saved Request credentials. Update Lens on every Mac \
          using this iCloud account before continuing.
          """
        },
        primaryTitle: "I Understand Saved Requests May Contain Credentials",
        cancelTitle: "Cancel",
        onPrimary: { sensitiveDataDisclosurePrimaryButtonTapped() },
        onCancel: { spaceSharingManager.sensitiveDataDisclosureCancelled() },
      )
      .lensAlert(
        isPresented: $spaceSharingManager.isSharingErrorPresented,
        title: "Space Sharing Error",
        verbatimMessage: { spaceSharingManager.lastError ?? "" },
        onPrimary: { spaceSharingManager.dismissError() },
      )
      .lensAlert(
        isPresented: $appState.isWorkspaceMutationNoticePresented,
        verbatimTitle: { appState.workspaceMutationNotice?.title ?? String(localized: "Workspace Change") },
        message: { appState.workspaceMutationNotice?.message ?? "" },
        onPrimary: { appState.dismissWorkspaceMutationNotice() },
      )
      .lensAlert(
        isPresented: $appState.isPersistenceNoticePresented,
        verbatimTitle: { appState.persistenceNotice?.title ?? String(localized: "Change Not Saved") },
        message: { appState.persistenceNotice?.message ?? "" },
        onPrimary: { appState.dismissPersistenceNotice() },
      )
  }

  private var privacyNotice: AlertContent {
    let (title, message) =
      switch presentedPrivacyNotice {
      case .introduction:
        (
          String(localized: "Lens Shares Anonymous Statistics"),
          String(
            localized: """
              Lens shares feature use, proxy diagnostics, daily counts and crash reports. Captured traffic \
              and chat text stay private. You can turn off either report in Settings › Privacy.
              """
          ),
        )

      case .addition:
        (
          String(localized: "Lens Now Shares More Statistics"),
          String(
            localized: """
              The anonymous statistics now count more feature use, including OAuth 2.0, environments, HAR import, \
              401 refresh and rules for some devices, along with the number of simulators, setup results and proxy \
              diagnostics. Captured traffic, tokens, device names and chat text stay private. You can turn them off \
              in Settings › Privacy.
              """
          ),
        )
      }
    return AlertContent(
      title: title,
      message: message,
      actions: [
        AlertAction(title: "Privacy Settings…", role: .secondary) { privacySettingsButtonTapped() },
        AlertAction(title: "OK", role: .primary, shortcut: .return) { privacyNoticeSeen() },
      ],
      opensByItself: true,
    )
  }

  private func startErrorButtonTapped() {
    let isAboutPort = appState.proxyStartError?.isAboutPort == true
    appState.proxyStartError = nil
    guard isAboutPort else { return }
    appState.appStore.send(.settings(.reveal(.port)))
    openSettings()
  }

  private var capturePresentedShell: some View {
    @Bindable var appState = appState

    return shell
      .modifier(SpaceManagerPage(keys: spaceManagerKeys))
      .lensAlert(
        isPresented: $appState.proxyStartError.isPresented,
        title: "Failed to Start Proxy",
        verbatimMessage: { appState.proxyStartError?.message ?? "" },
        primaryTitle: appState.proxyStartError?.isAboutPort == true ? "Open Settings…" : "OK",
        cancelTitle: appState.proxyStartError?.isAboutPort == true ? "Cancel" : nil,
        onPrimary: { startErrorButtonTapped() },
        onCancel: { appState.proxyStartError = nil },
      )
      .sheet(isPresented: $appState.isSavingCapture) {
        SaveCaptureSheet(
          transactions: appState.captureSaveRows,
          segmentName: appState.captureSegment?.name,
          recentEnvironments: appState.appStore.sessions.recentEnvironments,
          onSave: { metadata in Task { await appState.commitCaptureSave(metadata) } },
        )
        .buttonsIgnoreActivatingClick()
      }
      .sheet(item: $appState.editingSession) { run in
        EditSessionSheet(
          run: run,
          digest: appState.appStore.sessions.digests[run.id],
          recentEnvironments: appState.appStore.sessions.recentEnvironments,
          onSave: { appState.commitSessionDetails($0) },
        )
        .buttonsIgnoreActivatingClick()
      }
      .sheet(isPresented: $appState.isSettingUpRecording) {
        StartRecordingSheet(
          recentEnvironments: appState.appStore.sessions.recentEnvironments,
          onStart: { metadata in Task { await appState.startRecordingButtonTapped(metadata) } },
        )
        .buttonsIgnoreActivatingClick()
      }
      .lensAlert(
        isPresented: Binding(get: { appState.requestExitQuestion != nil }, set: { _ in }),
        content: { appState.requestExitAlert },
      )
      .lensAlert(
        isPresented: Binding(
          get: { appState.pendingSpaceSwitch != nil },
          set: {
            if !$0 {
              cancelPendingSpaceSwitch()
            }
          },
        ),
        title: "Recording in Progress",
        message: { "Switching Spaces stops the current recording and saves it to Sessions." },
        primaryTitle: "Stop & Switch",
        primaryRole: .destructive,
        cancelTitle: "Cancel",
        onPrimary: { confirmPendingSpaceSwitch() },
        onCancel: { cancelPendingSpaceSwitch() },
      )
      .lensAlert(
        isPresented: Binding(
          get: { appState.captureRunLibrary.lastError != nil },
          set: {
            if !$0 {
              appState.captureRunLibrary.lastError = nil
            }
          },
        ),
        title: "Sessions Error",
        verbatimMessage: { appState.captureRunLibrary.lastError ?? "" },
        onPrimary: { appState.captureRunLibrary.lastError = nil },
      )
  }

  private var sharingDisclosureTitle: LocalizedStringResource {
    switch spaceSharingManager.pendingDisclosure?.intent {
    case .create:
      "Share This Space?"
    case .manage:
      "Manage Sharing?"
    case nil:
      "Share Space"
    }
  }

  private var activeSpaceAccess: SpaceAccess {
    appState.spaceAccess(for: appState.activeSpaceId)
  }

  private func sensitiveDataDisclosurePrimaryButtonTapped() {
    guard let disclosure = spaceSharingManager.consumeSensitiveDataDisclosure() else { return }
    Task { await spaceSharingManager.sensitiveDataDisclosureConfirmed(disclosure) }
  }

  private var canvasBackground: some View {
    ZStack {
      SeedThemeBackdrop(isDark: canvasColorScheme == .dark)
        .ignoresSafeArea()
      if let draft = creationDraft {
        ThemeCanvasBackground(renderState: ThemeManager.renderState(from: draft.theme))
          .environment(\.colorScheme, canvasColorScheme)
      } else if spaceMotion.isActive, !reduceMotion {
        ZStack { motionCanvasBackground }.compositingGroup()
      } else {
        ThemeCanvasBackground()
      }
    }
  }

  private var canvasColorScheme: ColorScheme {
    switch creationDraft?.appearance {
    case .light: .light
    case .dark: .dark
    case .auto, nil: colorScheme
    }
  }

  @ViewBuilder
  private var motionCanvasBackground: some View {
    let spaces = appState.spaces
    if
      let blend = ShellSpaceMotionPolicy.themeBlend(
        position: spaceMotion.position - 1,
        count: spaces.count,
        transition: motionBlendTransition,
      ) {
      let lower = blend.lower
      let upper = blend.upper
      let fraction = blend.fraction
      ThemeCanvasBackground(renderState: motionThemes[spaces[lower].id]
        ?? ThemeManager.renderState(from: appState.theme(for: spaces[lower].id)))
        .opacity(1 - fraction)
      if lower != upper {
        ThemeCanvasBackground(renderState: motionThemes[spaces[upper].id]
          ?? ThemeManager.renderState(from: appState.theme(for: spaces[upper].id)))
          .opacity(fraction)
          .blendMode(.plusLighter)
      }
    }
  }

  private var themeEditorOverlay: some View {
    SeedThemePopoverAnchor(
      state: seedThemeEditor.state,
      isPresented: appState.isEditingTheme && seedThemeEditor.isOpen && !sidebarCollapsed
        && appState.canEditTheme(for: appState.activeSpaceId),
      onClose: dismissThemeEditor,
    )
    .modifier(SidebarWidthFrame(layout: sidebarLayout))
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .allowsHitTesting(false)
  }

  private func openThemeEditor() {
    guard appState.canEditTheme(for: appState.activeSpaceId) else {
      appState.isEditingTheme = false
      return
    }
    if sidebarCollapsed {
      toggleSidebar()
    }
    seedThemeEditor.open(themeOf: appState, in: themeManager, systemIsDark: colorScheme == .dark)
  }

  @ViewBuilder
  private var manageSpacesOverlay: some View {
    if appState.isManagingSpaces || (!reduceMotion && spaceMotion.isActive && spaceMotion.position < 1) {
      GeometryReader { geo in
        ManageSpacesView(
          store: appState.appStore.scope(state: \.manageSpaces, action: \.manageSpaces),
          spaces: appState.spaceStore,
          canEditTheme: { appState.canEditTheme(for: $0) },
          colorHex: { appState.colorHex(of: $0) },
          onDismiss: dismissSpaceManager,
          onEditTheme: editTheme,
          onNewSpace: presentSpaceCreation,
        ) { renderState in
          if let renderState {
            ThemeCanvasBackground(renderState: renderState)
          } else {
            SeedThemeBackdrop(isDark: colorScheme == .dark)
              .ignoresSafeArea()
            ThemeCanvasBackground()
          }
        }
        .environment(\.colorScheme, themeManager.canvasColorScheme(appearanceIsDark: colorScheme == .dark))
        .allowsHitTesting(appState.isManagingSpaces && !spaceMotion.isActive)
        .offset(x: managerOverlayOffset(width: geo.size.width))
      }
      .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
    }
  }

  private func managerOverlayOffset(width: CGFloat) -> CGFloat {
    guard spaceMotion.isActive else { return 0 }
    return -min(1, max(0, spaceMotion.position)) * width
  }

  private func dismissSpaceManager() {
    withAnimation(Self.spaceSwitchSpring) { appState.isManagingSpaces = false }
    resetSpaceMotion()
  }

  private func editTheme(ofSpace id: UUID) {
    Task { await appState.editTheme(ofSpace: id) }
  }

  private func presentSpaceCreation() {
    creationTask?.cancel()
    creationTask = nil
    resetSpaceMotion()
    appState.isEditingTheme = false
    appState.isManagingSpaces = false
    spaceManagerKeys.forget()
    if sidebarCollapsed {
      toggleSidebar()
    }
    let draft = ShellSpaceCreationDraft(sourceSpaceID: appState.activeSpaceId, appearance: themeManager.appearance)
    creationEntryStartedAt = ProcessInfo.processInfo.systemUptime
    withAnimation(reduceMotion ? nil : Self.creationEntrySpring) { creationDraft = draft }
  }

  private func cancelSpaceCreation(animateSourceReturn: Bool = false) {
    let hadDraft = creationDraft != nil
    let entryElapsed = creationEntryStartedAt.map { ProcessInfo.processInfo.systemUptime - $0 }
    creationTask?.cancel()
    creationTask = nil
    creationEntryStartedAt = nil
    resetCreationReturn()
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    withTransaction(transaction) { creationDraft = nil }
    if hadDraft, animateSourceReturn {
      settleCreationReturn(entryElapsed: entryElapsed)
    }
  }

  private func settleCreationReturn(entryElapsed: TimeInterval?) {
    let motion = ShellSpaceCreationReturn(
      width: Double(sidebarLayout.width),
      entryElapsed: entryElapsed,
      reduceMotion: reduceMotion,
    )
    creationReturnOffset = motion.sample(at: 0).position
    guard !reduceMotion else { return }
    creationReturnTask = Task { @MainActor in
      let start = ProcessInfo.processInfo.systemUptime
      while !Task.isCancelled {
        let sample = motion.sample(at: ProcessInfo.processInfo.systemUptime - start)
        creationReturnOffset = sample.isSettled ? 0 : sample.position
        if sample.isSettled {
          return
        }
        do { try await Task.sleep(for: .milliseconds(16)) }
        catch { return }
      }
    }
  }

  private func resetCreationReturn() {
    creationReturnTask?.cancel()
    creationReturnTask = nil
    creationReturnOffset = 0
  }

  private func submitSpaceCreation() {
    guard
      let draft = creationDraft,
      draft.beginSubmission(existingNames: appState.spaces.map(\.name))
    else { return }
    let skipsMotion = reduceMotion
    creationTask?.cancel()
    creationTask = Task { @MainActor in
      if !skipsMotion {
        do { try await Task.sleep(for: .seconds(ShellSpaceCreationMotion.completionDelay)) }
        catch { return }
      }
      guard creationDraft?.id == draft.id, !Task.isCancelled else { return }
      if let message = draft.validationMessage(existingNames: appState.spaces.map(\.name)) {
        draft.submissionFailed(message)
        return
      }
      guard
        let space = appState.createSpaceIfCommitted(
          id: draft.id,
          name: draft.trimmedName,
          themeSnapshot: draft.theme,
        )
      else {
        let reason = appState.workspaceMutationNotice?.message
        draft.submissionFailed(reason ?? String(localized: "The Space could not be saved. Try again."))
        return
      }
      guard draft.finishSubmission() else { return }
      if !skipsMotion {
        do { try await Task.sleep(for: .seconds(ShellSpaceCreationMotion.completionFade)) }
        catch { return }
      }
      guard creationDraft?.id == draft.id, !Task.isCancelled else { return }
      pendingSpaceAppearances[space.id] = draft.appearance
      creationDraft = nil
      if !appState.captureRecorder.isRecording {
        suppressSpaceSelectionMotion = true
      }
      appState.requestSpaceSwitch(to: space.id)
      if appState.activeSpaceId != space.id {
        suppressSpaceSelectionMotion = false
      }
      applyPendingSpaceAppearance(for: appState.activeSpaceId)
    }
  }

  private func applyPendingSpaceAppearance(for spaceID: UUID) {
    guard let appearance = pendingSpaceAppearances.removeValue(forKey: spaceID) else { return }
    themeManager.appearance = appearance
  }

  private func confirmPendingSpaceSwitch() {
    appState.confirmPendingSpaceSwitch()
  }

  private func cancelPendingSpaceSwitch() {
    if let target = appState.pendingSpaceSwitch {
      pendingSpaceAppearances.removeValue(forKey: target)
    }
    appState.cancelPendingSpaceSwitch()
  }

  private func persistActiveSpaceTheme() {
    themeManager.persistSpaceTheme(using: appState.storeTheme)
  }

  private func dismissThemeEditor() {
    guard appState.isEditingTheme else { return }
    seedThemeEditor.close()
    debouncer.cancel(key: "theme")
    persistActiveSpaceTheme()
    appState.isEditingTheme = false
  }

  private func activeSpaceAccessChanged(to access: SpaceAccess) {
    guard
      !access.canPersistWorkspaceChanges, !appState.canEditTheme(for: appState.activeSpaceId),
      appState.isEditingTheme
    else { return }
    seedThemeEditor.close()
    debouncer.cancel(key: "theme")
    themeManager.reloadSpaceTheme(
      appState.activeSpaceId,
      snapshot: appState.theme(for: appState.activeSpaceId),
      persist: appState.storeTheme,
    )
    withAnimation(.lensToggle) { appState.isEditingTheme = false }
  }

  private var activeSpaceTint: Color {
    appState.activeSpace.flatMap { Color(appHex: appState.colorHex(of: $0)) } ?? .accentColor
  }

  private var shell: some View {
    @Bindable var appState = appState
    return ZStack(alignment: .topLeading) {
      canvasBackground
        .ignoresSafeArea()
      WindowDragHandle()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()

      TrafficChatSplit(
        isPresented: appState.trafficChat.isPresented,
        swapped: appState.trafficChat.swapped,
        reorder: { appState.trafficChat.swapped = $0 },
        minimize: { appState.trafficChat.isPresented = false },
      ) {
        HStack(spacing: Self.panelGap) {
          contentColumn
            .frame(
              minWidth: shownModelSource == nil ? 0 : Self.contentWidthBesideModel,
              maxWidth: .infinity,
              maxHeight: .infinity,
            )
            .modifier(FloatingContentCard(isActive: { !hasDockedDetail }, shape: panelShape))
            .overlay { HARFileDropLine(drop: harFileDrop, shape: panelShape) }

          if let json = shownModelSource {
            ModelCodePane(json: json, schema: appState.appStore.rules.modelSchema) {
              appState.appStore.send(.rules(.modelCloseTapped))
            }
            .frame(
              minWidth: Self.modelPaneMinWidth,
              idealWidth: Self.modelPaneWidth,
              maxWidth: Self.modelPaneWidth,
              maxHeight: .infinity,
            )
            .layoutPriority(1)
            .modifier(FloatingContentCard(isActive: { true }, shape: panelShape))
            .transition(.move(edge: .trailing).combined(with: .opacity))
          }
        }
        .environment(\.lensChatActions, appState.chatRequestActions)
        .environment(\.ruleLinks, appState.ruleLinks)
        .animation(DetailPresentation.dockSpring.unlessReduced(reduceMotion), value: shownModelSource == nil)
      } chat: {
        TrafficChatPane(chat: appState.trafficChat)
          .modifier(FloatingContentCard(isActive: { true }, shape: panelShape))
      }
      .onChange(of: appState.trafficChat.isPresented, initial: true) { _, showing in
        if showing, !sidebarCollapsed {
          hostWindow?.releaseKeyboard(within: sidebarLayout.width)
          columnVisibility = .detailOnly
          sidebarReveal.sidebarToggled()
          restoreSidebarAfterChat = true
        } else if !showing, restoreSidebarAfterChat {
          columnVisibility = .all
          sidebarReveal.sidebarToggled()
          restoreSidebarAfterChat = false
        }
      }
      .onChange(of: appState.activeSpaceId) { last, next in
        appState.trafficChat.spaceChanged(from: last, to: next, spaces: appState.spaces.map(\.id))
      }
      .padding(.top, sidebarCollapsed && appState.trafficChat.isPresented ? 50 : Self.panelGap)
      .padding(.bottom, Self.panelGap)
      .padding(.trailing, Self.panelGap)
      .modifier(SidebarContentInset(layout: sidebarLayout, isCollapsed: sidebarCollapsed, gap: Self.panelGap))

      if sidebarCollapsed, appState.trafficChat.isPresented {
        ChatWorkspaceBar(window: hostWindow, toggleSidebar: toggleSidebar)
          .environment(\.colorScheme, themeManager.canvasColorScheme(appearanceIsDark: colorScheme == .dark))
      }

      if sidebarCollapsed {
        SidebarEdgeSensor(reveal: sidebarReveal)
          .frame(width: SidebarEdgeSensor.width)
          .frame(maxHeight: .infinity)
      }

      SidebarView(
        selection: $appState.chosenSection,
        importCollection: { importingCollection = true },
        onToggleProxy: { Task { await appState.toggleProxy() } },
        window: hostWindow,
        onNewSpace: presentSpaceCreation,
        spacePagePosition: spaceMotion.isActive && !reduceMotion ? spaceMotion.position : nil,
        pageSnapshots: motionPages,
        creationDraft: creationDraft,
        creationReturnOffset: creationReturnOffset,
        onCreateSpace: submitSpaceCreation,
        onCancelSpace: { cancelSpaceCreation(animateSourceReturn: true) },
      )
      .environment(\.workspaceSidebarControl, sidebarControl)
      .modifier(SidebarPanel(
        layout: sidebarLayout,
        reveal: sidebarReveal,
        isCollapsed: sidebarCollapsed,
        frameChanged: { swipeMonitor.sidebarFrame = $0 },
      ) {
        canvasBackground
          .environment(\.colorScheme, canvasColorScheme)
      })
      .modifier(SidebarCanvasScheme(creationDraft: creationDraft))
      .task { installSwipeMonitor() }
      .onDisappear {
        swipeMonitor.remove()
        spaceClock.stop()
        creationTask?.cancel()
        resetCreationReturn()
      }
      .onChange(of: hostWindow) { _, window in swipeMonitor.window = window }
      .onChange(of: columnVisibility) { _, visibility in
        if visibility == .detailOnly {
          resetSpaceMotion(); cancelSpaceCreation()
        }
      }
      .onChange(of: !sidebarCollapsed || sidebarReveal.isShown) { _, visible in
        swipeMonitor.isSidebarVisible = visible
      }

      SidebarResizeHandle(
        layout: sidebarLayout,
        reveal: sidebarReveal,
        window: hostWindow,
        isCollapsed: sidebarCollapsed,
        setCollapsed: setSidebar,
      )
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onGeometryChange(for: CGSize.self) { $0.size } action: { sidebarLayout.windowSize = $0 }
    .onChange(of: pageMinimumWidth, initial: true) { _, width in sidebarLayout.pageMinimum = width }
    .clipped()
  }

  static let spaceSwitchSpring: Animation = .spring(
    response: ShellSpaceMotionTiming.nativeReleaseResponse,
    dampingFraction: 1,
  )
  static let creationEntrySpring: Animation = .spring(
    response: ShellSpaceMotionTiming.programmaticResponse,
    dampingFraction: 1,
  )

  private var selectedPageIndex: Int {
    (appState.spaces.firstIndex { $0.id == appState.activeSpaceId } ?? 0) + 1
  }

  private func installSwipeMonitor() {
    swipeMonitor.window = hostWindow
    swipeMonitor.isSidebarVisible = !sidebarCollapsed
    swipeMonitor.isEligible = {
      !appState.isManagingSpaces && !appState.isEditingTheme && appState.pendingSpaceSwitch == nil
        && creationDraft == nil && appState.requestExitQuestion == nil && appState.appStore.rules.exitQuestion == nil
    }
    swipeMonitor.onOutput = { handleSwipeOutput($0) }
    swipeMonitor.install()
  }

  private func handleSwipeOutput(_ output: SpaceSwipeGestureModel.Output) {
    switch output {
    case let .tracking(deltaX, time, isBeginning):
      if isBeginning {
        resetCreationReturn()
        motionBlendTransition = nil
        spaceClock.stop()
        motionPages = appState.shellSpacePageSnapshots()
        motionPages[appState.activeSpaceId]?.accentHex = themeManager.accentHex
        motionThemes = Dictionary(uniqueKeysWithValues: appState.spaces.map { space in
          (
            space.id,
            space.id == appState.activeSpaceId
              ? themeManager.renderState
              : ThemeManager.renderState(from: appState.theme(for: space.id)),
          )
        })
        spaceMotion.begin(
          selectedIndex: selectedPageIndex,
          count: appState.spaces.count + 1,
          width: max(1, Double(swipeMonitor.sidebarFrame.width)),
        )
      }
      spaceMotion.change(deltaX: Double(deltaX), time: time)

    case let .finished(cancelled, time):
      guard spaceMotion.isActive else { return }
      let proposed = spaceMotion.proposedTarget(at: time, cancelled: cancelled)
      var destination = proposed
      if proposed == 0 {
        appState.isManagingSpaces = true
      } else if appState.spaces.indices.contains(proposed - 1) {
        let spaceID = appState.spaces[proposed - 1].id
        if spaceID != appState.activeSpaceId {
          suppressSpaceSelectionMotion = !appState.captureRecorder.isRecording
          appState.requestSpaceSwitch(to: spaceID)
          if appState.activeSpaceId != spaceID {
            suppressSpaceSelectionMotion = false
            destination = selectedPageIndex
          }
        }
      } else {
        destination = selectedPageIndex
      }
      settleSpaceMotion(to: destination, at: time)
    }
  }

  private func animateSpaceSelection(from sourceID: UUID, to targetID: UUID) {
    resetCreationReturn()
    guard
      let source = appState.spaces.firstIndex(where: { $0.id == sourceID }),
      let target = appState.spaces.firstIndex(where: { $0.id == targetID }), !reduceMotion
    else {
      resetSpaceMotion()
      return
    }
    spaceClock.stop()
    motionPages = appState.shellSpacePageSnapshots()
    if themeManager.displayedSpaceID == sourceID {
      motionPages[sourceID]?.accentHex = themeManager.accentHex
    }
    motionThemes = Dictionary(uniqueKeysWithValues: appState.spaces.map { space in
      (
        space.id,
        space.id == sourceID && themeManager.displayedSpaceID == sourceID
          ? themeManager.renderState
          : ThemeManager.renderState(from: appState.theme(for: space.id)),
      )
    })
    motionBlendTransition = min(source, target) ... max(source, target)
    spaceMotion.begin(selectedIndex: source + 1, count: appState.spaces.count + 1, width: Double(sidebarLayout.width))
    settleSpaceMotion(
      to: target + 1,
      at: ProcessInfo.processInfo.systemUptime,
      response: ShellSpaceMotionTiming.programmaticResponse,
    )
  }

  private func settleSpaceMotion(
    to index: Int,
    at time: TimeInterval,
    response: Double = ShellSpaceMotionTiming.nativeReleaseResponse,
  ) {
    spaceClock.stop()
    guard !reduceMotion, let view = hostWindow?.contentView else {
      spaceMotion.reset(to: index)
      return
    }
    spaceMotion.settle(to: index, at: time, response: response)
    spaceClock.start(in: view) { elapsed in
      spaceMotion.advance(elapsed: elapsed)
    }
  }

  private func resetSpaceMotion() {
    resetCreationReturn()
    spaceClock.stop()
    spaceMotion.reset(to: selectedPageIndex)
    motionThemes = [:]
    motionPages = [:]
    motionBlendTransition = nil
  }

  private var panelShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: Self.panelRadius, style: .continuous)
  }

  nonisolated static let panelGap: CGFloat = 10
  static let panelRadius: CGFloat = 8
  static let sidebarSlide: Animation = .spring(response: 0.24, dampingFraction: 1.0)

  private var sidebarCollapsed: Bool {
    columnVisibility == .detailOnly
  }

  private static let modelPaneWidth: CGFloat = 480
  private static let modelPaneMinWidth: CGFloat = 320
  private static let contentWidthBesideModel: CGFloat = 440

  static func minimumWindowWidth(for appState: AppState) -> CGFloat {
    let showsModel = appState.selectedSidebarSection == .rules && appState.appStore.rules.modelSource != nil
    guard showsModel else { return 860 }
    return SidebarWidth.standard + contentWidthBesideModel + panelGap + modelPaneMinWidth + panelGap
  }

  private var pageMinimumWidth: CGFloat {
    Self.minimumWindowWidth(for: appState) - SidebarWidth.standard
  }

  private var shownModelSource: String? {
    appState.selectedSidebarSection == .rules ? appState.appStore.rules.modelSource : nil
  }

  private var contentColumn: some View {
    @Bindable var appState = appState

    return VStack(spacing: 0) {
      if appState.persistenceHealth.mode.requiresAttention {
        PersistenceStatusBanner(
          mode: appState.persistenceHealth.mode,
          onAction: { appState.persistenceHealth.performRecoveryAction() },
        )
      }

      TrafficDockPanel(
        store: appState.appStore.scope(state: \.traffic, action: \.traffic),
        detail: dockDetail,
        hasDock: isDockSection,
        spaceTint: activeSpaceTint,
        onClose: { dismissDetail() },
        comparison: { AnyView(TrafficPeekComparison(baseline: $0, latest: $1)) },
        differences: { AnyView(TrafficDifferences(baseline: $0, latest: $1)) },
      ) {
        contentView
          .withWorkspaceTopBar(fallbackTitle: sectionTitle)
      }
      .environment(\.duplicateCallContext, duplicateCallContext)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .environment(\.workspaceSidebarControl, sidebarControl)
  }

  private var sidebarControl: WorkspaceSidebarControl {
    WorkspaceSidebarControl(isCollapsed: sidebarCollapsed, isRevealed: sidebarReveal.isShown, toggle: toggleSidebar)
  }

  private var dockTransaction: HttpTransaction? {
    guard let id = appState.appStore.traffic.selectedTransactionId else { return nil }
    if appState.selectedSidebarSection == .sessions {
      return appState.captureRunLibrary.snapshotTransaction(byId: id)
    }
    return trafficStore.untrackedTransaction(byId: id)
  }

  private var duplicateCallContext: DuplicateCallContext {
    if appState.selectedSidebarSection == .sessions {
      let library = appState.captureRunLibrary
      return DuplicateCallContext(isLive: false) {
        library.snapshotTransaction(byId: $0)
      } nPlusOne: { group in
        library.snapshotTransactions.filter { $0.nPlusOneGroup == group }
      }
    }
    let store = trafficStore
    return DuplicateCallContext(isLive: true) {
      store.existingTransaction(byId: $0)
    } nPlusOne: { group in
      store.nPlusOneCalls(in: group)
    }
  }

  private var dockDetail: TrafficDockDetail? {
    if isTrafficSection, appState.appStore.traffic.queue.isPresented {
      return appState.appStore.traffic.queue.shown(among: breakpointEngine.activeInterceptions)
        .map(TrafficDockDetail.interception)
    }

    guard appState.appStore.traffic.isDockOpen, isDockSection else {
      return nil
    }
    if
      isTrafficSection, let pair = appState.appStore.traffic.comparison,
      let older = trafficStore.untrackedTransaction(byId: pair.older),
      let newer = trafficStore.untrackedTransaction(byId: pair.newer) {
      return .comparison(older: older, newer: newer)
    }
    return dockTransaction.map(TrafficDockDetail.transaction)
  }

  private var hasDockedDetail: Bool {
    dockDetail != nil
  }

  private var isTrafficSection: Bool {
    appState.selectedSidebarSection.trafficPage != nil
  }

  private var isDockSection: Bool {
    isTrafficSection || appState.isSessionInFront
  }

  private func dismissDetail() {
    withAnimation(DetailPresentation.dockSpring) { appState.dismissDetail() }
  }

  private func toggleSidebar() {
    setSidebar(collapsed: !sidebarCollapsed)
  }

  private func setSidebar(collapsed: Bool) {
    restoreSidebarAfterChat = false
    if collapsed {
      hostWindow?.releaseKeyboard(within: sidebarLayout.width)
    }
    withAnimation(reduceMotion ? nil : Self.sidebarSlide) {
      columnVisibility = collapsed ? .detailOnly : .all
      sidebarReveal.sidebarToggled()
    }
  }

  private func adoptHostWindow(_ window: NSWindow) {
    hostWindow = window
    sidebarReveal.follow(window, layout: sidebarLayout)
    appState.mainWindow = window
    chromeController.attach(to: window)
    #if DEBUG
    RuleFilterQAFixture.configureWindowIfRequested(window)
    #endif
    scheduleMainSnapshotIfRequested(window)
    migrateOnboardingProgressIfNeeded()
    reconcileOnboardingPresentation()
  }

  private func migrateOnboardingProgressIfNeeded() {
    let migrated = OnboardingProgressMigration.proxySetupCompleted(
      legacyOnboardingCompleted: hasCompletedOnboarding,
      storedProxySetupCompleted: hasCompletedProxySetup,
      migrationVersion: onboardingProgressMigrationVersion,
    )
    guard onboardingProgressMigrationVersion < OnboardingProgressMigration.currentVersion else { return }
    hasCompletedProxySetup = migrated
    onboardingProgressMigrationVersion = OnboardingProgressMigration.currentVersion
  }

  private func reconcileOnboardingPresentation() {
    guard let hostWindow, !welcomeReplayPresenter.isPresented, !onboardingPresenter.isIntroPresented else { return }
    if Self.forcesOnboardingForVerification {
      guard !onboardingPresenter.isPresented else { return }
      presentOnboardingIfNeeded(in: hostWindow)
    } else if hasCompletedProxySetup {
      revealMainWindow()
    } else {
      presentOnboardingIfNeeded(in: hostWindow)
    }
  }

  private func presentOnboardingIfNeeded(in window: NSWindow) {
    hideMainWindow(window)
    let appState = appState
    let themeManager = themeManager
    let startsWithIntro = WelcomeIntroPresentationPolicy.shouldPresent(
      hasSeenWelcomeIntro: hasSeenWelcomeIntro,
      hasCompletedOnboarding: hasCompletedOnboarding,
      hasCompletedProxySetup: hasCompletedProxySetup,
    )
    onboardingPresenter.present(
      appState: appState,
      themeManager: themeManager,
      initialStep: startsWithIntro ? .intro : .certificate,
      onIntroCompleted: {
        if !Self.forcesOnboardingForVerification {
          hasSeenWelcomeIntro = true
        }
        reconcileOnboardingPresentation()
      },
    ) {
      if Self.forcesOnboardingForVerification {
        revealMainWindow()
      } else {
        hasCompletedProxySetup = true
        hasCompletedOnboarding = true
        hasShownDeviceSetup = true
        reconcileOnboardingPresentation()
      }
    }
  }

  private func hideMainWindow(_ window: NSWindow) {
    isMainWindowRevealed = false
    if window.alphaValue > 0 {
      appState.mainWindowGone()
    }
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.orderOut(nil)
  }

  private func replayWelcomeIntro() {
    guard !onboardingPresenter.isIntroPresented else {
      onboardingPresenter.window?.makeKeyAndOrderFront(nil)
      return
    }
    welcomeReplayPresenter.presentIntroReplay(themeManager: themeManager) {
      reconcileOnboardingPresentation()
      if let onboardingWindow = onboardingPresenter.window {
        onboardingWindow.makeKeyAndOrderFront(nil)
      } else if hasCompletedProxySetup {
        hostWindow?.makeKeyAndOrderFront(nil)
      }
    }
  }

  private static var forcesOnboardingForVerification: Bool {
    #if DEBUG
    ProcessInfo.processInfo.environment["LENS_ONBOARDING_STEP"] != nil
    #else
    false
    #endif
  }

  private var duePrivacyNotice: PrivacyNotice? {
    guard Self.sendsTelemetry else { return nil }
    return PrivacyNotice.due(
      hasSeenIntroduction: hasSeenPrivacyNotice,
      seenRevision: seenPrivacyNoticeRevision,
      sharesAnalytics: sharesAnalytics,
    )
  }

  private func presentPrivacyNoticeIfNeeded() {
    guard isMainWindowRevealed, Self.sendsTelemetry else { return }
    guard let notice = duePrivacyNotice else {
      return privacyNoticeSeen()
    }
    presentedPrivacyNotice = notice
    isPrivacyNoticePresented = true
  }

  private func privacyNoticeSeen() {
    hasSeenPrivacyNotice = true
    seenPrivacyNoticeRevision = PrivacyNotice.currentRevision
  }

  private func privacySettingsButtonTapped() {
    privacyNoticeSeen()
    appState.appStore.send(.settings(.select(.privacy)))
    openSettings()
  }

  private func connectDeviceButtonTapped() {
    appState.appStore.send(.settings(.select(.devices)))
    openSettings()
  }

  private static var sendsTelemetry: Bool {
    #if DEBUG
    if ProcessInfo.processInfo.environment["LENS_PRIVACY_NOTICE"] == "1" {
      return true
    }
    #endif
    let keys = TelemetryKeys.bundled
    return keys.sentryDSN != nil || keys.amplitudeAPIKey != nil
  }

  private func revealMainWindow() {
    guard let hostWindow else { return }
    let shouldAnimate = MainWindowRevealPolicy.shouldAnimate(
      isMarkedRevealed: isMainWindowRevealed,
      isWindowVisible: hostWindow.isVisible,
      isOnboardingPresented: onboardingPresenter.isPresented,
    )
    onboardingPresenter.dismiss()
    guard shouldAnimate else { return }
    isMainWindowRevealed = true
    hostWindow.ignoresMouseEvents = false
    hostWindow.alphaValue = 0
    hostWindow.makeKeyAndOrderFront(nil)
    frameKeeper.windowRevealed(hostWindow)
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.45
      hostWindow.animator().alphaValue = 1
    }
  }

  private func scheduleMainSnapshotIfRequested(_ window: NSWindow) {
    #if DEBUG
    let env = ProcessInfo.processInfo.environment
    guard let path = env["LENS_MAIN_SNAPSHOT_PATH"] else { return }
    let delay = Double(env["LENS_MAIN_SNAPSHOT_DELAY"] ?? "") ?? 3
    func forceAppearance() {
      switch env["LENS_APPEARANCE"] {
      case "light": NSApp.appearance = NSAppearance(named: .aqua)
      case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
      default: break
      }
    }
    forceAppearance()
    switch env["LENS_MAIN_SNAPSHOT_SECTION"] {
    case "sessions": appState.selectedSidebarSection = .sessions
    case "collections": appState.selectedSidebarSection = .collections
    case "rules", "breakpoints", "mapLocal", "rewrite": appState.selectedSidebarSection = .rules
    default: break
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
      forceAppearance()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
        if
          let view = window.contentView,
          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
          view.cacheDisplay(in: view.bounds, to: rep)
          try? rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: path))
        }
        NSApp.terminate(nil)
      }
    }
    #endif
  }

  private var sectionTitle: String {
    appState.selectedSidebarSection.title
  }

  @ViewBuilder
  private var contentView: some View {
    @Bindable var appState = appState

    switch appState.selectedSidebarSection {
    case .allTraffic, .hostFilter, .deviceFilter:
      TrafficListView(
        store: appState.appStore.scope(state: \.traffic, action: \.traffic),
        hostFilter: appState.selectedSidebarSection.hostFilter,
        deviceFilter: appState.selectedSidebarSection.deviceFilter,
        appFilter: appState.selectedSidebarSection.appFilter,
        mutedHosts: appState.mutedHosts,
        isRecording: appState.captureRecorder.isRecording,
        routesMacTraffic: appState.routesMacTraffic,
        onStartProxy: appState.isProxyRunning ? nil : {
          Task { await appState.toggleProxy() }
        },
        emptyActions: EmptyTrafficActions(
          routeMacTraffic: { appState.appStore.send(.deviceStatus(.routesMacTrafficToggled(true))) },
          connectDevice: connectDeviceButtonTapped,
        ),
        onClearTraffic: { appState.clearTrafficButtonTapped() },
        onSaveSegment: { appState.beginSegmentSave($0, name: $1) },
        onOpenPage: { appState.openTrafficPage($0, with: $1) },
        onToggleMute: { appState.muteButtonTapped(host: $0) },
      )

    case .rules:
      RulesScreen()

    case .sessions:
      SessionsScreen()

    case .collections:
      CollectionsScreen(importFile: { importingCollection = true })
        .modifier(CollectionImportDialog(isPresented: $importingCollection))
        .workspaceTopBar(
          title: String(localized: "Collections"),
          subtitle: appState.appStore.collections.topBarSubtitle,
        )
    }
  }

  private func comingSoonView(
    _ title: String,
    systemImage: String,
    description: String,
  ) -> some View {
    ContentUnavailableView {
      Label(title, systemImage: systemImage)
    } description: {
      Text(description)
    }
  }

  private func windowCommands() -> [AppCommand] {
    var commands = appState.pageCommands()
    commands += appState.captureCommands()
    commands.append(AppCommand(command: Command(
      id: "request.new",
      title: "New Request",
      kind: .action,
      symbol: "plus.square",
      shortcut: "⌘T",
      keywords: ["send", "compose", "http"],
      isSuggested: true,
    )) { appState.newRequestButtonTapped() })
    commands += appState.newItemCommands()
    if appState.appStore.collectionsRequest.nextClosedRequestID != nil {
      commands.append(AppCommand(command: Command(
        id: "request.reopen",
        title: "Reopen Closed Request",
        kind: .action,
        symbol: "arrow.uturn.backward.square",
        shortcut: "⇧⌘T",
        keywords: ["restore", "undo", "tab"],
      )) { appState.reopenClosedRequest() })
    }
    commands.append(appState.importHARCommand())
    if !trafficStore.isEmpty {
      commands.append(AppCommand(command: Command(
        id: "capture.save",
        title: "Save Current Capture…",
        kind: .action,
        symbol: "square.and.arrow.down",
        shortcut: "⇧⌘S",
        keywords: ["session", "record", "export"],
      )) { appState.beginCaptureSave() })
    }
    commands.append(AppCommand(command: Command(
      id: "window.sidebar",
      title: sidebarCollapsed ? "Show Sidebar" : "Hide Sidebar",
      kind: .action,
      symbol: "sidebar.left",
      shortcut: "⌃⌘S",
    )) { toggleSidebar() })
    commands.append(AppCommand(command: Command(
      id: "space.new",
      title: "New Space…",
      kind: .action,
      symbol: "plus.rectangle.on.rectangle",
      keywords: ["workspace", "profile"],
    )) { presentSpaceCreation() })
    commands.append(AppCommand(command: Command(
      id: "space.manage",
      title: "Manage Spaces",
      kind: .action,
      symbol: "rectangle.3.group",
      keywords: ["workspace", "reorder", "delete"],
    )) {
      withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
        appState.isEditingTheme = false
        appState.isManagingSpaces = true
      }
    })
    if canEditActiveSpaceTheme {
      commands.append(AppCommand(command: Command(
        id: "space.theme",
        title: "Edit Theme Color…",
        kind: .action,
        symbol: "paintpalette",
        keywords: ["color", "appearance", "gradient"],
      )) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
          appState.isManagingSpaces = false
          appState.isEditingTheme = true
        }
      })
    }
    for tab in SettingsTab.allCases {
      commands.append(AppCommand(command: Command(
        id: "settings.\(tab.rawValue)",
        title: "\(tab.titleResource) Settings",
        kind: .settings,
        symbol: tab.systemImage,
        shortcut: tab == .general ? "⌘," : nil,
        keywords: ["preferences"],
      )) {
        appState.appStore.send(.settings(.select(tab)))
        openSettings()
      })
    }
    for destination in SettingsDestination.allCases {
      commands.append(AppCommand(command: Command(
        id: "settings.\(destination.rawValue)",
        title: destination.titleResource,
        kind: .settings,
        symbol: destination.tab.systemImage,
        keywords: destination.keywords,
      )) {
        appState.appStore.send(.settings(.reveal(destination)))
        openSettings()
      })
    }
    return commands
  }

  private var canEditActiveSpaceTheme: Bool {
    guard let space = appState.spaceStore.spaces.first(where: { $0.id == appState.activeSpaceId }) else { return false }
    let access = spaceSharingManager.access(for: space.id)
    return SpaceRolePresentation(access: access).canEditIdentity
  }
}

private struct SpaceThemePersistence: ViewModifier {
  @Environment(AppState.self) private var appState
  @Environment(ThemeManager.self) private var themeManager
  let debouncer: ChangeDebouncer

  func body(content: Content) -> some View {
    content
      .onChange(of: themeManager.spaceSnapshot) { _, snapshot in
        guard let snapshot, appState.canEditTheme(for: snapshot.spaceID) else { return }
        debouncer.schedule(key: "theme") {
          themeManager.persistSpaceTheme(snapshot, using: appState.storeTheme)
        }
      }
  }
}

struct SidebarCanvasScheme: ViewModifier {
  @Environment(ThemeManager.self) private var themeManager
  @Environment(\.colorScheme) private var colorScheme
  let creationDraft: ShellSpaceCreationDraft?

  func body(content: Content) -> some View {
    content.environment(\.colorScheme, sidebarCanvasScheme)
  }

  private var sidebarCanvasScheme: ColorScheme {
    guard let draft = creationDraft else {
      return Self.skin(for: themeManager.renderState, appearance: colorScheme)
    }
    let isDark = draft.appearance == .dark || (draft.appearance == .auto && colorScheme == .dark)
    return Self.skin(for: ThemeManager.renderState(from: draft.theme), appearance: isDark ? .dark : .light)
  }

  static func skin(for state: ThemeRenderState, appearance: ColorScheme) -> ColorScheme {
    guard !state.dots.isEmpty else { return appearance }
    var environment = EnvironmentValues()
    environment.colorScheme = appearance
    let base = Color.lensCanvas.resolve(in: environment)
    let canvas = SIMD3(Double(base.red), Double(base.green), Double(base.blue))
    let tint = state.dots.map { ThemeCanvasComposer.rgb(ofHex: $0.hex) }
      .reduce(SIMD3<Double>.zero, +) / Double(state.dots.count)
    let wash = ThemeCanvasComposer.blend(tint, canvas, weight: 0.2 + 0.55 * state.seedTheme.intensity)
    let lightInk = ThemeCanvasComposer.contrastRatio(wash, SIMD3(repeating: 1))
    let darkInk = ThemeCanvasComposer.contrastRatio(wash, .zero)
    return lightInk > darkInk ? .dark : .light
  }
}

private struct PersistenceStatusBanner: View {
  let mode: PersistenceMode
  let onAction: () -> Void

  var body: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Image(systemName: "externaldrive.badge.exclamationmark")
        .foregroundStyle(.orange)

      VStack(alignment: .leading, spacing: AppLayout.Padding.xxs) {
        Text(mode.title)
          .font(.appBody)
          .fontWeight(.semibold)
        Text(mode.message)
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .lineLimit(2)
      }

      Spacer(minLength: AppLayout.Padding.md)

      if let actionTitle = mode.actionTitle {
        Button(actionTitle, action: onAction)
          .buttonStyle(.lensQuiet)
          .allowsWindowActivationEvents(false)
      }
    }
    .padding(.horizontal, AppLayout.Padding.md)
    .padding(.vertical, AppLayout.Padding.sm)
    .background(Color.orange.opacity(0.1))
    .overlay(alignment: .bottom) {
      Divider()
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("persistenceSafeModeBanner")
  }
}

private struct FloatingContentCard: ViewModifier {
  let isActive: () -> Bool
  let shape: RoundedRectangle

  func body(content: Content) -> some View {
    let active = isActive()
    content
      .background(active ? Color.lensBackgroundDefault : .clear, in: shape)
      .overlay(shape.strokeBorder(active ? Color.lensBorderDefault : .clear, lineWidth: 0.5))
      .shadow(color: .black.opacity(active ? 0.06 : 0), radius: 4, x: 0, y: 1)
  }
}
