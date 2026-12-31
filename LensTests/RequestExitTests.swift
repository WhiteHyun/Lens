import AlertUI
import AppFeature
import AppKit
import ComposableArchitecture
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import ProxyEngine
import RequestWindowFeature
import SaveRequestFeature
import SpacesFeature
import SQLiteData
import Testing
@testable import Lens

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RequestExitTests {
  @Test
  func `another Space waits for the answer, and Cancel leaves the request on its way`() throws {
    let fixture = try Fixture(open: "Orders")
    fixture.send(tab: 0)

    fixture.appState.requestSpaceSwitch(to: fixture.staging)
    #expect(fixture.appState.requestExitQuestion == .sending)
    #expect(fixture.appState.activeSpaceId == Space.defaultID)

    try fixture.press("Cancel")
    #expect(fixture.appState.pendingRequestExit == nil)
    #expect(fixture.appState.requestExitQuestion == nil)
    #expect(fixture.appState.activeSpaceId == Space.defaultID)
    #expect(fixture.tabs[0].editor.isSending)
  }

  @Test
  func `Cancel Requests and Continue ends every send and goes on, and a tab comes back saying so`() async throws {
    let fixture = try Fixture(open: "Orders", "Users", "Invoices")
    fixture.send(tab: 0)
    fixture.send(tab: 1)
    fixture.act(.binding(.set(\.isStartingProxy, true)), tab: 2)
    await fixture.wait { fixture.asked == 2 }

    fixture.appState.requestSpaceSwitch(to: fixture.staging)
    try fixture.press("Cancel Requests and Continue")
    #expect(fixture.appState.pendingRequestExit == nil)
    #expect(fixture.appState.activeSpaceId == fixture.staging)
    #expect(fixture.tabs.isEmpty)
    await fixture.wait { fixture.left == 2 }

    fixture.appState.requestSpaceSwitch(to: Space.defaultID)
    for _ in 0 ..< 3 {
      fixture.appState.appStore.send(.reopenClosedRequestButtonTapped)
    }
    let cancelled = fixture.tabs.filter { $0.editor.lastSend?.cancellation != nil }.map(\.title)
    #expect(Set(cancelled) == ["Orders", "Users"])
    #expect(fixture.tabs.count == 3)
    let isBusy = fixture.tabs.contains(where: \.editor.isBusy)
    #expect(!isBusy)
  }

  @Test
  func `edits are asked about once nothing is on its way`() throws {
    let fixture = try Fixture(open: "Orders")
    fixture.act(.binding(.set(\.urlString, "https://example.com/edited")), tab: 0)
    fixture.send(tab: 0)

    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.appState.requestExitQuestion == .sending)
    try fixture.press("Cancel Requests and Continue")
    #expect(fixture.appState.requestExitQuestion == .edited(["Orders"]))
    #expect(!fixture.tabs[0].editor.isSending)
    expectNoDifference(fixture.replies, [])

    try fixture.press("Discard All")
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test
  func `a save under way ends first, and then it goes on by itself`() async throws {
    let fixture = try Fixture(open: "Orders", "Users")
    fixture.act(.binding(.set(\.isSaving, true)), tab: 0)
    fixture.send(tab: 1)

    #expect(fixture.quit() == .terminateCancel)
    try fixture.press("Cancel Requests and Continue")
    #expect(fixture.appState.pendingRequestExit == .quit)
    #expect(fixture.appState.requestExitQuestion == nil)
    #expect(fixture.tabs[1].editor.lastSend?.cancellation != nil)
    expectNoDifference(fixture.replies, [])

    fixture.act(.binding(.set(\.isSaving, false)), tab: 0)
    await fixture.wait { !fixture.replies.isEmpty }
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test
  func `a save that takes long says so, and Lens stays after Cancel`() async throws {
    let fixture = try Fixture(open: "Orders")
    fixture.act(.binding(.set(\.isSaving, true)), tab: 0)
    #expect(fixture.quit() == .terminateCancel)
    await fixture.wait { fixture.appState.requestExitQuestion != nil }
    #expect(fixture.appState.requestExitQuestion == .saving("Orders"))

    try fixture.press("Cancel")
    fixture.act(.binding(.set(\.isSaving, false)), tab: 0)
    await fixture.appState.requestExitWait?.value
    expectNoDifference(fixture.replies, [])
    #expect(fixture.appState.pendingRequestExit == nil)
  }

  @Test
  func `a request sent while the save was waited for is asked about next`() async throws {
    let fixture = try Fixture(open: "Orders", "Users")
    fixture.act(.binding(.set(\.isSaving, true)), tab: 0)
    #expect(fixture.quit() == .terminateCancel)
    fixture.send(tab: 1)

    fixture.act(.binding(.set(\.isSaving, false)), tab: 0)
    await fixture.wait { fixture.appState.requestExitQuestion == .sending }
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `the question stays as it was asked when the response comes in meanwhile`() throws {
    let fixture = try Fixture(open: "Orders", "Users")
    fixture.act(.binding(.set(\.urlString, "https://example.com/edited")), tab: 0)
    fixture.send(tab: 1)
    #expect(fixture.quit() == .terminateCancel)

    let id = try #require(fixture.tabs[1].editor.lastSend?.transactionID)
    fixture.act(.sendFinished(transactionID: id, failure: nil), tab: 1)
    #expect(fixture.appState.requestExitQuestion == .sending)

    try fixture.press("Cancel Requests and Continue")
    #expect(fixture.tabs[1].editor.lastSend?.cancellation == nil)
    #expect(fixture.appState.requestExitQuestion == .edited(["Orders"]))
  }

  @Test
  func `Review Requests shows the one that is on its way`() throws {
    let fixture = try Fixture(open: "Orders", "Users", "Invoices")
    fixture.act(.binding(.set(\.urlString, "https://example.com/edited")), tab: 0)
    fixture.send(tab: 1)
    fixture.appState.selectedSidebarSection = .allTraffic
    #expect(fixture.quit() == .terminateCancel)

    try fixture.press("Review Requests")
    #expect(fixture.appState.pendingRequestExit == nil)
    #expect(fixture.appState.selectedSidebarSection == .collections)
    #expect(fixture.appState.appStore.collectionsRequest.activeTabID == fixture.tabs[1].id)
    #expect(fixture.tabs[1].editor.isSending)
  }

  @Test
  func `quitting asks nothing while the main window is hidden, and the requests end with Lens`() async throws {
    let fixture = try Fixture(open: "Orders")
    fixture.hideMainWindow()
    fixture.send(tab: 0)
    fixture.sendInWindow()
    await fixture.wait { fixture.asked == 2 }

    #expect(fixture.quit() == .terminateNow)
    #expect(fixture.askedOverScreen == nil)
    #expect(fixture.appState.pendingRequestExit == nil)
    fixture.leave()
    #expect(!fixture.tabs[0].editor.isSending)
    #expect(fixture.window.editor?.lastSend?.cancellation != nil)
    await fixture.wait { fixture.left == 2 }
  }

  @Test
  func `edits are asked about over the whole screen while the main window is hidden`() throws {
    let fixture = try Fixture(open: "Orders", "Users")
    fixture.hideMainWindow()
    fixture.act(.binding(.set(\.urlString, "https://example.com/edited")), tab: 0)
    fixture.send(tab: 1)

    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.appState.requestExitQuestion == nil)
    let question = try #require(fixture.askedOverScreen)
    #expect(question.message == "Orders")
    expectNoDifference(question.actions.map(\.title), [String(localized: "Cancel"), String(localized: "Discard All")])

    question.actions[0].action()
    expectNoDifference(fixture.replies, [])
    #expect(fixture.tabs[1].editor.isSending)
    question.actions[1].action()
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test(arguments: [false, true])
  func `quitting asks about the Request window's send too`(isEdited: Bool) async throws {
    let fixture = try Fixture()
    fixture.sendInWindow(savedIn: isEdited ? Space.defaultID : nil)
    if isEdited {
      let edit = RequestEditor.Action.binding(.set(\.urlString, "https://example.com/edited"))
      fixture.appState.appStore.send(.requestWindow(.editor(edit)))
    }
    await fixture.wait { fixture.asked == 1 }

    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.appState.requestExitQuestion == .sendingInWindow)
    try fixture.press("Cancel")
    #expect(fixture.window.editor?.isSending == true)
    expectNoDifference(fixture.replies, [])

    #expect(fixture.quit() == .terminateCancel)
    try fixture.press("Cancel Requests and Continue")
    #expect(fixture.window.editor?.lastSend?.cancellation != nil)
    await fixture.wait { fixture.left == 1 }
    if isEdited {
      let title = try #require(fixture.window.editor?.title)
      #expect(fixture.appState.requestExitQuestion == .editedInWindow(title))
      try fixture.press("Discard All")
    }
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test
  func `another Space asks about the Request window's send too`() async throws {
    let fixture = try Fixture()
    fixture.sendInWindow(savedIn: Space.defaultID)
    await fixture.wait { fixture.asked == 1 }

    fixture.appState.requestSpaceSwitch(to: fixture.staging)
    #expect(fixture.appState.requestExitQuestion == .sendingInWindow)
    #expect(fixture.appState.activeSpaceId == Space.defaultID)
    try fixture.press("Cancel")
    #expect(fixture.window.editor?.isSending == true)

    fixture.appState.requestSpaceSwitch(to: fixture.staging)
    try fixture.press("Cancel Requests and Continue")
    #expect(fixture.appState.pendingRequestExit == nil)
    #expect(fixture.appState.activeSpaceId == fixture.staging)
    #expect(fixture.window.editor == nil)
    await fixture.wait { fixture.left == 1 }
  }

  @Test(arguments: [false, true])
  func `Review Requests brings the Request window forward`(isAnswered: Bool) throws {
    let fixture = try Fixture()
    fixture.sendInWindow(savedIn: Space.defaultID)
    fixture.appState.selectedSidebarSection = .allTraffic
    var shown = 0
    fixture.appState.requestWindow = (show: { shown += 1 }, close: {
    })
    fixture.appState.requestSpaceSwitch(to: fixture.staging)
    if isAnswered {
      let id = try #require(fixture.window.editor?.lastSend?.transactionID)
      fixture.appState.appStore.send(.requestWindow(.editor(.sendFinished(transactionID: id, failure: nil))))
    }

    try fixture.press("Review Requests")
    #expect(shown == 1)
    #expect(fixture.appState.pendingRequestExit == nil)
    #expect(fixture.appState.activeSpaceId == Space.defaultID)
    #expect(fixture.appState.selectedSidebarSection == .allTraffic)
  }

  @Test(arguments: [false, true])
  func `a request that stays open in its window isn't asked about`(isEdited: Bool) throws {
    let fixture = try Fixture()
    fixture.sendInWindow(savedIn: isEdited ? Space.defaultID : nil)
    if isEdited {
      let edit = RequestEditor.Action.binding(.set(\.urlString, "https://example.com/edited"))
      fixture.appState.appStore.send(.requestWindow(.editor(edit)))
    }

    fixture.appState.requestSpaceSwitch(to: fixture.staging)
    #expect(fixture.appState.pendingRequestExit == nil)
    #expect(fixture.appState.activeSpaceId == fixture.staging)
    #expect(fixture.window.editor?.isSending == true)
    #expect((fixture.window.pendingChange != nil) == isEdited)
  }

  @Test
  func `quitting asks about the Request window's request, after the tabs'`() throws {
    let fixture = try Fixture(open: "Orders", "Users")
    fixture.act(.binding(.set(\.urlString, "https://example.com/edited")), tab: 0)
    fixture.openInWindow("Invoices", isEdited: true)

    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.appState.requestExitQuestion == .edited(["Orders", "Invoices"]))
    expectNoDifference(fixture.appState.requestExitAlert.message, "Orders, Invoices")

    try fixture.press("Discard All")
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test
  func `Review Requests brings the Request window forward when only its request has edits`() throws {
    let fixture = try Fixture(open: "Orders")
    fixture.openInWindow("Invoices", isEdited: true)
    fixture.appState.selectedSidebarSection = .allTraffic
    var shown = 0
    fixture.appState.requestWindow = (show: { shown += 1 }, close: {
    })

    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.appState.requestExitQuestion == .editedInWindow("Invoices"))
    expectNoDifference(fixture.appState.requestExitAlert.message, "Invoices")
    try fixture.press("Review Requests")

    #expect(shown == 1)
    #expect(fixture.appState.pendingRequestExit == nil)
    #expect(fixture.appState.selectedSidebarSection == .allTraffic)
    #expect(fixture.window.editor?.hasUnsavedChanges == true)
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `Review Requests shows the edited tab while the window has edits too`() throws {
    let fixture = try Fixture(open: "Orders", "Users")
    fixture.act(.binding(.set(\.urlString, "https://example.com/edited")), tab: 0)
    fixture.openInWindow("Invoices", isEdited: true)
    var shown = 0
    fixture.appState.requestWindow = (show: { shown += 1 }, close: {
    })

    #expect(fixture.quit() == .terminateCancel)
    try fixture.press("Review Requests")
    #expect(shown == 0)
    #expect(fixture.appState.selectedSidebarSection == .collections)
    #expect(fixture.appState.appStore.collectionsRequest.activeTabID == fixture.tabs[0].id)
  }

  @Test
  func `a request without edits in the Request window holds up nothing`() throws {
    let fixture = try Fixture()
    fixture.openInWindow("Invoices", isEdited: false)

    #expect(fixture.quit() == .terminateNow)
    #expect(fixture.appState.requestExitQuestion == nil)
  }

  @Test
  func `the Request window's save under way ends first, and then Lens quits`() async throws {
    let fixture = try Fixture()
    fixture.openInWindow("Invoices", isEdited: false)
    fixture.act(inWindow: .binding(.set(\.isSaving, true)))

    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.appState.requestExitQuestion == nil)
    await fixture.wait { fixture.appState.requestExitQuestion != nil }
    #expect(fixture.appState.requestExitQuestion == .saving("Invoices"))
    expectNoDifference(fixture.replies, [])

    fixture.act(inWindow: .binding(.set(\.isSaving, false)))
    await fixture.wait { !fixture.replies.isEmpty }
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test
  func `Discard All asks once more about edits the question didn't name`() throws {
    let fixture = try Fixture(open: "Orders")
    fixture.act(.binding(.set(\.urlString, "https://example.com/edited")), tab: 0)
    fixture.openInWindow("Invoices", isEdited: false)
    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.appState.requestExitQuestion == .edited(["Orders"]))

    fixture.act(inWindow: .binding(.set(\.urlString, "https://example.com/edited")))
    try fixture.press("Discard All")
    #expect(fixture.appState.requestExitQuestion == .edited(["Orders", "Invoices"]))
    expectNoDifference(fixture.replies, [])

    try fixture.press("Discard All")
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test
  func `Discard All asks about a send begun in the Request window meanwhile`() throws {
    let fixture = try Fixture(open: "Orders")
    fixture.act(.binding(.set(\.urlString, "https://example.com/edited")), tab: 0)
    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.appState.requestExitQuestion == .edited(["Orders"]))

    fixture.sendInWindow()
    try fixture.press("Discard All")
    #expect(fixture.appState.requestExitQuestion == .sendingInWindow)
    #expect(fixture.window.editor?.isSending == true)
    expectNoDifference(fixture.replies, [])
  }

  @Test
  func `Discard All waits for a save begun in the Request window meanwhile`() async throws {
    let fixture = try Fixture()
    fixture.openInWindow("Invoices", isEdited: true)
    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.appState.requestExitQuestion == .editedInWindow("Invoices"))

    fixture.act(inWindow: .binding(.set(\.isSaving, true)))
    try fixture.press("Discard All")
    #expect(fixture.appState.pendingRequestExit == .quit)
    expectNoDifference(fixture.replies, [])

    let saved = try #require(fixture.window.editor?.request)
    fixture.act(inWindow: .changesSaved(saved))
    await fixture.wait { !fixture.replies.isEmpty }
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test(arguments: [false, true])
  func `a save that still asks whether to share isn't waited for`(inWindow: Bool) throws {
    let fixture = try Fixture()
    fixture.appState.appStore.send(.workspaceAccessChanged(.editor))
    fixture.saveNewRequest("Draft", inWindow: inWindow)
    try #require(fixture.appState.appStore.saveRequest.awaitingDisclosure != nil)

    #expect(fixture.quit() == .terminateCancel)
    #expect(fixture.appState.requestExitQuestion == (inWindow ? .editedInWindow("Draft") : .edited(["Draft"])))
    try fixture.press("Discard All")
    expectNoDifference(fixture.replies, [.terminateNow])
  }

  @Test
  func `with no main window, the Request window's edits are asked about over the whole screen`() throws {
    let fixture = try Fixture()
    fixture.openInWindow("Invoices", isEdited: true)
    fixture.hideMainWindow()

    #expect(fixture.quit() == .terminateCancel)
    let question = try #require(fixture.askedOverScreen)
    expectNoDifference(question.message, "Invoices")
    expectNoDifference(question.actions.map(\.title), [String(localized: "Cancel"), String(localized: "Discard All")])
  }

  @Test
  func `another Space asks nothing about the Request window's edits`() throws {
    let fixture = try Fixture()
    fixture.openInWindow("Invoices", isEdited: true)
    fixture.act(inWindow: .binding(.set(\.isSaving, true)))

    fixture.appState.requestSpaceSwitch(to: fixture.staging)
    #expect(fixture.appState.pendingRequestExit == nil)
    #expect(fixture.appState.activeSpaceId == fixture.staging)
    #expect(fixture.window.editor?.hasUnsavedChanges == true)
  }

  @MainActor
  private final class Fixture {
    let appState: AppState
    let staging: UUID
    private(set) var asked = 0
    private(set) var left = 0
    private(set) var replies: [NSApplication.TerminateReply] = []
    private(set) var askedOverScreen: AlertContent?
    private let delegate: AppDelegate = .init()
    private var hiddenWindow: NSWindow?

    init(open names: String...) throws {
      let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
      persistence.ensureDefaultSpace()
      let requests = names.map(Self.request)
      try Self.save(requests, in: persistence)
      let coordinator = ProxyCoordinator(configuration: ProxyConfiguration(port: 0, bindAddress: "127.0.0.1"))
      appState = withDependencies {
        $0.continuousClock = ContinuousClock()
        $0.date = DateGenerator { Date() }
        $0.defaultDatabase = persistence.database
        $0.uuid = UUIDGenerator { UUID() }
      } operation: {
        AppState(persistence: persistence, coordinator: coordinator)
      }
      staging = appState.createSpace(name: "Staging").id
      delegate.appState = appState
      appState.terminate = { [weak self] in self?.terminate() }
      appState.askOverScreen = { [weak self] in self?.askedOverScreen = $0 }
      appState.activate = {
      }
      coordinator.requestSender.connectionProvider = { [weak self] in
        self?.asked += 1
        defer { self?.left += 1 }
        return try await Task<RequestSender.ProxyConnection, Never>.never()
      }
      appState.appStore.send(.windowAppeared)
      for request in requests {
        appState.appStore.send(.collectionsRequest(.open(request, savedRequestSpaceId: Space.defaultID)))
        appState.appStore.send(.collectionsRequest(.keepRequest(request.id)))
      }
    }

    var tabs: [RequestTab.State] {
      Array(appState.appStore.collectionsRequest.tabs)
    }

    var window: RequestWindowFeature.State {
      appState.appStore.requestWindow
    }

    func sendInWindow(savedIn spaceID: UUID? = nil) {
      appState.appStore.send(.requestWindow(.open(Self.request("Orders"), savedRequestSpaceId: spaceID)))
      appState.appStore.send(.requestWindow(.editor(.sendButtonTapped)))
    }

    func openInWindow(_ name: String, isEdited: Bool) {
      appState.appStore.send(.requestWindow(.open(Self.request(name), savedRequestSpaceId: Space.defaultID)))
      if isEdited {
        act(inWindow: .binding(.set(\.urlString, "https://example.com/edited")))
      }
    }

    func saveNewRequest(_ name: String, inWindow: Bool) {
      let request = RepeatableRequest(
        id: UUID(),
        source: .new,
        name: name,
        method: "GET",
        urlString: "https://example.com/draft",
      )
      if inWindow {
        appState.appStore.send(.requestWindow(.open(request)))
        act(inWindow: .saveToCollectionButtonTapped)
      } else {
        appState.appStore.send(.collectionsRequest(.open(request)))
        act(.saveToCollectionButtonTapped, tab: 0)
      }
    }

    func act(inWindow action: RequestEditor.Action) {
      appState.appStore.send(.requestWindow(.editor(action)))
    }

    func hideMainWindow() {
      let window = NSWindow()
      window.isReleasedWhenClosed = false
      window.alphaValue = 0
      hiddenWindow = window
      appState.mainWindow = window
    }

    func act(_ action: RequestEditor.Action, tab index: Int) {
      appState.appStore.send(.collectionsRequest(.tabs(.element(id: tabs[index].id, action: .editor(action)))))
    }

    func send(tab index: Int) {
      act(.sendButtonTapped, tab: index)
    }

    func press(_ title: String.LocalizationValue) throws {
      let title = String(localized: title)
      try #require(appState.requestExitAlert.actions.first { $0.title == title }).action()
    }

    func quit() -> NSApplication.TerminateReply {
      delegate.applicationShouldTerminate(NSApplication.shared)
    }

    func leave() {
      delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    }

    func wait(until condition: () -> Bool) async {
      while !condition(), !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(5))
      }
    }

    static func request(_ name: String) -> RepeatableRequest {
      let id = UUID()
      return RepeatableRequest(
        id: id,
        source: .saved(id),
        name: name,
        method: "GET",
        urlString: "https://example.com/\(name.lowercased())",
      )
    }

    private static func save(_ requests: [RepeatableRequest], in persistence: PersistenceManager) throws {
      try persistence.database.write { db in
        let collection = SavedRequestCollection(
          id: UUID(),
          spaceId: Space.defaultID,
          name: "API",
          sortOrder: 0,
          createdAtTimeInterval: 0,
        )
        try SavedRequestCollection.insert { collection }.execute(db)
        for (index, request) in requests.enumerated() {
          let saved = SavedRequest(
            id: request.id,
            collectionId: collection.id,
            name: request.name,
            method: request.method,
            urlString: request.urlString,
            headersData: Data("[]".utf8),
            sortOrder: index,
            createdAtTimeInterval: 0,
          )
          try SavedRequest.insert { saved }.execute(db)
        }
      }
    }

    private func terminate() {
      replies.append(quit())
    }
  }
}
