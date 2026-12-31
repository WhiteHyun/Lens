import AppKit
import BreakpointQueueFeature
import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import Testing
@testable import TrafficFeature

@MainActor
struct TrafficUndoPageTests {
  private let old: [UUID] = (0 ..< 4).map { UUID($0) }
  private let new: [UUID] = (100 ..< 103).map { UUID($0) }

  private func undoManager(of page: HostedPage) throws -> UndoManager {
    try #require(page.window.undoManager)
  }

  private func record(_ ids: [UUID], on page: HostedPage) async throws {
    for id in ids {
      page.record(id)
    }
    let count = page.capture.transactions.count + ids.count
    try await page.wait { page.tools.listedRows.count == count }
  }

  private func select(_ rows: [UUID], opened: UUID?, on page: HostedPage) async throws -> TrafficListSelectionModel {
    var selection = TrafficListSelectionModel()
    selection.selectAll(rows, start: opened)
    page.show(TrafficSelection(row: opened, isOpen: opened != nil, rows: selection))
    try await page.wait { page.tools.listSelection == selection }
    return selection
  }

  @Test
  func `Edit › Undo says what it brings back`() async throws {
    let page = HostedPage()
    try await record(old, on: page)
    #expect(page.undoCommand == nil)

    page.undo.delete([old[0]])
    #expect(page.undoCommand == "Undo Delete Request")
    page.undo.delete([old[1], old[2]])
    #expect(page.undoCommand == "Undo Delete Requests")
    page.undo.clear()
    #expect(page.undoCommand == "Undo Clear Traffic")

    page.chooseUndo()
    #expect(page.capture.transactions.map(\.id) == [old[3]])
    #expect(page.undoCommand == nil)
  }

  @Test
  func `⌘Z in the search field takes back what was typed there first`() async throws {
    let page = HostedPage()
    try await record(old, on: page)
    let field = try #require(page.searchField)
    page.window.makeFirstResponder(field)
    let editor = try #require(page.window.firstResponder as? NSTextView)
    editor.insertText("orders", replacementRange: editor.selectedRange())
    try await page.wait { page.undoCommand != nil }
    page.undo.clear()

    #expect(page.undoCommand == "Undo Typing")
    page.chooseUndo()
    #expect(editor.string.isEmpty)
    #expect(page.capture.transactions.isEmpty)

    page.window.makeFirstResponder(nil)
    #expect(page.undoCommand == "Undo Clear Traffic")
    page.chooseUndo()
    #expect(page.capture.transactions.map(\.id) == old)
  }

  @Test
  func `the open request opens again at its place, with its marker, and nothing counts as new`() async throws {
    let page = HostedPage()
    try await record(old, on: page)
    page.store.send(.selectionChanged(old[2]))
    page.tools.addMarker(startingAt: page.capture.transaction(byId: old[1]))
    let undoManager = try undoManager(of: page)

    page.undo.clear()
    #expect(page.store.selectedTransactionId == nil)
    #expect(undoManager.undoMenuItemTitle == "Undo Clear Traffic")
    try await page.wait { page.tools.rows.isEmpty }
    #expect(page.tools.markers.isEmpty)

    undoManager.undo()
    try await page.wait { page.placement.openedRow == old[2] }
    #expect(page.store.isDockOpen)
    #expect(page.tools.listedRows.map(\.id) == old.reversed())
    #expect(page.tools.markers.map(\.after) == [1])
    #expect(page.placement.following.since == page.tools.highWater)
  }

  @Test
  func `a request opened since stays open, and the ones that came after it are still the new ones`() async throws {
    let page = HostedPage()
    try await record(old, on: page)
    page.store.send(.selectionChanged(old[0]))
    page.undo.clear()
    try await page.wait { page.tools.rows.isEmpty }

    try await record([new[0]], on: page)
    page.store.send(.selectionChanged(new[0]))
    try await page.wait { page.placement.openedRow == new[0] }
    try await record([new[1], new[2]], on: page)
    #expect(page.placement.following.since == 1)

    try undoManager(of: page).undo()
    try await page.wait { page.tools.listedRows.count == 7 }
    #expect(page.store.selectedTransactionId == new[0])
    #expect(page.placement.following.isHeld)
    #expect(page.placement.following.since == 5)
    #expect(page.tools.highWater == 7)
  }

