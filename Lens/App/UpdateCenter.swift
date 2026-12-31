import AlertUI
import AppKit
import LensCoreKit
import Observation
import Sparkle
import SwiftUI
import UpdaterClient

@Observable
final class UpdateCenter: NSObject {
  static let shared: UpdateCenter = .init(panel: AlertPanel())

  enum Phase {
    case idle
    case permission((SUUpdatePermissionResponse) -> Void)
    case checking(() -> Void)
    case offer(AvailableUpdate, (SPUUserUpdateChoice) -> Void)
    case information(URL?, (SPUUserUpdateChoice) -> Void)
    case downloading(cancel: (() -> Void)?)
    case extracting
    case restarting(retry: (() -> Void)?)
    case result(title: String, message: String, acknowledge: () -> Void)
  }

  private(set) var phase: Phase = .idle
  private(set) var version = ""
  private(set) var progress: Double?
  private(set) var preferences: UpdatePreferences = .init()
  private enum Presentation {
    case hidden
    case window
    case panel
    case whenActive
  }

  private var presentation: Presentation = .hidden
  private(set) var opensByItself = false
  private(set) var confirmsRecording = false

  var showsWindowDialog: Bool {
    presentation == .window
  }

  var showsDialog: Bool {
    presentation == .window || presentation == .panel
  }

  @ObservationIgnored private weak var updater: SPUUpdater?
  @ObservationIgnored private weak var appState: AppState?
  @ObservationIgnored private let panel: AlertPanel?
  @ObservationIgnored private var expected: UInt64 = 0
  @ObservationIgnored private var received: UInt64 = 0
  @ObservationIgnored private var installsOnQuit = false
  @ObservationIgnored private var cycle: UUID = .init()
  @ObservationIgnored private weak var window: NSWindow?
  @ObservationIgnored private var reporter: UUID?
  @ObservationIgnored private var sidebarOpen = false
  @ObservationIgnored private var hasSidebarReport = false

  init(panel: AlertPanel? = nil) {
    self.panel = panel
    super.init()
    readPreferences()
    #if DEBUG
    if let forced = Self.forcedUpdate, panel != nil {
      phase = .offer(forced) { _ in }
    }
    #endif
  }

