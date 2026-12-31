import AppFeature
import AppKit
import CollectionsFeature
import CommandBarFeature
import ComposableArchitecture
import Foundation
import LensCoreKit
import LensFoundation
import LensPersistence
import ProxyEngine
import RulesFeature
import SpaceAccessClient
import ToastUI

extension AppState {
  func toggleProxy() async {
    do {
      if isProxyRunning {
        try await stopProxyAndRecording()
        tellOfCapture(String(localized: "Proxy stopped"))
      } else {
        try await startProxyAndCapture()
        tellOfCapture(String(localized: "Proxy started"))
      }
    } catch {
      proxyStartError = ProxyStartError(from: error, port: proxyConfiguration.port)
      bringMainWindowForward()
    }
  }

  private func stopProxyAndRecording() async throws {
    if captureRecorder.isRecording {
      await stopRecording()
    }
    try await stopProxy(disableSystemProxy: !usesDirectProxyForDebugVerification)
  }

  private func startProxyAndCapture() async throws {
    isStarting = true
    defer { isStarting = false }
    try await startProxy(
      followsMacRouting: !usesDirectProxyForDebugVerification,
      performPostStartSideEffects: true,
      resumesCapture: true,
    )
    @Dependency(\.defaultAppStorage) var defaults
    if !defaults.bool(forKey: "hasShownDeviceSetup") {
      defaults.set(true, forKey: "hasShownDeviceSetup")
      defaults.set(true, forKey: "deviceStatusCardExpanded")
    }
  }

  private var usesDirectProxyForDebugVerification: Bool {
    #if DEBUG
    ProcessInfo.processInfo.environment["LENS_DIRECT_PROXY"] == "1"
    #else
    false
    #endif
  }
}

extension AppState {
  var isCapturePaused: Bool {
    isProxyRunning && trafficMirror.isPaused
  }

  func proxyMenuItemSelected() {
    guard !isOnboarding, !isStarting else { return }
    Task { await toggleProxy() }
  }

  func pauseMenuItemSelected() {
    if !isKeyHeldDown {
      pauseCommandChosen()
    }
  }

  private func pauseCommandChosen() {
    guard !isOnboarding, isProxyRunning else { return }
    let isPausing = !isCapturePaused
    core.setCapturePaused(isPausing)
    tellOfCapture(isPausing ? String(localized: "Capture paused") : String(localized: "Capture resumed"))
  }

  func recordMenuItemSelected() {
    if !isKeyHeldDown {
      recordCommandChosen()
    }
  }

  private func recordCommandChosen() {
    guard !isOnboarding, !isMainWindowCovered else { return }
    if captureRecorder.isRecording {
      isManagingSpaces = false
      bringMainWindowForward()
      Task { await stopRecording() }
    } else {
      beginRecordingSetup()
      bringMainWindowForward()
    }
  }

  func startRecordingButtonTapped(_ metadata: CaptureMetadata) async {
    isSettingUpRecording = false
    guard takesSessions() else { return }
    if !isProxyRunning {
      await toggleProxy()
      guard isProxyRunning, takesSessions() else { return }
    }
    startRecording(metadata)
    tellOfCapture(String(localized: "Recording started"))
  }

  var isOnboarding: Bool {
    mainWindow?.alphaValue == 0
  }

  private func tellOfCapture(_ message: String) {
    let isShown = isSidebarInSight?() == true || selectedSidebarSection.trafficPage != nil
    guard !isShown || isManagingSpaces || !isMainWindowInFront else { return }
    ToastCenter.shared.show(message, topic: .capture)
  }
}

extension AppState {
  func captureCommands() -> [AppCommand] {
    var commands = [AppCommand]()
    if !isStarting {
      commands.append(AppCommand(command: Command(
        id: "proxy.toggle",
        title: isProxyRunning ? "Stop Proxy" : "Start Proxy",
        kind: .action,
        symbol: isProxyRunning ? "stop.fill" : "play.fill",
        keywords: isProxyRunning ? [] : ["capture", "listen"],
        isSuggested: true,
      )) { [weak self] in await self?.toggleProxy() })
    }
    if isProxyRunning {
      commands.append(AppCommand(command: Command(
        id: "capture.pause",
        title: isCapturePaused ? "Resume Capture" : "Pause Capture",
        kind: .action,
        symbol: isCapturePaused ? "play.fill" : "pause.fill",
        shortcut: "⌥⌘P",
        keywords: ["pause", "resume", "traffic"],
      )) { [weak self] in self?.pauseCommandChosen() })
    }
    let isRecording = captureRecorder.isRecording
    commands.append(AppCommand(command: Command(
      id: "capture.record",
      title: isRecording ? "Stop Recording" : "Start Recording…",
      kind: .action,
      symbol: isRecording ? "stop.fill" : "record.circle",
      shortcut: "⇧⌘R",
      keywords: ["session", "record", "save"],
    )) { [weak self] in self?.recordCommandChosen() })
    return commands
  }

  func newItemCommands() -> [AppCommand] {
    guard canEditSpace else { return [] }
    return [
      AppCommand(command: Command(
        id: "rule.new",
        title: "New Rule",
        kind: .action,
        symbol: "slider.horizontal.3",
        shortcut: "⇧⌘N",
        keywords: ["add", "map local", "rewrite", "breakpoint", "mock"],
      )) { [weak self] in self?.newRuleCommandChosen() },
      AppCommand(command: Command(
        id: "collection.new",
        title: "New Collection",
        kind: .action,
        symbol: "folder.badge.plus",
        keywords: ["add", "request"],
      )) { [weak self] in self?.newCollectionCommandChosen() },
    ]
  }

  var canMakeNewItems: Bool {
    canEditSpace && !isMainWindowCovered
  }

  private var canEditSpace: Bool {
    spaceAccess(for: activeSpaceId).canPersistWorkspaceChanges
  }

  func newRuleMenuItemSelected() {
    guard !isKeyHeldDown else { return }
    newItemMenuItemSelected(newRuleCommandChosen)
  }

  func newCollectionMenuItemSelected() {
    newItemMenuItemSelected(newCollectionCommandChosen)
  }

  private func newItemMenuItemSelected(_ makeItem: @escaping @MainActor () -> Void) {
    guard !isOnboarding, canMakeNewItems else { return }
    guard isNamingInCollections else {
      makeItem()
      bringMainWindowForward()
      return
    }
    mainWindow?.makeFirstResponder(nil)
    Task {
      for _ in 0 ..< 20 where isNamingInCollections {
        try? await Task.sleep(for: .milliseconds(10))
      }
      guard canMakeNewItems else { return }
      makeItem()
      bringMainWindowForward()
    }
  }

  private var isNamingInCollections: Bool {
    selectedSidebarSection == .collections && appStore.collections.collectionEditor?.isSaving == false
  }

  private func newRuleCommandChosen() {
    uncoverPage()
    selectedSidebarSection = .rules
    appStore.send(.rules(.addTapped))
  }

  private func newCollectionCommandChosen() {
    uncoverPage()
    selectedSidebarSection = .collections
    appStore.send(.collections(.newCollectionButtonTapped))
  }
}
