import AlertUI
import AppFeature
import AppKit
import CommandBarFeature
import ComposableArchitecture
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import SessionsFeature
import SpaceAccessClient
import SwiftUI
import Testing
import ToastUI
@testable import Lens

@MainActor
@Suite(.serialized)
struct HARFileOpeningTests {
  private static let content = """
    {"log": {"version": "1.2", "entries": [{
      "startedDateTime": "2026-12-28T10:00:00.000Z",
      "request": {"method": "GET", "url": "https://api.example.com/orders", "headers": []},
      "response": {"status": 200, "headers": []}
    }]}}
    """

  private func makeAppState(access: SpaceAccess = .personal) throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(persistence: persistence, spaceAccess: .personal)
    let spaces = [appState.activeSpaceId: SessionSpace(name: "Default", access: access)]
    appState.appStore.send(.sessions(.spacesChanged(spaces)))
    return appState
  }

  private func makeFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  private func write(_ names: [String], in folder: URL) throws -> [URL] {
    try names.map { name in
      let file = folder.appending(path: name)
      try Data(Self.content.utf8).write(to: file)
      return file
    }
  }

  private func wait(until isDone: () -> Bool) async throws {
    for _ in 0 ..< 1000 where !isDone() {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(isDone())
  }

  private func session(_ name: String, in appState: AppState) -> CaptureRunSummary? {
    appState.captureRunLibrary.runs(forSpace: appState.activeSpaceId).first { $0.name == name }
  }

  @Test
  func `a file is never taken for an answer from the browser`() {
    let file = URL(fileURLWithPath: "/tmp/Checkout.HAR")
    #expect(OpenedURL(file) == .harFile(file))
    #expect(OpenedURL(URL(fileURLWithPath: "/tmp/notes.txt")) == .otherFile)
  }

  @Test
  func `links go where they went`() throws {
    let callback = try #require(URL(string: "lens://auth/callback?code=1"))
    #expect(OpenedURL(callback) == .authorizationCallback(callback))
    let invitation = try #require(URL(string: "lens://team/join#" + String(repeating: "0a", count: 32)))
    let invite = try #require(TeamInvite(invitation))
    #expect(OpenedURL(invitation) == .teamInvite(invite))
    let link = try #require(URL(string: "https://example.com/checkout.har"))
    #expect(OpenedURL(link) == .authorizationCallback(link))
  }

  @Test
  func `Finder offers Lens for HAR files and leaves their own app the default`() throws {
    let types = try #require(Bundle.main.infoDictionary?["CFBundleDocumentTypes"] as? [[String: Any]])
    #expect(types.count == 1)
    #expect(types.first?["CFBundleTypeExtensions"] as? [String] == ["har"])
    #expect(types.first?["CFBundleTypeRole"] as? String == "Viewer")
    #expect(types.first?["LSHandlerRank"] as? String == "Alternate")
  }

  @Test
  func `a drag brings its HAR files in their order, and nothing else`() throws {
    let folder = try makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let files = try write(["b.har", "notes.txt", "a.HAR"], in: folder)
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }

    pasteboard.clearContents()
    pasteboard.writeObjects(files.map { $0 as NSURL })
    #expect(HARFileDrop.files(on: pasteboard).map(\.lastPathComponent) == ["b.har", "a.HAR"])

    let link = try #require(NSURL(string: "https://example.com/checkout.har"))
    pasteboard.clearContents()
    pasteboard.writeObjects([link, "/tmp/checkout.har" as NSString])
    #expect(HARFileDrop.files(on: pasteboard).isEmpty)
  }

  @Test
  func `the command bar has the menu's item, which asks for a file on any page`() async throws {
    let appState = try makeAppState()
    appState.selectedSidebarSection = .rules
    let importHAR = appState.importHARCommand()
    #expect(importHAR.command.title == "Import HAR…")
    #expect(importHAR.command.shortcut == "⌘O")

    await importHAR.run()
    #expect(appState.appStore.sessions.isChoosingHAR)
    #expect(appState.selectedSidebarSection == .rules)
  }

  @Test
  func `Import HAR… waits for an answer in the main window, and opens one that was closed`() throws {
    let appState = try makeAppState()
    var opened = 0
    appState.openMainWindow = { opened += 1 }
    let window = MainWindowDouble()
    appState.mainWindow = window

    window.hasSheet = true
    appState.importHARMenuItemSelected()
    #expect(!appState.appStore.sessions.isChoosingHAR)

    appState.mainWindow = nil
    appState.importHARMenuItemSelected()
    #expect(appState.appStore.sessions.isChoosingHAR)
    #expect(opened == 1)
  }

  @Test
  func `files that are dropped or opened go into Sessions, over whatever is open there`() async throws {
    let folder = try makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let files = try write(["before.har", "checkout.har", "login.har"], in: folder)
    let appState = try makeAppState()
    appState.openHARFiles([files[0]])
    try await wait { !appState.appStore.sessions.isImporting }
    try appState.captureRunLibrary.openRun(#require(session("before", in: appState)))
    appState.selectedSidebarSection = .rules
    appState.isManagingSpaces = true

    appState.openHARFiles(Array(files.dropFirst()))
    #expect(appState.selectedSidebarSection == .sessions)
    #expect(!appState.isManagingSpaces)
    #expect(!appState.captureRunLibrary.isViewingSnapshot)
    #expect(appState.appStore.sessions.isImporting)

    try await wait { !appState.appStore.sessions.isImporting }
    #expect(session("checkout", in: appState) != nil)
    let last = try #require(session("login", in: appState))
    #expect(appState.appStore.sessions.selectedRunID == last.id)
  }

  @Test
  func `a file that starts Lens waits for the Space Lens opens on`() throws {
    let work = Space(id: UUID(), name: "Work", sortOrder: 1)
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = AppState(
      spaces: [.makeDefault(), work],
      activeSpaceId: work.id,
      persistence: persistence,
      spaceAccess: .personal,
    )

    appState.openHARFiles([URL(fileURLWithPath: "/tmp/no-such-file.har")])
    #expect(appState.appStore.sessions.spaceId == work.id)
    #expect(appState.appStore.sessions.isImporting)
    #expect(appState.selectedSidebarSection == .sessions)
  }

  @Test
  func `a file from Finder opens no second main window`() throws {
    let appState = try makeAppState()
    var opened = 0
    appState.openMainWindow = { opened += 1 }

    appState.openHARFiles([URL(fileURLWithPath: "/tmp/no-such-file.har")])
    #expect(appState.selectedSidebarSection == .sessions)
    #expect(opened == 0)
  }

  @Test
  func `a file from Finder leaves the page under a sheet, which could go with it`() async throws {
    let appState = try makeAppState()
    let window = MainWindowDouble()
    window.hasSheet = true
    appState.mainWindow = window
    appState.selectedSidebarSection = .collections

    appState.openHARFiles([URL(fileURLWithPath: "/tmp/no-such-file.har")])
    #expect(appState.selectedSidebarSection == .collections)
    #expect(appState.appStore.sessions.isImporting)

    let toasts = { ToastCenter.shared.queue.toasts.filter { $0.message == "Couldn’t Import HAR" } }
    try await wait { appState.appStore.sessions.alert != nil }
    try await Task.sleep(for: .milliseconds(100))
    #expect(toasts().isEmpty)
    window.hasSheet = false
    NotificationCenter.default.post(name: NSWindow.didEndSheetNotification, object: window)
    try await wait { !toasts().isEmpty }
    for toast in toasts() {
      ToastCenter.shared.dismiss(toast.id)
    }
  }

  @Test
  func `a file from Finder leaves the page under a dialog as well`() async throws {
    let appState = try makeAppState()
    let question = AlertContent(
      title: "Checkout",
      message: "",
      actions: [AlertAction(verbatimTitle: "OK", role: .primary)],
    )
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentViewController = NSHostingController(
      rootView: Color.clear
        .frame(width: 600, height: 400)
        .lensAlert(isPresented: .constant(true)) { question }
    )
    window.orderFrontRegardless()
    appState.mainWindow = window
    appState.selectedSidebarSection = .rules
    try await wait { appState.isMainWindowCovered }

    appState.openHARFiles([URL(fileURLWithPath: "/tmp/no-such-file.har")])
    #expect(appState.selectedSidebarSection == .rules)
    appState.selectedSidebarSection = .sessions
  }

  @Test
  func `a file that can't be read is said on any page, and leads to the dialog that names it`() async throws {
    let appState = try makeAppState()
    let toasts = { ToastCenter.shared.queue.toasts.filter { $0.message == "Couldn’t Import HAR" } }
    defer {
      for toast in toasts() {
        ToastCenter.shared.dismiss(toast.id)
      }
    }
    appState.selectedSidebarSection = .collections
    appState.appStore.send(.sessions(.importFileChosen(URL(fileURLWithPath: "/tmp/no-such-file.har"))))
    try await wait { appState.appStore.sessions.alert != nil && !toasts().isEmpty }
    #expect(toasts().map(\.actionTitle) == ["Show"])

    for toast in toasts() {
      ToastCenter.shared.dismiss(toast.id)
    }
    appState.openHARFiles([URL(fileURLWithPath: "/tmp/no-such-file.har")])
    #expect(appState.selectedSidebarSection == .sessions)
    try await wait { !appState.appStore.sessions.isImporting }
    try await Task.sleep(for: .milliseconds(100))
    #expect(toasts().isEmpty)
  }

  @Test
  func `a read-only Space says so, and nobody is taken from their page`() async throws {
    let appState = try makeAppState(access: .viewer)
    appState.selectedSidebarSection = .rules
    let toasts = { ToastCenter.shared.queue.toasts.filter { $0.message == "This Space is read-only" } }
    let dismissToasts = {
      for toast in toasts() {
        ToastCenter.shared.dismiss(toast.id)
      }
    }
    defer { dismissToasts() }

    appState.openHARFiles([URL(fileURLWithPath: "/tmp/no-such-file.har")])
    try await wait { !toasts().isEmpty }
    #expect(toasts().map(\.kind) == [.failure])
    #expect(appState.selectedSidebarSection == .rules)
    #expect(!appState.appStore.sessions.isImporting)

    dismissToasts()
    appState.importHARMenuItemSelected()
    try await wait { !toasts().isEmpty }
    #expect(!appState.appStore.sessions.isChoosingHAR)
  }
}
