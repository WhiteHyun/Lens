import AppFeature
import AppKit
import BreakpointQueueFeature
import CommandBarFeature
import ComposableArchitecture
import CustomDump
import Dependencies
import LensDatabase
import LensFoundation
import LensPersistence
import SessionsFeature
import SQLiteData
import Testing
import TrafficFeature
import WorkspaceChromeUI
@testable import Lens

@MainActor
struct PageKeysTests {
  @Test(arguments: WorkspacePage.allCases)
  func `a page's key brings the main window forward with it`(page: WorkspacePage) throws {
    let (appState, window, _) = try makeWindow()
    defer { window.close() }
    appState.selectedSidebarSection = page == .rules ? .allTraffic : .rules
    window.isInFront = false

    #expect(appState.goToPage(page))
    #expect(appState.selectedSidebarSection == SidebarSection(page))
    #expect(window.timesPutInFront == 1)

    window.isInFront = true
    #expect(appState.goToPage(page))
    #expect(window.timesPutInFront == 1)
  }

  @Test
  func `a host's traffic is All Traffic's page, and its key shows all of it again`() throws {
    let (appState, window, _) = try makeWindow()
    defer { window.close() }
    appState.selectedSidebarSection = .hostFilter("api.example.com")

    #expect(appState.pageKeyboard.page == .allTraffic)
    #expect(appState.goToPage(.allTraffic))
    #expect(appState.selectedSidebarSection == .allTraffic)
  }

  @Test
  func `without a main window the page waits for the next one`() throws {
    let appState = try AppState(persistence: PersistenceManager(database: LensDatabase.makeTemporary()))

    #expect(!appState.goToPage(.sessions))
    #expect(appState.selectedSidebarSection == .sessions)
  }

  @Test
  func `nothing changes behind onboarding or a sheet`() throws {
    let (appState, window, _) = try makeWindow()
    defer { window.close() }
    window.isInFront = false
    window.alphaValue = 0
    #expect(appState.goToPage(.rules))
    #expect(appState.selectedSidebarSection == .allTraffic)

    window.alphaValue = 1
    let sheet = NSWindow(contentRect: window.frame, styleMask: [.titled], backing: .buffered, defer: false)
    sheet.isReleasedWhenClosed = false
    window.beginSheet(sheet)
    #expect(appState.goToPage(.rules))
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(window.timesPutInFront == 0)

    window.endSheet(sheet)
    #expect(appState.goToPage(.rules))
    #expect(appState.selectedSidebarSection == .rules)
  }

  @Test
  func `a page's key closes what lies over the pages`() throws {
    let (appState, window, _) = try makeWindow()
    defer { window.close() }
    appState.isManagingSpaces = true
    #expect(appState.goToPage(.collections))
    #expect(!appState.isManagingSpaces)

    appState.selectedSidebarSection = .allTraffic
    appState.appStore.send(.traffic(.queue(.openRequested(orderedIds: [UUID()]))))
    #expect(appState.appStore.traffic.queue.isPresented)
    #expect(appState.goToPage(.allTraffic))
    #expect(!appState.appStore.traffic.queue.isPresented)
  }

  @Test
  func `the page before doesn't get the keyboard back from the command bar`() async throws {
    let (appState, window, field) = try makeWindow()
    defer { window.close() }
    window.makeFirstResponder(field)
    appState.commandRegistry.provide("test") { appState.pageCommands() }

    #expect(appState.toggleCommandBar())
    await appState.commandBarStore.send(.commandTapped("go.sessions")).finish()
    #expect(appState.selectedSidebarSection == .sessions)
    #expect(field.currentEditor() == nil)

    window.makeFirstResponder(field)
    #expect(appState.toggleCommandBar())
    #expect(appState.goToPage(.rules))
    #expect(!appState.commandBarStore.isPresented)
    for _ in 0 ..< 10 {
      try await Task.sleep(for: .milliseconds(10))
      #expect(field.currentEditor() == nil)
    }
  }

  @Test
  func `a recording that was written leaves the keyboard to someone who types meanwhile`() async throws {
    let (appState, window, field) = try makeWindow()
    defer { window.close() }
    appState.startRecording(CaptureMetadata(name: "Login"))
    window.makeFirstResponder(field)

    await appState.stopRecording()
    #expect(appState.selectedSidebarSection == .sessions)
    for _ in 0 ..< 10 {
      try await Task.sleep(for: .milliseconds(10))
      #expect(field.currentEditor() != nil)
    }

    let runs = appState.captureRunLibrary.runs(forSpace: appState.activeSpaceId)
    appState.appStore.send(.sessions(.libraryLoaded(SessionsRequest.Value(runs: runs))))
    let database = try LensDatabase.makeTemporary()
    let commands = withDependencies { $0.defaultDatabase = database } operation: { appState.itemCommands() }
    let session = try #require(commands.first { $0.command.kind == .session })
    await session.run()
    #expect(field.currentEditor() == nil)
  }

  @Test
  func `the command bar and Settings list every page once, with its key`() throws {
    let appState = try AppState(persistence: PersistenceManager(database: LensDatabase.makeTemporary()))
    let commands = appState.pageCommands().map(\.command)

    expectNoDifference(commands.map(\.id), ["go.traffic", "go.rules", "go.sessions", "go.collections"])
    let listed = ShortcutList.groups(commands: commands + commands).flatMap(\.items)
    for (page, command) in zip(WorkspacePage.allCases, commands) {
      #expect(command.symbol == page.symbol)
      expectNoDifference(
        listed.filter { $0.keys == page.shortcut },
        [ShortcutList.Item(action: command.title, keys: page.shortcut)],
      )
    }
  }

  private func makeWindow() throws -> (AppState, FrontWindow, NSTextField) {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence)
    let window = FrontWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 100),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    let field = NSTextField(string: "orders")
    field.frame = NSRect(x: 20, y: 40, width: 200, height: 24)
    window.contentView?.addSubview(field)
    window.orderFrontRegardless()
    appState.mainWindow = window
    return (appState, window, field)
  }
}

private final class FrontWindow: NSWindow {
  var isInFront = true
  private(set) var timesPutInFront = 0

  override var isKeyWindow: Bool {
    isInFront
  }

  override func makeKeyAndOrderFront(_ sender: Any?) {
    timesPutInFront += 1
    super.makeKeyAndOrderFront(sender)
  }
}
