import AlertUI
import AppKit
import CommandBarFeature
import ComposableArchitecture
import LensFoundation
import SwiftUI
import WhatsNewUI

enum WhatsNewLaunch {
  static let lastSeenKey = "lastSeenWhatsNewVersion"

  static var currentVersion: String {
    #if DEBUG
    if let version = ProcessInfo.processInfo.environment["LENS_WHATS_NEW_VERSION"] {
      return version
    }
    #endif
    return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
  }

  static var latestRelease: WhatsNewRelease? {
    WhatsNewSchedule.latestRelease(upTo: currentVersion, in: WhatsNewReleases.all)
  }

  private(set) static var pending: WhatsNewRelease?
  private static var hasDecided = false

  static func decideIfNeeded(defaults: UserDefaults = .standard) {
    guard !hasDecided, decidesAtLaunch else { return }
    hasDecided = true
    let wasSetUp = defaults.bool(forKey: "hasCompletedProxySetup") || defaults.bool(forKey: "hasCompletedOnboarding")
    let decision = WhatsNewSchedule.launchDecision(
      lastSeen: defaults.string(forKey: lastSeenKey),
      wasSetUpBeforeLaunch: wasSetUp,
      currentVersion: currentVersion,
      releases: WhatsNewReleases.all,
    )
    switch decision {
    case .nothing:
      break
    case let .record(version):
      defaults.set(version, forKey: lastSeenKey)
    case let .show(version):
      pending = WhatsNewReleases.all.first { $0.version == version }
    }
  }

  static func shown(defaults: UserDefaults = .standard) {
    guard pending != nil else { return }
    pending = nil
    defaults.set(currentVersion, forKey: lastSeenKey)
  }

  private static var decidesAtLaunch: Bool {
    let environment = ProcessInfo.processInfo.environment
    guard environment["XCTestConfigurationFilePath"] == nil else { return false }
    #if DEBUG
    if environment["LENS_WHATS_NEW_VERSION"] != nil {
      return true
    }
    return environment["LENS_TEST_ISOLATION"] != "1" && environment["LENS_FIGMA_CAPTURE"] != "1"
    #else
    return true
    #endif
  }
}

struct WhatsNewHost: ViewModifier {
  @Environment(AppState.self) private var appState
  @State private var shownRelease: WhatsNewRelease?
  @State private var opensByItself = false

  var window: NSWindow?
  var isMainWindowRevealed: Bool
  var isOnboardingPresented: () -> Bool
  var isPrivacyNoticePending: Bool

  func body(content: Content) -> some View {
    let release = shownRelease
    content
      .lensDialog(
        isPresented: $shownRelease.isPresented,
        opensByItself: opensByItself,
        onEscape: continueButtonTapped,
        onReturn: continueButtonTapped,
      ) {
        if let release {
          WhatsNewPanel(
            release: release,
            releaseNotesURL: WhatsNewReleases.releaseNotesURL,
            onShowMe: showMeButtonTapped,
            onContinue: continueButtonTapped,
          )
        }
      }
      .onChange(of: window, initial: true) {
        if window != nil {
          WhatsNewLaunch.decideIfNeeded()
        }
        presentIfPossible()
      }
      .onChange(of: isMainWindowRevealed) { presentIfPossible() }
      .onChange(of: isPrivacyNoticePending) { presentIfPossible() }
      .onChange(of: appState.isWhatsNewRequested) { presentIfPossible() }
      .onChange(of: isOverlayPresented) { presentIfPossible() }
      .onReceive(NotificationCenter.default.publisher(for: LensDialogPresence.didChangeNotification)) { _ in
        presentIfPossible()
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification)) { _ in
        presentIfPossible()
      }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
        presentIfPossible()
      }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
        presentIfPossible()
      }
  }

  private var isOverlayPresented: Bool {
    appState.commandBarStore.isPresented || appState.isEditingTheme || appState.isManagingSpaces
  }

  private func presentIfPossible() {
    guard shownRelease == nil else {
      appState.isWhatsNewRequested = false
      return
    }
    let isRequested = appState.isWhatsNewRequested
    guard isRequested || WhatsNewLaunch.pending != nil else { return }
    guard let window else { return }
    let gate = WhatsNewGate(
      isOnboardingPresented: isOnboardingPresented(),
      isMainWindowShown: isMainWindowRevealed && window.isVisible && !window.isMiniaturized,
      isAppActive: NSApp.isActive,
      isDialogPresented: LensDialogPresence.isPresenting(in: window),
      hasSheet: window.attachedSheet != nil,
      isOverlayPresented: isOverlayPresented,
      isPrivacyNoticePending: isPrivacyNoticePending,
    )
    if isRequested, gate.blocker == .onboarding {
      appState.isWhatsNewRequested = false
    }
    guard gate.canPresent else { return }
    let release = isRequested ? WhatsNewLaunch.latestRelease : WhatsNewLaunch.pending
    appState.isWhatsNewRequested = false
    guard let release else { return }
    opensByItself = !isRequested
    shownRelease = release
    AppTelemetry.track(.whatsNew(manual: isRequested))
    WhatsNewLaunch.shown()
  }

  private func continueButtonTapped() {
    shownRelease = nil
  }

  private func showMeButtonTapped(_ destination: WhatsNewDestination) {
    AppTelemetry.track(.feature(destination))
    shownRelease = nil
    appState.selectedSidebarSection =
      switch destination {
      case .traffic: .allTraffic
      case .collections: .collections
      case .rules: .rules
      }
  }
}