  func start(_ updater: SPUUpdater, appState: AppState) {
    self.updater = updater
    self.appState = appState
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(showDeferredUpdate),
      name: NSApplication.didBecomeActiveNotification,
      object: nil,
    )
    do {
      try updater.start()
    } catch {
      show(error, opensByItself: true) {
      }
    }
  }

  var hasSession: Bool {
    if case .idle = phase {
      return false
    }
    return true
  }

  var available: AvailableUpdate? {
    guard !showsDialog, case let .offer(update, _) = phase else { return nil }
    return update
  }

  @discardableResult
  func readPreferences() -> UpdatePreferences {
    let settings = SPUUpdaterSettings(hostBundle: .main)
    let saved = UpdatePreferences(
      checksAutomatically: settings.automaticallyChecksForUpdates,
      downloadsAutomatically: settings.automaticallyDownloadsUpdates,
    )
    if preferences != saved {
      preferences = saved
    }
    return saved
  }

  func setPreferences(_ preferences: UpdatePreferences) {
    let settings = SPUUpdaterSettings(hostBundle: .main)
    settings.automaticallyChecksForUpdates = preferences.checksAutomatically
    settings.automaticallyDownloadsUpdates = preferences.downloadsAutomatically
    self.preferences = preferences
  }

  func reportSidebar(isOpen: Bool, in window: NSWindow, reporter: UUID, leaving: Bool = false) {
    if leaving {
      guard self.window === window, self.reporter == reporter else { return }
      self.window = nil
      self.reporter = nil
      sidebarOpen = false
      if showsWindowDialog {
        hideDialog()
      }
      return
    }
    let firstReport = !hasSidebarReport
    hasSidebarReport = true
    self.window = window
    self.reporter = reporter
    sidebarOpen = isOpen
    if firstReport, !isOpen, available != nil {
      presentScheduledUpdate()
    }
  }

  var canShowNotice: Bool {
    guard hasSidebarReport else { return true }
    guard sidebarOpen, let window else { return false }
    return window.isVisible || window.isMiniaturized || NSApp.isHidden
  }

  private func hideDialog() {
    panel?.dismiss()
    presentation = .hidden
    opensByItself = false
    confirmsRecording = false
  }

  private func showDialog(opensByItself: Bool) {
    guard hasSession else { return }
    if showsWindowDialog, let window, window.isVisible {
      window.makeKeyAndOrderFront(nil)
      return
    }
    if presentation == .panel {
      return
    }
    self.opensByItself = opensByItself
    if let window, window.isVisible, window.attachedSheet == nil, !LensDialogPresence.isPresenting(in: window) {
      presentation = .window
      window.makeKeyAndOrderFront(nil)
    } else {
      presentation = .panel
      panel?.presentDialog(opensByItself: opensByItself, onEscape: cancel) { UpdateDialog(center: self) }
    }
  }

  private func show(_ error: any Error, opensByItself: Bool, acknowledge: @escaping () -> Void) {
    confirmsRecording = false
    let detail = [error.localizedDescription, (error as NSError).localizedRecoverySuggestion]
      .compactMap(\.self).joined(separator: " ")
    phase = .result(title: String(localized: "Couldn’t Update Lens"), message: detail, acknowledge: acknowledge)
    showDialog(opensByItself: opensByItself)
  }

  func checkForUpdates() {
    if hasSession {
      showUpdateInFocus()
    } else {
      updater?.checkForUpdates()
    }
  }

  func offer(version: String, ready: Bool, scheduled: Bool, reply: @escaping (SPUUserUpdateChoice) -> Void) {
    self.version = version
    progress = nil
    phase = .offer(AvailableUpdate(version: version, isReadyToInstall: ready), reply)
    if !scheduled || showsDialog {
      showUpdateInFocus()
    } else if !canShowNotice {
      presentScheduledUpdate()
    }
  }

  private func presentScheduledUpdate() {
    if updater != nil, !NSApp.isActive {
      presentation = .whenActive
    } else {
      showDialog(opensByItself: true)
    }
  }

  @objc
  private func showDeferredUpdate() {
    guard presentation == .whenActive else { return }
    if canShowNotice, available != nil {
      presentation = .hidden
    } else {
      showDialog(opensByItself: true)
    }
  }

  func answerPermission(_ enabled: Bool) {
    guard case let .permission(reply) = phase else { return }
    dismissUpdateInstallation()
    reply(SUUpdatePermissionResponse(automaticUpdateChecks: enabled, sendSystemProfile: false))
    readPreferences()
  }

  func cancel() {
    if confirmsRecording {
      confirmsRecording = false
      return
    }
    switch phase {
    case .permission:
      answerPermission(false)

    case let .checking(cancel), let .downloading(.some(cancel)), let .result(_, _, cancel):
      dismissUpdateInstallation()
      cancel()

    case .offer where installsOnQuit:
      // Sparkle: the install-on-quit handler stays valid until the update cycle ends.
      hideDialog()

    case let .offer(_, reply), let .information(_, reply):
      dismissUpdateInstallation()
      reply(.dismiss)

    case .extracting, .downloading, .restarting:
      hideDialog()

    case .idle:
      break
    }
  }

  func returnPressed() async {
    switch phase {
    case .result:
      cancel()

    case _ where opensByItself:
      break

    case .permission:
      answerPermission(true)

    case .offer, .restarting(.some):
      await accept()

    case let .information(url, _) where url?.scheme == "https":
      await accept()

    case .idle, .checking, .information, .downloading, .extracting, .restarting:
      break
    }
  }

  func accept() async {
    if case let .information(url, _) = phase {
      if let url, url.scheme == "https" {
        NSWorkspace.shared.open(url)
      }
      cancel()
      return
    }
    if case let .restarting(.some(retry)) = phase {
      phase = .restarting(retry: nil)
      retry()
      return
    }
    let result = await install(stopsRecording: confirmsRecording, appState: appState)
    confirmsRecording = result == .recordingInProgress
  }

  func install(stopsRecording: Bool, appState: AppState?) async -> UpdateInstallStart {
    guard case let .offer(update, reply) = phase else { return .started }
    let recording = update.isReadyToInstall && appState?.captureRecorder.isRecording == true
    if recording, !stopsRecording {
      return .recordingInProgress
    }
    #if DEBUG
    if Self.forcedUpdate != nil, panel != nil {
      return .started
    }
    #endif
    confirmsRecording = false
    progress = nil
    phase = update.isReadyToInstall ? .restarting(retry: nil) : .downloading(cancel: nil)
    showUpdateInFocus()
    if update.isReadyToInstall, let appState {
      let current = cycle
      if recording {
        await appState.stopRecording()
      }
      guard current == cycle else { return .started }
      _ = await appState.disableSystemProxy()
      guard current == cycle else { return .started }
    }
    reply(.install)
    return .started
  }

  #if DEBUG
  private static var forcedUpdate: AvailableUpdate? {
    switch ProcessInfo.processInfo.environment["LENS_UPDATE_NOTICE"] {
    case "available": AvailableUpdate(version: "9.9.9", isReadyToInstall: false)
    case "ready": AvailableUpdate(version: "9.9.9", isReadyToInstall: true)
    default: nil
    }
  }
  #endif
}

