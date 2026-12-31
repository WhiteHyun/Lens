import AppFeature
import AppKit
import BreakpointQueueFeature
import CommandBarFeature
import ComposableArchitecture
import CustomDump
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import RequestWindowFeature
import SaveRequestFeature
import SessionsFeature
import SpaceAccessClient
import Testing
import TrafficFeature
@testable import Lens
@testable import ProxyEngine
@testable import ToastUI
@testable import TransactionDetailUI

enum TrafficListCover {
  case anotherPage
  case anotherWindow
  case breakpointQueue
  case sheet
  case spacesManager

  @MainActor
  func put(before appState: AppState, in window: MainWindowDouble) {
    switch self {
    case .anotherPage: appState.selectedSidebarSection = .collections
    case .anotherWindow: window.isInFront = false
    case .breakpointQueue: appState.appStore.send(.traffic(.queue(.openRequested(orderedIds: [UUID()]))))
    case .sheet: window.hasSheet = true
    case .spacesManager: appState.isManagingSpaces = true
    }
  }
}

@MainActor
struct RepeatCommandTests {
  private let old: UUID = .init()
  private let new: UUID = .init()

  private func makeAppState() throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return withDependencies {
      $0.uuid = .constant(new)
    } operation: {
      AppState(persistence: persistence, spaceAccess: .personal)
    }
  }

  private func wait(until isDone: () -> Bool) async throws {
    for _ in 0 ..< 200 where !isDone() {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(isDone())
  }

  private func capture(
    _ id: UUID,
    host: String = "api.example.com",
    method: String = "GET",
    in appState: AppState,
  ) async throws {
    try appState.coordinator.trafficStore.recordNewRequest(
      id: id,
      method: method,
      url: #require(URL(string: "https://\(host)/orders")),
      host: host,
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    try await wait { appState.trafficMirror.transaction(byId: id) != nil }
  }

  private func toasts(_ message: String) -> [Toast] {
    ToastCenter.shared.queue.toasts.filter { $0.message == message }
  }

  private func dismissToasts() {
    for toast in ToastCenter.shared.queue.toasts {
      ToastCenter.shared.dismiss(toast.id)
    }
  }

  @Test
  func `the command says that it starts the proxy first, and isn't there while that starts`() async throws {
    let appState = try makeAppState()
    try await capture(old, in: appState)
    appState.appStore.send(.traffic(.selectionChanged(old)))
    let commands = { appState.trafficCommands().map(\.command) }
    let title = { commands().first { $0.id == "traffic.repeat" }?.title }

    #expect(title() == "Start Proxy and Repeat")
    let found = CommandMatcher.sections(for: "repeat request", in: commands(), recents: []).flatMap(\.commands)
    #expect(found.first?.id == "traffic.repeat")

    appState.isStarting = true
    #expect(title() == nil)
    #expect(!appState.canRepeatSelectedTransaction)
    #expect(commands().contains { $0.id == "traffic.editRepeat" })
    appState.isStarting = false

    appState.isProxyRunning = true
    defer { appState.isProxyRunning = false }
    #expect(title() == "Repeat Request")
    #expect(appState.canRepeatSelectedTransaction)
  }

  @Test
  func `a WebSocket and a tunnel Lens didn't read aren't repeated or edited, but copied and saved`() async throws {
    let appState = try makeAppState()
    let socket = UUID()
    let tunnel = UUID()
    try await capture(socket, in: appState)
    try await capture(tunnel, method: "CONNECT", in: appState)
    appState.trafficMirror.transaction(byId: socket)?.isWebSocket = true

    for id in [socket, tunnel] {
      appState.appStore.send(.traffic(.selectionChanged(id)))
      try #require(appState.selectedTransaction?.id == id)
      #expect(appState.repeatableTransaction == nil)
      #expect(!appState.canRepeatSelectedTransaction)
      let row = try #require(appState.transactionInSight)
      #expect(!appState.canOpenInCollections(row))
      #expect(appState.canSaveToCollection)
      #expect(appState.trafficCommands().map(\.command.id) == ["traffic.copyCURL", "traffic.clear"])
    }
  }

  @Test
  func `a request that comes in changes nothing the menu reads of the selected one`() async throws {
    let appState = try makeAppState()
    try await capture(old, in: appState)
    appState.appStore.send(.traffic(.selectionChanged(old)))
    let changes = LockIsolated(0)
    withObservationTracking {
      _ = appState.canRepeatSelectedTransaction
    } onChange: {
      changes.withValue { $0 += 1 }
    }

    try await capture(UUID(), host: "cdn.example.com", in: appState)
    #expect(changes.value == 0)

    appState.clearTrafficButtonTapped()
    try await wait { changes.value == 1 }
    try await wait { appState.repeatableTransaction == nil }
  }

  @Test(arguments: [TrafficListCover.anotherPage, .breakpointQueue, .sheet, .spacesManager])
  func `Open in Collections and the copies are there only while the row's list is`(
    behind cover: TrafficListCover
  ) async throws {
    let appState = try makeAppState()
    let window = MainWindowDouble()
    appState.mainWindow = window
    let ids = ["traffic.openInCollections", "traffic.copyCURL"]
    let commands = { appState.trafficCommands().map(\.command.id).filter { ids.contains($0) } }
    try await capture(old, in: appState)
    #expect(appState.transactionInSight == nil)
    #expect(commands().isEmpty)

    appState.appStore.send(.traffic(.selectionChanged(old)))
    #expect(appState.transactionInSight?.id == old)
    #expect(commands() == ids)

    cover.put(before: appState, in: window)
    #expect(appState.transactionInSight == nil)
    #expect(commands().isEmpty)
    #expect(appState.repeatableTransaction?.id == old)
    appState.openInCollectionsCommandChosen()
    #expect(appState.appStore.collectionsPageRequest == nil)
  }

  @Test(arguments: [SpaceAccess.personal, .viewer])
  func `Open in Collections opens a copy there, in a Space one can only read too`(access: SpaceAccess) async throws {
    let appState = try makeAppState()
    appState.appStore.send(.workspaceAccessChanged(access))
    try await capture(old, in: appState)
    appState.appStore.send(.traffic(.selectionChanged(old)))
    let row = try #require(appState.transactionInSight)
    #expect(appState.canOpenInCollections(row))

    appState.openInCollectionsCommandChosen()
    try await wait { appState.appStore.collectionsPageRequest != nil }
    let editor = try #require(appState.appStore.collectionsRequest.editor)
    expectNoDifference(editor.urlString, "https://api.example.com/orders")
    #expect(!editor.isEditingSavedRequest)
  }

  @Test
  func `Save to Collection saves the row, and is off in a Space one can only read`() async throws {
    let appState = try makeAppState()
    appState.appStore.send(.workspaceAccessChanged(.editor))
    try await capture(old, in: appState)
    appState.appStore.send(.traffic(.selectionChanged(old)))
    #expect(appState.canSaveToCollection)

    appState.saveToCollectionCommandChosen()
    try await wait { appState.appStore.saveRequest.awaitingDisclosure != nil }
    let asked = appState.appStore.saveRequest.awaitingDisclosure
    expectNoDifference(asked?.requests.map(\.urlString), ["https://api.example.com/orders"])
    expectNoDifference(asked?.origin, .traffic)

    appState.appStore.send(.workspaceAccessChanged(.viewer))
    #expect(!appState.canSaveToCollection)
    appState.saveToCollectionCommandChosen()
    #expect(appState.appStore.saveRequest.awaitingDisclosure == nil)
    #expect(appState.appStore.saveRequest.alert == nil)
  }

  @Test
  func `a Space Lens can't reach takes no request`() async throws {
    let appState = try makeAppState()
    appState.appStore.send(.workspaceAccessChanged(.unavailable))
    try await capture(old, in: appState)
    appState.appStore.send(.traffic(.selectionChanged(old)))

    let row = try #require(appState.transactionInSight)
    #expect(!appState.canOpenInCollections(row))
    #expect(!appState.canSaveToCollection)
    #expect(!appState.trafficCommands().contains { $0.command.id == "traffic.openInCollections" })
  }

  @Test
  func `⌘E takes the row of the open session to the Request window, with its body`() throws {
    let appState = try makeAppState()
    let row = try openSession(in: appState)
    #expect(appState.repeatableTransaction == nil)

    appState.appStore.send(.traffic(.selectionChanged(row)))
    #expect(appState.repeatableTransaction?.id == row)
    #expect(appState.repeatableTransaction?.requestBody == nil)
    #expect(appState.selectedTransaction == nil)

    appState.editAndRepeatSelectedTransaction()
    let editor = try #require(appState.appStore.requestWindow.editor)
    expectNoDifference(editor.method, "POST")
    expectNoDifference(editor.bodyString, "order")
  }

  @Test
  func `⌘R sends the row of the open session, and Back returns to it after Show`() async throws {
    let appState = try makeAppState()
    appState.isProxyRunning = true
    defer { appState.isProxyRunning = false }
    let row = try openSession(in: appState)
    appState.appStore.send(.traffic(.selectionChanged(row)))

    await appState.repeatSelectedTransaction()
    expectNoDifference(appState.appStore.traffic.awaitedRepeat, AwaitedRepeat(id: new, takesSelection: false))
    #expect(appState.repeatableTransaction?.requestBody == Data("order".utf8))

    try await capture(new, in: appState)
    try await wait { !toasts("Sent again").isEmpty }
    #expect(appState.isSessionInFront)
    #expect(appState.appStore.traffic.selectedTransactionId == row)

    let sent = try #require(toasts("Sent again").last)
    ToastCenter.shared.performAction(of: sent.id)
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(appState.appStore.traffic.pendingSelection == new)

    appState.goBack()
    #expect(appState.isSessionInFront)
    #expect(appState.appStore.traffic.selectedTransactionId == row)
    dismissToasts()
  }

  @Test
  func `the menu copies the row of the open session, with its body`() throws {
    let appState = try makeAppState()
    let row = try openSession(in: appState)
    #expect(appState.transactionInSight == nil)
    appState.appStore.send(.traffic(.selectionChanged(row)))
    #expect(appState.transactionInSight?.id == row)
    #expect(appState.transactionInSight?.requestBody == nil)

    let pasteboard = NSPasteboard.withUniqueName()
    let general = TransactionCopyService.pasteboard
    TransactionCopyService.pasteboard = pasteboard
    defer {
      TransactionCopyService.pasteboard = general
      pasteboard.releaseGlobally()
      dismissToasts()
    }
    appState.copyURLCommandChosen()
    expectNoDifference(pasteboard.string(forType: .string), "https://api.example.com/orders")
    appState.copyCURLCommandChosen()
    #expect(pasteboard.string(forType: .string)?.contains("--data 'order'") == true)

    appState.selectedSidebarSection = .rules
    #expect(appState.transactionInSight == nil)
    #expect(appState.repeatableTransaction?.id == row)
  }

  @Test
  func `of several rows of a session the menu is about the one the dock shows, or none`() throws {
    let appState = try makeAppState()
    let row = try openSession(in: appState)
    appState.appStore.send(.traffic(.selectionChanged(row)))
    appState.captureRunLibrary.reading.hasSeveralSelected = true
    #expect(appState.transactionInSight?.id == row)
    #expect(appState.repeatableTransaction?.id == row)

    appState.appStore.send(.traffic(.detailDismissed))
    #expect(appState.transactionInSight == nil)
    #expect(appState.repeatableTransaction == nil)
  }

  private func openSession(in appState: AppState) throws -> UUID {
    let body = Data("order".utf8)
    let saved = try HttpTransaction(
      sequenceNumber: 1,
      method: "POST",
      url: #require(URL(string: "https://api.example.com/orders")),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: body,
      requestSize: body.count,
      isHTTPS: true,
    )
    let run = try #require(appState.captureRunLibrary.saveCapture(
      metadata: CaptureMetadata(name: "Checkout"),
      transactions: [saved],
      spaceId: appState.activeSpaceId,
    ))
    let space = SessionSpace(name: "Default", access: .personal)
    appState.appStore.send(.sessions(.spacesChanged([appState.activeSpaceId: space])))
    appState.appStore.send(.sessions(.libraryLoaded(SessionsRequest.Value(runs: [run]))))
    appState.selectedSidebarSection = .sessions
    appState.openSession(run)
    return try #require(appState.captureRunLibrary.snapshotTransactions.first).id
  }

  @Test
  func `Show opens the request on the page that lists it already`() async throws {
    let appState = try makeAppState()
    let id = UUID()
    try await capture(id, in: appState)
    appState.selectedSidebarSection = .hostFilter("api.example.com")

    appState.showRepeatedRequest(id)
    #expect(appState.selectedSidebarSection == .hostFilter("api.example.com"))
    #expect(appState.appStore.traffic.pendingSelection == id)
  }

  @Test(arguments: [SidebarSection.rules, .collections, .hostFilter("other.example.com")])
  func `Show goes to all traffic from a page that can't list the request`(page: SidebarSection) async throws {
    let appState = try makeAppState()
    let id = UUID()
    try await capture(id, in: appState)
    appState.selectedSidebarSection = page
    appState.isManagingSpaces = true

    appState.showRepeatedRequest(id)
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(!appState.isManagingSpaces)
    #expect(appState.appStore.traffic.pendingSelection == id)
  }

  @Test
  func `Show goes to a muted host's own page, the only one that lists it`() async throws {
    let appState = try makeAppState()
    let id = UUID()
    try await capture(id, in: appState)
    appState.toggleMute(host: "api.example.com")
    try #require(appState.isHostMuted("api.example.com"))
    appState.selectedSidebarSection = .allTraffic

    appState.showRepeatedRequest(id)
    #expect(appState.selectedSidebarSection == .hostFilter("api.example.com"))
    #expect(appState.appStore.traffic.pendingSelection == id)
  }

  @Test
  func `Show closes the breakpoint queue over the list`() async throws {
    let appState = try makeAppState()
    let id = UUID()
    try await capture(id, in: appState)
    let waiting = UUID()
    appState.appStore.send(.traffic(.queue(.openRequested(orderedIds: [waiting]))))
    try #require(appState.appStore.traffic.queue.isPresented)

    appState.showRepeatedRequest(id)
    #expect(!appState.appStore.traffic.queue.isPresented)
  }

  @Test
  func `Show on a request cleared since says that it is gone, and stays`() throws {
    let appState = try makeAppState()
    appState.selectedSidebarSection = .rules

    appState.showRepeatedRequest(UUID())
    let gone = try #require(toasts("This request is no longer captured").last)
    #expect(gone.kind == .failure)
    #expect(appState.selectedSidebarSection == .rules)
    #expect(appState.appStore.traffic.pendingSelection == nil)
    ToastCenter.shared.dismiss(gone.id)
  }

  @Test
  func `the toast's Show goes to its request`() async throws {
    let appState = try makeAppState()
    let id = UUID()
    try await capture(id, in: appState)
    appState.selectedSidebarSection = .rules

    appState.repeatIsHidden(id)
    let sent = try #require(toasts("Sent again").last)
    #expect(sent.actionTitle == "Show")
    ToastCenter.shared.performAction(of: sent.id)
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(appState.appStore.traffic.pendingSelection == id)
  }

  @Test
  func `a request sent from the Collections list says its status, and Show goes to it`() async throws {
    let appState = try makeAppState()
    let id = UUID()
    try await capture(id, in: appState)
    appState.selectedSidebarSection = .collections

    appState.savedRequestSent("Login", statusCode: 200, transactionID: id)
    let sent = try #require(toasts("Sent “Login” · 200").last)
    #expect(sent.actionTitle == "Show")
    ToastCenter.shared.performAction(of: sent.id)
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(appState.isShownFromCollections)
    #expect(appState.appStore.traffic.pendingSelection == id)
  }

  @Test
  func `without an answer the toast only says that the request was sent`() throws {
    let appState = try makeAppState()
    appState.savedRequestSent("Login", statusCode: nil, transactionID: UUID())
    let sent = try #require(toasts("Sent “Login”").last)
    #expect(sent.actionTitle == "Show")
    ToastCenter.shared.dismiss(sent.id)
  }

  @Test(arguments: [TrafficListCover.anotherPage, .anotherWindow, .breakpointQueue, .spacesManager])
  func `the toast comes where the list is out of sight`(behind cover: TrafficListCover) async throws {
    let appState = try makeAppState()
    appState.isProxyRunning = true
    defer { appState.isProxyRunning = false }
    let window = MainWindowDouble()
    appState.mainWindow = window
    appState.selectedSidebarSection = .allTraffic
    let request = RepeatableRequest(
      id: old,
      source: .transaction,
      name: "",
      method: "GET",
      urlString: "https://api.example.com/orders",
    )
    appState.appStore.send(.traffic(.repeatButtonTapped(request, from: .command(openedRow: nil))))
    try await capture(new, in: appState)
    #expect(appState.appStore.traffic.awaitedRepeat?.id == new)
    #expect(toasts("Sent again").isEmpty)

    cover.put(before: appState, in: window)
    try await capture(UUID(), in: appState)
    #expect(appState.appStore.traffic.awaitedRepeat == nil)
    try await wait { !toasts("Sent again").isEmpty }
    try await capture(UUID(), in: appState)
    #expect(toasts("Sent again").count == 1)
    dismissToasts()
  }
}
