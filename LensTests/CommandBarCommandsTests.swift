import AppFeature
import CommandBarFeature
import ComposableArchitecture
import Dependencies
import Foundation
import LensCoreKit
import LensDatabase
import LensPersistence
import RulesFeature
import SpaceAccessClient
import SQLiteData
import Testing
@testable import Lens
@testable import ProxyEngine
@testable import ToastUI
@testable import TrafficFeature

@MainActor
struct CommandBarCommandsTests {
  private func makeAppState(mapLocalRules: [MapLocalRule] = []) throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return AppState(mapLocalRules: mapLocalRules, persistence: persistence, spaceAccess: .personal)
  }

  private func record(
    _ urlString: String,
    from clientAddress: String? = nil,
    in appState: AppState,
  ) async throws -> UUID {
    let id = UUID()
    let url = try #require(URL(string: urlString))
    try appState.coordinator.trafficStore.recordNewRequest(
      id: id,
      method: "GET",
      url: url,
      host: #require(url.host()),
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
      clientAddress: clientAddress,
    )
    for _ in 0 ..< 50 where appState.coordinator.trafficStore.transaction(byId: id) == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    return id
  }

  private func mirrored(_ id: UUID, in appState: AppState) async throws {
    for _ in 0 ..< 100 where appState.trafficMirror.transaction(byId: id) == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(appState.trafficMirror.transaction(byId: id) != nil)
  }

  private func provideItems(_ appState: AppState) throws {
    let database = try LensDatabase.makeTemporary()
    appState.commandRegistry.provide("items") {
      withDependencies { $0.defaultDatabase = database } operation: { appState.itemCommands() }
    }
  }

  private func run(_ id: String, in appState: AppState) async {
    _ = appState.commandRegistry.commands()
    await appState.commandRegistry.run(id)
  }

  @Test
  func `a rule in the active Space opens on the Rules page`() async throws {
    let rule = MapLocalRule(name: "Mock orders", matchPattern: "*/orders", responseSource: .inlineBody)
    let appState = try makeAppState(mapLocalRules: [rule])
    try provideItems(appState)

    let command = try #require(appState.commandRegistry.commands().first { $0.id == "rule.\(rule.id.uuidString)" })
    #expect(command.title == "Mock orders")
    #expect(command.kind == .rule)
    #expect(command.symbol == "doc.fill")

    await run(command.id, in: appState)
    #expect(appState.selectedSidebarSection == .rules)
    #expect(appState.appStore.rules.pendingFocus == rule.id)
  }

  @Test
  func `a captured host filters the traffic to it`() async throws {
    let appState = try makeAppState()
    let id = try await record("https://api.example.com/orders", in: appState)
    try await mirrored(id, in: appState)
    try provideItems(appState)
    let command = try #require(appState.commandRegistry.commands().first { $0.id == "host.api.example.com" })
    #expect(command.title == "Show Only api.example.com")

    await run("host.api.example.com", in: appState)
    #expect(appState.selectedSidebarSection == .hostFilter("api.example.com"))
  }

  @Test
  func `what is about a request is offered only with one selected`() async throws {
    let appState = try makeAppState()
    let id = try await record("https://api.example.com/orders", in: appState)
    let ids = { appState.trafficCommands().map(\.command.id) }
    let withRequest = [
      "traffic.repeat",
      "traffic.editRepeat",
      "traffic.openInCollections",
      "traffic.copyCURL",
      "traffic.clear",
    ]

    #expect(ids() == ["traffic.clear"])
    appState.appStore.send(.traffic(.selectionChanged(id)))
    #expect(ids() == withRequest)
    appState.appStore.send(.traffic(.detailDismissed))
    #expect(ids() == withRequest)
  }

  @Test
  func `repeating, editing and a new chat each have a symbol of their own`() async throws {
    let appState = try makeAppState()
    let id = try await record("https://api.example.com/orders", in: appState)
    appState.appStore.send(.traffic(.selectionChanged(id)))
    let commands = (appState.trafficCommands() + appState.chatCommands()).map(\.command)
    let symbols = ["traffic.repeat", "traffic.editRepeat", "chat.new"].map { id in
      commands.first { $0.id == id }?.symbol
    }
    #expect(symbols == ["arrow.clockwise", "square.and.pencil", "plus.bubble"])
  }

  @Test
  func `Open in Collections and Copy as cURL have the name and the symbol of the menus`() async throws {
    let appState = try makeAppState()
    let id = try await record("https://api.example.com/orders", in: appState)
    appState.appStore.send(.traffic(.selectionChanged(id)))
    let commands = appState.trafficCommands().map(\.command)
    let collections = try #require(commands.first { $0.id == "traffic.openInCollections" })
    #expect(collections.title == "Open in Collections")
    #expect(collections.symbol == "folder")
    #expect(collections.shortcut == nil)
    let curl = try #require(commands.first { $0.id == "traffic.copyCURL" })
    #expect(curl.title == "Copy as cURL")
    #expect(curl.symbol == "terminal")
    #expect(curl.shortcut == nil)
  }

  @Test
  func `clearing traffic on Traffic empties the capture and the selection at once`() async throws {
    let appState = try makeAppState()
    let id = try await record("https://api.example.com/orders", in: appState)
    try await mirrored(id, in: appState)
    appState.appStore.send(.traffic(.selectionChanged(id)))
    #expect(appState.canClearTrafficPage)
    #expect(appState.clearTrafficTitle == "Clear All Traffic")

    appState.clearTrafficButtonTapped()
    #expect(appState.coordinator.trafficStore.transactions.isEmpty)
    #expect(appState.appStore.traffic.selectedTransactionId == nil)
  }

  @Test
  func `clearing traffic on a host's page removes that host's traffic only`() async throws {
    let appState = try makeAppState()
    let orders = try await record("https://api.example.com/orders", in: appState)
    let image = try await record("https://cdn.example.com/logo.png", in: appState)
    let users = try await record("https://api.example.com/users", in: appState)
    for id in [orders, image, users] {
      try await mirrored(id, in: appState)
    }

    appState.selectedSidebarSection = .hostFilter("api.example.com")
    #expect(appState.clearTrafficTitle == "Clear Traffic for api.example.com")
    #expect(appState.trafficCommands().map(\.command.title) == ["Clear Traffic for api.example.com"])

    appState.clearTrafficButtonTapped()
    #expect(appState.coordinator.trafficStore.transactions.map(\.id) == [image])
    #expect(appState.coordinator.trafficStore.transactionCount(forHost: "api.example.com") == 0)
    #expect(appState.coordinator.trafficStore.transactionCount(forHost: "cdn.example.com") == 1)
  }

  @Test
  func `clearing traffic on a device's page keeps what other devices sent`() async throws {
    let appState = try makeAppState()
    let phone = try await record("https://api.example.com/orders", from: "192.168.0.12", in: appState)
    let mac = try await record("https://api.example.com/orders", from: "127.0.0.1", in: appState)
    for id in [phone, mac] {
      try await mirrored(id, in: appState)
    }

    appState.selectedSidebarSection = .deviceFilter(.device("192.168.0.12"), host: "cdn.example.com")
    appState.clearTrafficButtonTapped()
    #expect(appState.coordinator.trafficStore.transactions.map(\.id) == [phone, mac])

    appState.selectedSidebarSection = .deviceFilter(.device("192.168.0.12"))
    appState.clearTrafficButtonTapped()
    #expect(appState.coordinator.trafficStore.transactions.map(\.id) == [mac])
    #expect(appState.coordinator.trafficStore.clientRoster.client(.device("192.168.0.12")) == nil)
  }

  @Test
  func `⌘K clears only while a Traffic page is open; the command bar clears everything from elsewhere`() async throws {
    let appState = try makeAppState()
    let id = try await record("https://api.example.com/orders", in: appState)
    try await mirrored(id, in: appState)

    appState.selectedSidebarSection = .rules
    #expect(!appState.canClearTrafficPage)
    #expect(appState.clearTrafficTitle == "Clear All Traffic")

    #expect(appState.trafficCommands().map(\.command.id) == ["traffic.clear"])
    appState.clearTrafficButtonTapped()
    #expect(appState.coordinator.trafficStore.transactions.isEmpty)
  }

  @Test
  func `clearing traffic while a session is open leaves the session's row selected`() async throws {
    let appState = try makeAppState()
    let id = try await record("https://api.example.com/orders", in: appState)
    try await mirrored(id, in: appState)
    let library = appState.captureRunLibrary
    try library.openRun(#require(library.saveCapture(
      metadata: CaptureMetadata(name: "Open"),
      transactions: appState.trafficMirror.transactions,
      spaceId: appState.activeSpaceId,
    )))
    appState.selectedSidebarSection = .sessions
    let row = try #require(library.snapshotTransactions.first?.id)
    appState.appStore.send(.traffic(.selectionChanged(row)))

    appState.clearTrafficButtonTapped()
    #expect(appState.coordinator.trafficStore.transactions.isEmpty)
    #expect(appState.appStore.traffic.selectedTransactionId == row)
    #expect(appState.appStore.traffic.isDockOpen)
  }

  @Test
  func `the toast's Undo brings cleared requests back from another page, too`() async throws {
    let appState = try makeAppState()
    let orders = try await record("https://api.example.com/orders", in: appState)
    let users = try await record("https://api.example.com/users", in: appState)
    try await mirrored(users, in: appState)
    appState.selectedSidebarSection = .rules

    appState.clearTrafficButtonTapped()
    let toast = try #require(ToastCenter.shared.queue.toasts.last { $0.topic == .removedTraffic })
    #expect(toast.message == "Cleared 2 requests")
    #expect(toast.actionTitle == "Undo")
    ToastCenter.shared.performAction(of: toast.id)
    #expect(!ToastCenter.shared.queue.toasts.contains { $0.topic == .removedTraffic })

    #expect(appState.coordinator.trafficStore.transactions.map(\.id) == [orders, users])
    try await mirrored(orders, in: appState)
    #expect(appState.trafficMirror.transactions.map(\.id) == [orders, users])
    #expect(!appState.trafficUndo.keepsRequests)
  }

  @Test
  func `Clear is there while cleared requests can still come back, and lets go of them`() async throws {
    let appState = try makeAppState()
    let id = try await record("https://api.example.com/orders", in: appState)
    try await mirrored(id, in: appState)
    appState.clearTrafficButtonTapped()
    for _ in 0 ..< 100 where !appState.trafficMirror.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(appState.trafficMirror.isEmpty)
    #expect(appState.canClearTrafficPage)
    #expect(appState.trafficCommands().map(\.command.id) == ["traffic.clear"])

    appState.clearTrafficButtonTapped()
    #expect(!appState.trafficUndo.keepsRequests)
    #expect(!appState.canClearTrafficPage)
    #expect(appState.trafficCommands().isEmpty)
  }

  @Test
  func `Clear Traffic in a sidebar row's menu takes the row's requests and opens no page`() async throws {
    let appState = try makeAppState()
    let phone = try await record("https://api.example.com/orders", from: "192.0.2.10", in: appState)
    let mac = try await record("https://api.example.com/users", from: "127.0.0.1", in: appState)
    try await mirrored(mac, in: appState)
    appState.selectedSidebarSection = .rules

    appState.clearTrafficButtonTapped(for: TrafficPage(device: .device("192.0.2.10")))
    #expect(appState.coordinator.trafficStore.transactions.map(\.id) == [mac])
    #expect(appState.selectedSidebarSection == .rules)
    let toast = try #require(ToastCenter.shared.queue.toasts.last { $0.topic == .removedTraffic })
    #expect(toast.message == "Cleared 1 request")
    ToastCenter.shared.performAction(of: toast.id)
    #expect(appState.coordinator.trafficStore.transactions.map(\.id) == [phone, mac])
  }

  @Test
  func `Clear Traffic on a row with nothing left keeps what was cleared before`() async throws {
    let appState = try makeAppState()
    let id = try await record("https://api.example.com/orders", from: "192.0.2.10", in: appState)
    try await mirrored(id, in: appState)
    let page = TrafficPage(device: .device("192.0.2.10"))
    appState.clearTrafficButtonTapped(for: page)
    for _ in 0 ..< 100 where !appState.trafficMirror.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(appState.trafficMirror.isEmpty)

    appState.clearTrafficButtonTapped(for: page)
    #expect(appState.trafficUndo.keepsRequests)
  }

  @Test
  func `under Manage Spaces ⌘Z is not for the capture`() async throws {
    let appState = try makeAppState()
    let id = try await record("https://api.example.com/orders", in: appState)
    try await mirrored(id, in: appState)
    let undoManager = UndoManager()
    appState.trafficUndo.pageShown(UUID(), undoManager: undoManager, tools: nil)
    appState.clearTrafficButtonTapped()
    #expect(undoManager.undoMenuItemTitle == "Undo Clear Traffic")

    appState.isManagingSpaces = true
    #expect(!undoManager.canUndo)
    appState.isManagingSpaces = false
    undoManager.undo()
    #expect(appState.coordinator.trafficStore.transactions.map(\.id) == [id])
  }
}