  @Test
  func `several selected rows come back selected with the dock closed`() async throws {
    let page = HostedPage()
    try await record(old, on: page)
    let selection = try await select(Array(old.prefix(3)), opened: nil, on: page)

    page.undo.delete(Set(old.prefix(3)))
    try await page.wait { page.tools.listSelection.ids.isEmpty }
    try undoManager(of: page).undo()
    try await page.wait { page.tools.listSelection == selection }
    #expect(page.store.selectedTransactionId == nil)

    page.undo.clear()
    try await page.wait { page.tools.rows.isEmpty }
    try undoManager(of: page).undo()
    try await page.wait { page.tools.listSelection == selection }
    #expect(page.store.selectedTransactionId == nil)
  }

  @Test
  func `several selected rows come back selected with the dock on one of them`() async throws {
    let page = HostedPage()
    try await record(old, on: page)
    let selection = try await select(Array(old.prefix(3)), opened: old[1], on: page)

    page.undo.delete(Set(old.prefix(3)))
    #expect(!page.store.isDockOpen)
    try await page.wait { page.tools.listSelection.ids.isEmpty }
    try undoManager(of: page).undo()
    try await page.wait { page.tools.listSelection == selection }
    #expect(page.store.selectedTransactionId == old[1])
    #expect(page.store.isDockOpen)
  }

  @Test
  func `with a search in bodies on, the open request opens again`() async throws {
    let page = HostedPage(filter: TrafficFilter(searchText: "paid", searchTarget: .bodies), core: SearchingCore())
    try await record(old, on: page)
    page.store.send(.selectionChanged(old[2]))
    try await page.wait { page.placement.openedRow == old[2] }

    page.undo.clear()
    try await page.wait { page.tools.rows.isEmpty && page.placement.openedRow == nil }
    try undoManager(of: page).undo()
    try await page.wait { page.placement.openedRow == old[2] }
    #expect(page.store.isDockOpen)
  }

  @Test
  func `with a search in bodies on, several rows come back selected with the dock on one of them`() async throws {
    let page = HostedPage(filter: TrafficFilter(searchText: "paid", searchTarget: .bodies), core: SearchingCore())
    try await record(old, on: page)
    let selection = try await select(Array(old.prefix(3)), opened: old[1], on: page)

    page.undo.clear()
    try await page.wait { page.tools.rows.isEmpty && page.tools.listSelection.ids.isEmpty }
    try undoManager(of: page).undo()
    try await page.wait { page.tools.listSelection == selection }
    #expect(page.store.selectedTransactionId == old[1])
    #expect(page.store.isDockOpen)
  }

  @Test
  func `a request the page or a filter hides comes back unselected`() async throws {
    let page = HostedPage()
    try await record(old, on: page)
    page.store.send(.selectionChanged(old[0]))
    page.undo.clear()
    try await page.wait { page.tools.rows.isEmpty }
    page.address.host = "other.example.test"

    try undoManager(of: page).undo()
    try await page.wait { page.tools.returningSelection == nil }
    #expect(page.capture.transactions.map(\.id) == old)
    #expect(page.store.selectedTransactionId == nil)

    page.address.host = nil
    try await page.wait { page.tools.listedRows.count == 4 }
    #expect(page.store.selectedTransactionId == nil)
  }

  @Test
  func `⌘Z leaves the capture alone while the breakpoint queue is there`() async throws {
    let page = HostedPage()
    try await record(old, on: page)
    page.undo.clear()
    let undoManager = try undoManager(of: page)
    #expect(undoManager.canUndo)

    let waiting = BreakpointInterception.held("https://api.example.test/orders", at: 0)
    page.breakpoints.applyMirror(BreakpointQueueSnapshot(isArmed: true, interceptions: [waiting]))
    page.store.send(.queue(.openRequested(orderedIds: [waiting.id])))
    try await page.wait { !undoManager.canUndo }
    #expect(page.store.queue.isPresented)
    page.store.send(.queue(.dismissed))
    try await page.wait { undoManager.canUndo }
    undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == old)
  }

  @Test
  func `a page that closes takes its steps out of the window`() async throws {
    let page = HostedPage()
    try await record(old, on: page)
    page.undo.clear()
    let undoManager = try undoManager(of: page)
    #expect(undoManager.canUndo)

    page.address.isTraffic = false
    try await page.wait { !undoManager.canUndo }
    #expect(page.undo.keepsRequests)

    page.address.isTraffic = true
    try await page.wait { undoManager.canUndo }
    undoManager.undo()
    #expect(page.capture.transactions.map(\.id) == old)
  }
}