extension UpdateCenter: SPUUserDriver {
  func showUpdateInFocus() {
    showDialog(opensByItself: false)
  }

  func show(_: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
    phase = .permission(reply)
    showDialog(opensByItself: true)
  }

  func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
    phase = .checking(cancellation)
    showUpdateInFocus()
  }

  func showUpdateFound(
    with item: SUAppcastItem,
    state: SPUUserUpdateState,
    reply: @escaping (SPUUserUpdateChoice) -> Void,
  ) {
    if item.isInformationOnlyUpdate {
      version = item.displayVersionString
      phase = .information(item.infoURL, reply)
      if state.userInitiated {
        showUpdateInFocus()
      } else {
        presentScheduledUpdate()
      }
      return
    }
    offer(version: item.displayVersionString, ready: state.stage == .installing, scheduled: !state.userInitiated, reply: reply)
  }

  func showUpdateReleaseNotes(with _: SPUDownloadData) {
  }

  func showUpdateReleaseNotesFailedToDownloadWithError(_: any Error) {
  }

  func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
    phase = .result(
      title: error.localizedDescription,
      message: (error as NSError).localizedRecoverySuggestion ?? "",
      acknowledge: acknowledgement,
    )
    showUpdateInFocus()
  }

  func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
    show(error, opensByItself: !showsDialog, acknowledge: acknowledgement)
  }

  func showDownloadInitiated(cancellation: @escaping () -> Void) {
    expected = 0
    received = 0
    progress = nil
    phase = .downloading(cancel: cancellation)
    showUpdateInFocus()
  }

  func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
    expected = length
    showDownloadDidReceiveData(ofLength: 0)
  }

  func showDownloadDidReceiveData(ofLength length: UInt64) {
    guard case .downloading = phase else { return }
    received += min(length, UInt64.max - received)
    progress = expected > 0 ? min(1, Double(received) / Double(expected)) : nil
  }

  func showDownloadDidStartExtractingUpdate() {
    progress = nil
    phase = .extracting
  }

  func showExtractionReceivedProgress(_ progress: Double) {
    guard case .extracting = phase else { return }
    self.progress = min(1, max(0, progress))
  }

  func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
    offer(version: version, ready: true, scheduled: !showsDialog, reply: reply)
  }

  func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication retry: @escaping () -> Void) {
    phase = .restarting(retry: terminated ? nil : retry)
  }

  func showUpdateInstalledAndRelaunched(_: Bool, acknowledgement: @escaping () -> Void) {
    dismissUpdateInstallation()
    acknowledgement()
  }

  func dismissUpdateInstallation() {
    cycle = UUID()
    phase = .idle
    installsOnQuit = false
    progress = nil
    version = ""
    hideDialog()
  }
}

extension UpdateCenter: SPUUpdaterDelegate {
  // Sparkle: automatic downloads never call SPUUserDriver.
  func updater(_: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with _: NSMutableURLRequest) {
    guard !hasSession else { return }
    version = item.displayVersionString
    phase = .downloading(cancel: nil)
  }

  func updater(_: SPUUpdater, didDownloadUpdate _: SUAppcastItem) {
    if case .downloading(nil) = phase {
      showDownloadDidStartExtractingUpdate()
    }
  }

  func updater(
    _: SPUUpdater,
    willInstallUpdateOnQuit item: SUAppcastItem,
    immediateInstallationBlock install: @escaping () -> Void,
  ) -> Bool {
    installsOnQuit = true
    offer(version: item.displayVersionString, ready: true, scheduled: true) { choice in
      if choice == .install {
        install()
      }
    }
    return true
  }

  func updater(_: SPUUpdater, didFinishUpdateCycleFor _: SPUUpdateCheck, error: (any Error)?) {
    let wasVisible = showsDialog
    dismissUpdateInstallation()
    if wasVisible, let error {
      showUpdaterError(error, acknowledgement: {
      })
    }
  }
}
