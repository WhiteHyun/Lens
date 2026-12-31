import AlertUI
import AppFeature
import AppKit
import BreakpointQueueFeature
import CollectionsFeature
import CommandBarFeature
import ComposableArchitecture
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import ProxyEngine
import RuleEditorFeature
import RulesFeature
import SpaceAccessClient
import Testing
import ToastUI
import TrafficFeature
import WorkspaceStoreClient
@testable import Lens

@MainActor
struct CaptureCommandsTests {
  private func makeAppState(spaceAccess: SpaceAccessClient = .personal) throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return withDependencies {
      $0.date.now = Date()
      $0.uuid = UUIDGenerator { UUID() }
      $0[WorkspaceStoreClient.self] = .writing(to: persistence.database)
    } operation: {
      AppState(persistence: persistence, spaceAccess: spaceAccess, canStartProxy: { false })
    }
  }

  private func wait(until isDone: () -> Bool) async throws {
    for _ in 0 ..< 200 where !isDone() {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(isDone())
  }

  private func titles(_ appState: AppState) -> [String] {
    appState.captureCommands().map(\.command.title)
  }

  private func run(_ id: String, in appState: AppState) async throws {
    let commands = appState.captureCommands() + appState.newItemCommands()
    try await #require(commands.first { $0.command.id == id }).run()
  }

  @Test
  func `each command is named after what it does now, with its menu's key`() async throws {
    let appState = try makeAppState()
    #expect(titles(appState) == ["Start Proxy", "Start Recording…"])
    #expect(appState.captureCommands().map(\.command.shortcut) == [nil, "⇧⌘R"])

    appState.isProxyRunning = true
    defer { appState.isProxyRunning = false }
    #expect(titles(appState) == ["Stop Proxy", "Pause Capture", "Start Recording…"])
    #expect(appState.captureCommands().map(\.command.shortcut) == [nil, "⌥⌘P", "⇧⌘R"])

    appState.core.setCapturePaused(true)
    try await wait { appState.isCapturePaused }
    #expect(titles(appState) == ["Stop Proxy", "Resume Capture", "Start Recording…"])

    appState.startRecording(CaptureMetadata(name: "Checkout"))
    #expect(titles(appState) == ["Stop Proxy", "Resume Capture", "Stop Recording"])
    await appState.stopRecording()
  }

  @Test
  func `words for capturing don't find the command that stops it`() throws {
    let appState = try makeAppState()
    let found = { (query: String) in
      CommandMatcher.sections(
        for: query,
        in: appState.captureCommands().map(\.command),
        recents: ["proxy.toggle"],
      ).flatMap(\.commands).map(\.title)
    }
    #expect(found("capture") == ["Start Proxy"])
    #expect(found("record") == ["Start Recording…"])

    appState.isProxyRunning = true
    defer { appState.isProxyRunning = false }
    #expect(found("capture") == ["Pause Capture"])
    #expect(found("record") == ["Start Recording…"])
    #expect(found("stop").first == "Stop Proxy")
  }

  @Test
  func `a proxy that is starting can't be started or stopped`() throws {
    let appState = try makeAppState()
    appState.isStarting = true
    defer { appState.isStarting = false }
    #expect(titles(appState) == ["Start Recording…"])
  }

  @Test
  func `a stopped proxy has no capture to pause, though it was paused when it stopped`() async throws {
    let appState = try makeAppState()
    appState.core.setCapturePaused(true)
    try await wait { appState.trafficMirror.isPaused }
    #expect(!appState.isCapturePaused)

    appState.pauseMenuItemSelected()
    try await Task.sleep(for: .milliseconds(50))
    #expect(appState.trafficMirror.isPaused)
  }

  @Test
  func `pausing pauses and resuming goes on, from the menu and from the command bar`() async throws {
    let appState = try makeAppState()
    appState.isProxyRunning = true
    defer { appState.isProxyRunning = false }

    appState.pauseMenuItemSelected()
    try await wait { appState.isCapturePaused }
    try await run("capture.pause", in: appState)
    try await wait { !appState.isCapturePaused }
  }

  @Test
  func `a proxy that doesn't start says why in the main window, whatever page it is on`() async throws {
    let appState = try makeAppState()
    appState.selectedSidebarSection = .rules

    try await run("proxy.toggle", in: appState)
    #expect(appState.proxyStartError?.message.isEmpty == false)
    #expect(!appState.isStarting)
    #expect(!appState.isProxyRunning)
    #expect(appState.selectedSidebarSection == .rules)
  }

  @Test
  func `Start Recording asks for the session first, and starting it needs a proxy`() async throws {
    let appState = try makeAppState()
    appState.recordMenuItemSelected()
    #expect(appState.isSettingUpRecording)
    #expect(!appState.captureRecorder.isRecording)

    await appState.startRecordingButtonTapped(CaptureMetadata(name: "Checkout"))
    #expect(!appState.isSettingUpRecording)
    #expect(!appState.captureRecorder.isRecording)
    #expect(appState.proxyStartError != nil)
  }

  @Test
  func `a Team Space that comes under the form takes neither a recording nor a session`() async throws {
    let appState = try makeAppState()
    appState.isProxyRunning = true
    defer { appState.isProxyRunning = false }
    let refusals = { ToastCenter.shared.queue.toasts.filter { $0.message == "Team Spaces don’t keep sessions" } }
    let dismissRefusals = {
      for toast in refusals() {
        ToastCenter.shared.dismiss(toast.id)
      }
    }
    defer { dismissRefusals() }
    appState.recordMenuItemSelected()
    #expect(appState.isSettingUpRecording)
    appState.teamSpaces = [
      TeamState(id: appState.activeSpaceId, name: "Squad", role: .editor, revision: 1, latest: 0, document: nil, members: nil)
    ]
    await appState.startRecordingButtonTapped(CaptureMetadata(name: "Checkout"))
    #expect(!appState.isSettingUpRecording)
    #expect(!appState.captureRecorder.isRecording)
    #expect(!refusals().isEmpty)

    dismissRefusals()
    appState.isSavingCapture = true
    await appState.commitCaptureSave(CaptureMetadata(name: "Checkout"))
    #expect(!refusals().isEmpty)
    #expect(appState.captureRunLibrary.lastError == nil)

    dismissRefusals()
    appState.recordMenuItemSelected()
    #expect(!appState.isSettingUpRecording)
    #expect(!refusals().isEmpty)
  }

  @Test
  func `Stop Recording saves the session and shows it, from any page`() async throws {
    let appState = try makeAppState()
    appState.isProxyRunning = true
    defer { appState.isProxyRunning = false }
    await appState.startRecordingButtonTapped(CaptureMetadata(name: "Checkout"))
    try #require(appState.captureRecorder.isRecording)

    appState.selectedSidebarSection = .rules
    appState.isManagingSpaces = true
    appState.recordMenuItemSelected()
    try await wait { !appState.captureRecorder.isRecording }
    try await wait { appState.selectedSidebarSection == .sessions }
    #expect(!appState.isManagingSpaces)
    #expect(!appState.isSettingUpRecording)
  }

  @Test
  func `a sheet over the main window is answered before a recording is set up`() throws {
    let appState = try makeAppState()
    let window = MainWindowDouble()
    appState.mainWindow = window

    window.hasSheet = true
    appState.recordMenuItemSelected()
    #expect(!appState.isSettingUpRecording)
    window.hasSheet = false
    appState.recordMenuItemSelected()
    #expect(appState.isSettingUpRecording)
  }

  @Test
  func `a toast speaks up only where nothing in front shows the capture, and the next one takes its place`() async throws {
    let appState = try makeAppState()
    let window = MainWindowDouble()
    appState.mainWindow = window
    appState.isProxyRunning = true
    defer { appState.isProxyRunning = false }
    let toasts = { ToastCenter.shared.queue.toasts.filter { $0.message.hasPrefix("Capture ") } }

    appState.isSidebarInSight = { true }
    appState.selectedSidebarSection = .rules
    appState.pauseMenuItemSelected()
    try await wait { appState.isCapturePaused }
    appState.isSidebarInSight = { false }
    appState.selectedSidebarSection = .allTraffic
    appState.pauseMenuItemSelected()
    try await wait { !appState.isCapturePaused }
    #expect(toasts().isEmpty)

    for page in [SidebarSection.rules, .collections] {
      appState.selectedSidebarSection = page
      appState.pauseMenuItemSelected()
      let paused = try #require(toasts().first, "\(page)")
      #expect(paused.message == "Capture paused")
      try await wait { appState.isCapturePaused }
      appState.pauseMenuItemSelected()
      #expect(toasts().map(\.message) == ["Capture resumed"])
      #expect(toasts().map(\.id) == [paused.id])
      ToastCenter.shared.dismiss(paused.id)
      try await wait { !appState.isCapturePaused }
    }

    appState.selectedSidebarSection = .allTraffic
    window.isInFront = false
    appState.pauseMenuItemSelected()
    let behind = try #require(toasts().first)
    #expect(behind.message == "Capture paused")
    ToastCenter.shared.dismiss(behind.id)
  }

  @Test
  func `a toast speaks up while the Spaces manager covers the status card and the page`() throws {
    let appState = try makeAppState()
    let window = MainWindowDouble()
    appState.mainWindow = window
    appState.isProxyRunning = true
    defer { appState.isProxyRunning = false }
    for toast in ToastCenter.shared.queue.toasts {
      ToastCenter.shared.dismiss(toast.id)
    }

    appState.isSidebarInSight = { true }
    appState.selectedSidebarSection = .allTraffic
    appState.isManagingSpaces = true
    appState.pauseMenuItemSelected()
    let paused = try #require(ToastCenter.shared.queue.toasts.first)
    #expect(paused.message == "Capture paused")
    ToastCenter.shared.dismiss(paused.id)
  }

  @Test
  func `New Rule asks for the kind on the Rules page, and shows its key on every page`() async throws {
    let appState = try makeAppState()
    let command = { appState.newItemCommands().first { $0.command.id == "rule.new" }?.command }
    #expect(command()?.title == "New Rule")
    #expect(command()?.shortcut == "⇧⌘N")

    appState.isManagingSpaces = true
    try await run("rule.new", in: appState)
    #expect(appState.selectedSidebarSection == .rules)
    #expect(!appState.isManagingSpaces)
    #expect(appState.appStore.rules.newRuleKind != nil)
    #expect(command()?.shortcut == "⇧⌘N")
  }

  @Test
  func `New Collection waits for its name in Collections`() async throws {
    let appState = try makeAppState()
    appState.isManagingSpaces = true

    try await run("collection.new", in: appState)
    #expect(appState.selectedSidebarSection == .collections)
    #expect(!appState.isManagingSpaces)
    #expect(appState.appStore.collections.collectionEditor?.mode == .create)
  }

  @Test
  func `a Space that can only be read offers neither`() throws {
    let appState = try makeAppState(
      spaceAccess: SpaceAccessClient(access: { _ in .viewer }, requestRefresh: { _ in })
    )
    #expect(appState.newItemCommands().isEmpty)
    #expect(!appState.canMakeNewItems)

    appState.newRuleMenuItemSelected()
    appState.newCollectionMenuItemSelected()
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(appState.appStore.rules.newRuleKind == nil)
    #expect(appState.appStore.collections.collectionEditor == nil)
  }

  @Test(arguments: [SidebarSection.allTraffic, .rules, .sessions, .collections])
  func `File makes a rule and a collection from any page, and opens a closed main window`(page: SidebarSection) throws {
    let appState = try makeAppState()
    var opened = 0
    appState.openMainWindow = { opened += 1 }
    appState.selectedSidebarSection = page
    #expect(appState.canMakeNewItems)

    appState.newRuleMenuItemSelected()
    #expect(appState.selectedSidebarSection == .rules)
    #expect(appState.appStore.rules.newRuleKind != nil)
    #expect(opened == 1)

    appState.selectedSidebarSection = page
    appState.newCollectionMenuItemSelected()
    #expect(appState.selectedSidebarSection == .collections)
    #expect(appState.appStore.collections.collectionEditor?.mode == .create)
    #expect(opened == 2)
  }

  @Test
  func `a collection's name being typed is saved before File makes a new one`() async throws {
    let appState = try makeAppState()
    appState.selectedSidebarSection = .collections
    appState.newCollectionMenuItemSelected()
    let named = try #require(appState.appStore.collections.collectionEditor?.id)

    appState.newCollectionMenuItemSelected()
    await appState.appStore.send(.collections(.collectionNameCommitted(id: named, name: "Orders"))).finish()
    try await wait { appState.appStore.collections.collectionEditor.map { $0.id != named } == true }
    #expect(appState.appStore.collections.collectionEditor?.mode == .create)
    #expect(appState.appStore.collections.selection == .collection(named))
  }

  @Test
  func `⇧⌘N closes what lies over the pages, as choosing a page does`() throws {
    let appState = try makeAppState()
    appState.toggleCommandBar()
    appState.isManagingSpaces = true
    appState.appStore.send(.traffic(.queue(.openRequested(orderedIds: [UUID()]))))
    try #require(appState.commandBarStore.isPresented)
    try #require(appState.appStore.traffic.queue.isPresented)

    appState.newRuleMenuItemSelected()
    #expect(!appState.commandBarStore.isPresented)
    #expect(!appState.isManagingSpaces)
    #expect(!appState.appStore.traffic.queue.isPresented)
    #expect(appState.appStore.rules.newRuleKind != nil)
  }

  @Test
  func `a sheet over the main window turns both off, and the menu hears that it came`() async throws {
    let appState = try makeAppState()
    let window = MainWindowDouble()
    appState.mainWindow = window
    let isMenuStale = LockIsolated(false)
    withObservationTracking {
      _ = appState.canMakeNewItems
    } onChange: {
      isMenuStale.setValue(true)
    }

    window.hasSheet = true
    NotificationCenter.default.post(name: LensDialogPresence.didChangeNotification, object: window)
    try await wait { isMenuStale.value }
    #expect(!appState.canMakeNewItems)
    appState.newRuleMenuItemSelected()
    appState.newCollectionMenuItemSelected()
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(appState.appStore.rules.newRuleKind == nil)
    #expect(appState.appStore.collections.collectionEditor == nil)

    window.hasSheet = false
    appState.newRuleMenuItemSelected()
    #expect(appState.appStore.rules.newRuleKind != nil)
  }

  @Test
  func `dialogs and sheets are heard of, a turn after they come or go`() async throws {
    let center = NotificationCenter()
    let changes = DialogChanges(center: center)
    let names = [
      LensDialogPresence.didChangeNotification,
      NSWindow.willBeginSheetNotification,
      NSWindow.didEndSheetNotification,
    ]
    for (index, name) in names.enumerated() {
      center.post(name: name, object: nil)
      #expect(changes.count == index)
      try await wait { changes.count == index + 1 }
    }
  }

  @Test
  func `⇧⌘N asks before a new rule takes the place of an edited one`() async throws {
    let fixture = try await OpenRuleFixture()
    fixture.edit(name: "Checkout v2")
    let edited = try #require(fixture.rules.openRuleID)
    fixture.appState.selectedSidebarSection = .allTraffic

    fixture.appState.newRuleMenuItemSelected()
    #expect(fixture.appState.selectedSidebarSection == .rules)
    #expect(fixture.rules.newRuleKind != nil)
    fixture.send(.newRuleConfirmed)
    #expect(fixture.rules.exitQuestion != nil)
    #expect(fixture.rules.openRuleID == edited)
    #expect(fixture.rules.hasChanges)

    await fixture.send(.exitQuestion(.presented(.discard))).finish()
    #expect(fixture.rules.exitQuestion == nil)
    #expect(fixture.rules.openRuleID != edited)
    #expect(fixture.rules.editor != nil)
    #expect(fixture.savedNames == ["Checkout"])
  }
}