extension HostedPage {
  fileprivate var undoCommand: String? {
    let item = NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    return window.validateMenuItem(item) ? item.title : nil
  }

  fileprivate func chooseUndo() {
    window.tryToPerform(Selector(("undo:")), with: nil)
  }

  fileprivate var searchField: NSTextField? {
    var views = [window.contentView].compactMap(\.self)
    while let view = views.popLast() {
      if let field = view as? NSTextField, field.isEditable {
        return field
      }
      views += view.subviews
    }
    return nil
  }
}

final class SearchingCore: CoreClient {
  let proxyListener: ProxyListener = .init()
  private(set) var armedStates: [Bool] = []

  func searchMatches(_ conditions: [TrafficSearchCondition], in ids: [UUID]) async -> [TrafficSearchMatch]? {
    ids.map { TrafficSearchMatch(id: $0, answers: conditions.map { _ in .met }) }
  }

  func startProxy(with _: ProxyConfiguration) async throws -> ProxyEndpoint {
    throw CoreUnavailable()
  }

  func stopProxy() async throws {
  }

  func refreshAdvertisedEndpoint() -> ProxyEndpoint? {
    nil
  }

  func advertisedEndpoint(for endpoint: ProxyEndpoint) -> ProxyEndpoint {
    endpoint
  }

  func setInspectedHosts(_: [String]) {
  }

  func clearTraffic(_: Set<UUID>?, removal _: UUID) async -> TrafficRemovalResult? {
    nil
  }

  func deleteTransactions(_: Set<UUID>, removal _: UUID) async -> TrafficRemovalResult? {
    nil
  }

  func restoreTraffic(_: UUID) async -> Bool {
    false
  }

  func setCapturePaused(_: Bool) {
  }

  func setHighlightColor(_: HighlightColor?, forTransaction _: UUID) {
  }

  func setBreakpointsArmed(_ isArmed: Bool) {
    armedStates.append(isArmed)
  }

  func resumeInterception(_: UUID, with _: BreakpointInterception) {
  }

  func resumeInterceptionUnchanged(_: UUID) {
  }

  func dropInterception(_: UUID) {
  }

  func breakpointQueue() -> AsyncStream<BreakpointQueueSnapshot> {
    .finished
  }

  func currentBreakpointQueue() async -> BreakpointQueueSnapshot {
    .init(isArmed: false, interceptions: [])
  }

  func rulesChanged(inSpace _: UUID) {
  }

  func setTeamUser(_: UUID?) {
  }

  func setTeamWorkspaceRules(_: TeamWorkspaceRules) {
  }

  func proxyDevices() -> AsyncStream<ProxyDevices> {
    .finished
  }

  func answerProxyDevice(_: String, allows _: Bool) {
  }

  func forgetProxyDevices() {
  }

  func mapLocalMatchCounts() -> AsyncStream<[UUID: MapLocalMatchCount]> {
    .finished
  }

  func currentMapLocalMatchCounts() async -> [UUID: MapLocalMatchCount] {
    [:]
  }

  func resetMapLocalMatchCounts(_: Set<UUID>) {
  }

  func trafficBatches() -> AsyncStream<TrafficMirrorBatch> {
    .finished
  }

  func bodies(for _: UUID) async -> TrafficBodies? {
    nil
  }

  func cancelSend(_: UUID) {
  }

  func sendRequest(_: RepeatableRequest, appliesRules _: Bool, transactionID _: UUID) async -> String? {
    nil
  }

  func watchProbe(_: CaptureProbeMatcher) -> AsyncStream<TrafficRow> {
    .finished
  }

  func recordingEvents() -> RecordingSubscription {
    .none
  }

  func recordingStateChanged(_: Bool) {
  }

  func fullCapture() async -> [TrafficBodies] {
    []
  }
}
