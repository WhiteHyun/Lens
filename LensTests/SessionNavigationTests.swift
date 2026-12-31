import AppFeature
import ComposableArchitecture
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import SessionsFeature
import Testing
import TrafficFeature
@testable import Lens
@testable import ProxyEngine

@MainActor
struct SessionNavigationTests {
  private func makeAppState() throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return AppState(persistence: persistence)
  }

  private func save(_ name: String, in appState: AppState) throws -> CaptureRunSummary {
    try #require(appState.captureRunLibrary.saveCapture(
      metadata: CaptureMetadata(name: name),
      transactions: [transaction(), transaction()],
      spaceId: appState.activeSpaceId,
    ))
  }

  private func transaction() throws -> HttpTransaction {
    try HttpTransaction(
      sequenceNumber: 1,
      startTime: .now,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/orders")),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      clientAddress: nil,
    )
  }

  @Test
  func `stopping a recording lands on it, whatever the list was narrowed to`() async throws {
    let appState = try makeAppState()
    appState.appStore.send(.sessions(.binding(.set(\.filter, .archived))))
    appState.appStore.send(.sessions(.binding(.set(\.searchText, "checkout"))))
    try appState.captureRunLibrary.openRun(save("Read before", in: appState))
    appState.startRecording(CaptureMetadata(name: "Login"))

    await appState.stopRecording()

    let recorded = try #require(appState.captureRunLibrary.runs(forSpace: appState.activeSpaceId).first { $0.name == "Login" })
    #expect(appState.selectedSidebarSection == .sessions)
    #expect(!appState.captureRunLibrary.isViewingSnapshot)
    #expect(appState.appStore.sessions.filter == .all)
    #expect(appState.appStore.sessions.searchText.isEmpty)
    #expect(appState.appStore.sessions.selectedRunID == recorded.id)
  }

  @Test
  func `stopping a recording closes it if it was opened while it recorded`() async throws {
    let appState = try makeAppState()
    let library = appState.captureRunLibrary
    appState.startRecording(CaptureMetadata(name: "Login"))
    for _ in 0 ..< 300 where library.runs(forSpace: appState.activeSpaceId).isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    let recording = try #require(library.runs(forSpace: appState.activeSpaceId).first)
    library.openRun(recording)

    await appState.stopRecording()
    #expect(!library.isViewingSnapshot)
    #expect(appState.appStore.sessions.selectedRunID == recording.id)
  }

  @Test
  func `stopping when nothing records goes nowhere`() async throws {
    let appState = try makeAppState()
    await appState.stopRecording()
    #expect(appState.selectedSidebarSection == .allTraffic)
  }

  @Test
  func `a session asked for closes the one that is open`() throws {
    let appState = try makeAppState()
    let (open, other) = try (save("Open", in: appState), save("Other", in: appState))
    appState.selectedSidebarSection = .sessions
    appState.captureRunLibrary.openRun(open)

    appState.showSession(open.id)
    #expect(appState.captureRunLibrary.openedRun?.id == open.id)
    appState.showSession(other.id)
    #expect(!appState.captureRunLibrary.isViewingSnapshot)
    #expect(appState.appStore.sessions.selectedRunID == other.id)
  }

  @Test
  func `an open session stays open behind Rules and Collections as it was`() throws {
    let appState = try makeAppState()
    try appState.captureRunLibrary.openRun(save("Open", in: appState))
    let row = try #require(appState.captureRunLibrary.snapshotTransactions.last?.id)
    appState.appStore.send(.traffic(.selectionChanged(row)))
    appState.captureRunLibrary.reading.filter.searchText = "example"
    appState.captureRunLibrary.reading.topRowID = row

    for section in [SidebarSection.rules, .collections, .sessions] {
      appState.selectedSidebarSection = section
      #expect(appState.captureRunLibrary.isViewingSnapshot)
      #expect(appState.appStore.traffic.selectedTransactionId == row)
      #expect(appState.captureRunLibrary.reading.filter.searchText == "example")
      #expect(appState.captureRunLibrary.reading.topRowID == row)
    }
    appState.switchWorkspace(to: .collections)
    appState.switchWorkspace(to: .traffic)
    #expect(appState.isSessionInFront)
  }

  @Test(arguments: [SidebarSection.allTraffic, .hostFilter("api.example.com"), .deviceFilter(.thisMac)])
  func `a page of the live capture takes the open session's place`(section: SidebarSection) throws {
    let appState = try makeAppState()
    try appState.captureRunLibrary.openRun(save("Open", in: appState))
    appState.appStore.send(.traffic(.selectionChanged(appState.captureRunLibrary.snapshotTransactions.first?.id)))

    appState.selectedSidebarSection = section
    #expect(!appState.captureRunLibrary.isViewingSnapshot)
    #expect(appState.appStore.traffic.selectedTransactionId == nil)
    #expect(!appState.appStore.traffic.isDockOpen)
  }

  @Test
  func `another session starts from the top, newest first`() throws {
    let appState = try makeAppState()
    let library = appState.captureRunLibrary
    try library.openRun(save("First", in: appState))
    library.reading.sort = TrafficSort(column: .status, ascending: true)
    library.reading.topRowID = UUID()

    try library.openRun(save("Second", in: appState))
    #expect(library.reading.sort == .newestFirst)
    #expect(library.reading.topRowID == nil)
  }

  @Test(arguments: [SidebarSection.rules, .sessions, .collections])
  func `a request shown in Traffic is asked for once the open session has closed`(section: SidebarSection) async throws {
    let appState = try makeAppState()
    let id = try await appState.capture("https://api.example.com/orders")
    try appState.captureRunLibrary.openRun(save("Open", in: appState))
    appState.appStore.send(.traffic(.selectionChanged(appState.captureRunLibrary.snapshotTransactions.first?.id)))
    appState.selectedSidebarSection = section

    appState.showInTraffic(id)
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(!appState.captureRunLibrary.isViewingSnapshot)
    #expect(appState.appStore.traffic.pendingSelection == id)
    appState.appStore.send(.traffic(.pendingSelectionResolved(isListed: true)))
    #expect(appState.appStore.traffic.selectedTransactionId == id)
  }

  @Test
  func `chat works on the live capture while the session is behind another page`() throws {
    let appState = try makeAppState()
    try appState.captureRunLibrary.openRun(save("Open", in: appState))
    appState.trafficChat.isPresented = true

    appState.selectedSidebarSection = .sessions
    #expect(appState.isSessionInFront)
    #expect(appState.chatRequestActions == nil)
    appState.selectedSidebarSection = .rules
    #expect(!appState.isSessionInFront)
    #expect(appState.chatRequestActions != nil)
  }
}
