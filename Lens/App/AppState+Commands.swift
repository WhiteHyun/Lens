import AlertUI
import AppFeature
import AppKit
import BreakpointQueueFeature
import CollectionsFeature
import CommandBarFeature
import ComposableArchitecture
import DesignTokens
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import ProxyEngine
import RequestWindowFeature
import SessionsFeature
import SQLiteData
import TrafficFeature
import TransactionDetailUI
import WorkspaceChromeUI

struct CommandBarOrigin {
  var place: KeyboardPlace?
  weak var window: NSWindow?
}

extension AppState {
  @discardableResult
  func toggleCommandBar(from front: NSWindow? = NSApp.keyWindow) -> Bool {
    if let mainWindow, mainWindow.alphaValue == 0 {
      return true
    }
    guard let mainWindow, mainWindow.isVisible || mainWindow.isMiniaturized else {
      if !commandBarStore.isPresented {
        commandBarStore.send(.toggleButtonTapped)
      }
      return false
    }
    let isBehind = front != nil && front !== mainWindow
    if commandBarStore.isPresented {
      if isBehind {
        bringMainWindowForward()
      } else {
        commandBarStore.send(.toggleButtonTapped)
      }
      return true
    }
    guard mainWindow.attachedSheet == nil, !LensDialogPresence.isPresenting(in: mainWindow) else { return true }
    if commandBarOrigin == nil {
      commandBarOrigin = CommandBarOrigin(place: KeyboardPlace(in: mainWindow), window: isBehind ? front : nil)
    }
    bringMainWindowForward()
    mainWindow.makeFirstResponder(nil)
    commandBarStore.send(.toggleButtonTapped)
    return true
  }

  func mainWindowOpened(commands windowCommands: @escaping () -> [AppCommand]) {
    commandRegistry.provide("window", windowCommands)
    commandRegistry.provide("history") { [weak self] in self?.historyCommands() ?? [] }
    commandRegistry.provide("traffic") { [weak self] in self?.trafficCommands() ?? [] }
    commandRegistry.provide("chat") { [weak self] in self?.chatCommands() ?? [] }
    commandRegistry.provide("items") { [weak self] in self?.itemCommands() ?? [] }
    commandBarStore.send(.commandsProvided)
  }

  func returnKeyboard(beforeCommand: Bool) async {
    guard let origin = commandBarOrigin else { return }
    await origin.place?.giveBack { !commandBarStore.isPresented && commandBarOrigin != nil }
    guard !commandBarStore.isPresented, commandBarOrigin != nil else { return }
    commandBarOrigin = nil
    if !beforeCommand, let window = origin.window, window.isVisible, mainWindow?.isKeyWindow == true {
      window.makeKeyAndOrderFront(nil)
    }
  }
}

extension AppState {
  var selectedTransaction: HttpTransaction? {
    guard appStore.traffic.comparison == nil else { return nil }
    return appStore.traffic.selectedTransactionId.flatMap { trafficMirror.awaitedTransaction(byId: $0) }
  }

  var repeatableTransaction: HttpTransaction? {
    chosenTransaction.flatMap { $0.canBeRepeated ? $0 : nil }
  }

  private var chosenTransaction: HttpTransaction? {
    captureRunLibrary.isViewingSnapshot ? selectedSessionTransaction : selectedTransaction
  }

  private var selectedSessionTransaction: HttpTransaction? {
    let traffic = appStore.traffic
    guard traffic.isDockOpen || !captureRunLibrary.reading.hasSeveralSelected else { return nil }
    return traffic.selectedTransactionId.flatMap { captureRunLibrary.snapshotTransaction(byId: $0) }
  }

  var canRepeatSelectedTransaction: Bool {
    repeatableTransaction != nil && appStore.traffic.repeatItem.isReady
  }

  func editAndRepeatSelectedTransaction() {
    guard let transaction = repeatableTransaction, readSessionBody(of: transaction) else { return }
    editAndRepeat(transaction)
  }

  func readSessionBody(of transaction: HttpTransaction) -> Bool {
    !captureRunLibrary.isViewingSnapshot || !captureRunLibrary.hydrate([transaction]).isEmpty
  }

  var trafficPage: TrafficPage {
    selectedSidebarSection.trafficPage ?? .wholeCapture
  }

  var canClearTrafficPage: Bool {
    selectedSidebarSection.trafficPage != nil && hasTrafficToClear
  }

  private var hasTrafficToClear: Bool {
    !trafficMirror.isEmpty || trafficUndo.keepsRequests
  }

  func makeTrafficUndo() -> TrafficUndo {
    TrafficUndo(
      capture: trafficMirror,
      store: appStore.scope(state: \.traffic, action: \.traffic),
      core: { [weak self] in self?.core },
      showsCapture: { [weak self] in self?.captureRunLibrary.isViewingSnapshot == false },
    )
  }

  var clearTrafficTitle: String {
    trafficPage.clearTitle()
  }

  func clearTrafficMenuItemSelected() {
    if let front = NSApp.mainWindow, let mainWindow, front !== mainWindow {
      return
    }
    guard !isKeyHeldDown else { return }
    clearTrafficButtonTapped()
  }

  func clearTrafficButtonTapped() {
    trafficUndo.clear(trafficPage)
  }

  func clearTrafficButtonTapped(for page: TrafficPage) {
    guard page.transactionCount(in: trafficMirror) > 0 else { return }
    trafficUndo.clear(page)
  }
}

extension AppState {
  var transactionInSight: HttpTransaction? {
    guard
      selectedSidebarSection.trafficPage != nil || isSessionInFront,
      !appStore.traffic.queue.isPresented, !isManagingSpaces, !isMainWindowCovered
    else { return nil }
    return chosenTransaction
  }

  func canOpenInCollections(_ transaction: HttpTransaction) -> Bool {
    appStore.traffic.access != .unavailable && transaction.canBeRepeated
  }

  var canSaveToCollection: Bool {
    appStore.traffic.access.canPersistWorkspaceChanges
  }

  func openInCollectionsCommandChosen() {
    guard let transaction = transactionInSight, canOpenInCollections(transaction) else { return }
    let store = appStore.scope(state: \.traffic, action: \.traffic)
    let space = store.activeSpaceId
    withBody(of: transaction) { openInCollections($0, space: space, store: store) }
  }

  func saveToCollectionCommandChosen() {
    guard let transaction = transactionInSight, canSaveToCollection else { return }
    withBody(of: transaction) { [appStore] transaction in
      appStore.send(.traffic(.saveRequestButtonTapped(RepeatableRequest(from: transaction))))
    }
  }

  func copyURLCommandChosen() {
    if let transaction = transactionInSight {
      TransactionCopyService.copyURL(transaction)
    }
  }

  func copyCURLCommandChosen() {
    if let transaction = transactionInSight {
      withBody(of: transaction) { TransactionCopyService.copyCURL($0) }
    }
  }

  private func withBody(of transaction: HttpTransaction, _ action: @escaping @MainActor (HttpTransaction) -> Void) {
    if readSessionBody(of: transaction) {
      trafficBodyLoader.then(transaction, action)
    }
  }
}

extension AppState {
  func trafficCommands() -> [AppCommand] {
    var commands = [AppCommand]()
    if !breakpointMirror.activeInterceptions.isEmpty {
      commands.append(AppCommand(command: Command(
        id: "traffic.breakpointQueue",
        title: "Open Breakpoint Queue",
        kind: .action,
        symbol: "hand.raised",
        keywords: ["breakpoint", "waiting", "paused", "held", "resume"],
      )) { [weak self] in self?.showBreakpointQueue() })
    }
    if !activeRules.breakpoints.isEmpty || !breakpointMirror.activeInterceptions.isEmpty {
      let isArmed = breakpointMirror.isArmed
      commands.append(AppCommand(command: Command(
        id: "traffic.breakpoints",
        title: isArmed ? "Turn Off Breakpoints" : "Turn On Breakpoints",
        kind: .action,
        symbol: isArmed ? "hand.raised.slash" : "hand.raised",
        keywords: ["breakpoint", "arm", "disarm", "pause", "stop"],
      )) { [weak self] in self?.core.setBreakpointsArmed(!isArmed) })
    }
    if canRepeatSelectedTransaction {
      commands.append(AppCommand(command: Command(
        id: "traffic.repeat",
        title: appStore.traffic.repeatItem.title,
        kind: .action,
        symbol: "arrow.clockwise",
        shortcut: "⌘R",
        keywords: ["repeat request", String(localized: "Repeat Request"), "replay", "resend"],
      )) { [weak self] in await self?.repeatSelectedTransaction() })
    }
    if repeatableTransaction != nil {
      commands.append(AppCommand(command: Command(
        id: "traffic.editRepeat",
        title: "Edit and Repeat",
        kind: .action,
        symbol: "square.and.pencil",
        shortcut: "⌘E",
        keywords: ["replay", "modify", "resend"],
      )) { [weak self] in self?.editAndRepeatSelectedTransaction() })
    }
    let transaction = transactionInSight
    if let transaction, canOpenInCollections(transaction) {
      commands.append(AppCommand(command: Command(
        id: "traffic.openInCollections",
        title: "Open in Collections",
        kind: .action,
        symbol: "folder",
        keywords: ["request", "edit"],
      )) { [weak self] in self?.openInCollectionsCommandChosen() })
    }
    if transaction != nil {
      commands.append(AppCommand(command: Command(
        id: "traffic.copyCURL",
        title: "Copy as cURL",
        kind: .action,
        symbol: "terminal",
        keywords: ["request", "command", "clipboard"],
      )) { [weak self] in self?.copyCURLCommandChosen() })
    }
    if hasTrafficToClear {
      commands.append(AppCommand(command: Command(
        id: "traffic.clear",
        verbatimTitle: clearTrafficTitle,
        kind: .action,
        symbol: "trash",
        shortcut: "⌘K",
        keywords: ["clear", "traffic", "delete", "remove", "empty"],
      )) { [weak self] in self?.clearTrafficButtonTapped() })
    }
    return commands
  }
}

extension AppState {
  func chatButtonTapped() {
    trafficChat.isPresented.toggle()
    if trafficChat.isPresented {
      attachOpenRequest()
    }
  }

  func newChatMenuItemSelected() {
    guard !isKeyHeldDown, !isMainWindowCovered else { return }
    showChat { $0.startConversation() }
  }

  func attachOpenRequest() {
    guard let request = openRequest, trafficChat.wantsOpenRequest(request, in: trafficMirror) else { return }
    attachToChat(request)
  }

  private var openRequest: UUID? {
    let traffic = appStore.traffic
    guard
      let page = selectedSidebarSection.trafficPage, traffic.isDockOpen, !traffic.queue.isPresented,
      let request = selectedTransaction
    else { return nil }
    let selected = trafficPlaces.place(on: page)?.selection.listedIDs ?? []
    return selected.count > 1 ? nil : request.id
  }

  func chatCommands() -> [AppCommand] {
    var commands = [AppCommand(command: Command(
      id: "chat.open",
      title: "Lens Chat",
      kind: .action,
      symbol: "bubble.left",
      shortcut: "⌘J",
      keywords: ["ai", "ask", "assistant"],
    )) { [weak self] in self?.showChat() }]
    guard !trafficChat.isExecuting else { return commands }
    commands.append(AppCommand(command: Command(
      id: "chat.new",
      title: "New Chat",
      kind: .action,
      symbol: "plus.bubble",
      shortcut: "⇧⌘J",
      keywords: ["ai", "ask", "assistant", "lens"],
    )) { [weak self] in self?.showChat { $0.startConversation() } })
    for conversation in trafficChat.conversations {
      commands.append(AppCommand(command: Command(
        id: "chat.\(conversation.id.uuidString)",
        verbatimTitle: conversation.title,
        kind: .chat,
        symbol: "bubble.left",
        keywords: ["chat"],
      )) { [weak self] in self?.showChat { $0.open(conversation.id) } })
    }
    return commands
  }

  private func showChat(_ change: (TrafficChat) -> Void = { _ in }) {
    if isManagingSpaces {
      isManagingSpaces = false
    }
    let shown = trafficChat.isPresented ? trafficChat.id : nil
    change(trafficChat)
    trafficChat.present()
    if trafficChat.id != shown {
      attachOpenRequest()
    }
  }
}

extension AppState {
  func showSession(_ runID: UUID) {
    let openID = captureRunLibrary.openedRun?.id
    rememberPlace(on: .sessions, unless: (openID ?? appStore.sessions.selectedRunID) == runID)
    if openID != runID {
      closeOpenedSession()
    }
    selectedSidebarSection = .sessions
    pageKeyboard.giveToListOnceFree()
    appStore.send(.sessions(.focusRun(runID)))
  }

  func showSavedRequest(_ requestID: UUID) {
    rememberPlace(on: .collections, unless: appStore.collectionsRequest.editor?.id == requestID)
    selectedSidebarSection = .collections
    appStore.send(.collections(.focusSavedRequest(requestID)))
  }

  func revealSavedRequest(_ requestID: UUID) {
    showSavedRequest(requestID)
    bringMainWindowForward()
  }

  @discardableResult
  func reopenClosedRequest() -> Bool {
    guard let id = appStore.collectionsRequest.nextClosedRequestID, !isMainWindowCovered else { return true }
    guard appStore.requestWindow.editor?.id != id else {
      appStore.send(.reopenClosedRequestButtonTapped)
      return true
    }
    selectedSidebarSection = .collections
    if isManagingSpaces {
      isManagingSpaces = false
    }
    appStore.send(.reopenClosedRequestButtonTapped)
    guard mainWindow != nil else { return false }
    bringMainWindowForward()
    return true
  }

  var isMainWindowCovered: Bool {
    _ = dialogChanges.count
    guard let mainWindow else { return false }
    return Self.isCovered(mainWindow)
  }

  static func isCovered(_ window: NSWindow) -> Bool {
    window.attachedSheet != nil || LensDialogPresence.isPresenting(in: window)
  }

  var isMainWindowInFront: Bool {
    guard let mainWindow, mainWindow.isVisible else { return false }
    return mainWindow.isMainWindow || NSApp.mainWindow == nil
  }

  var isKeyHeldDown: Bool {
    guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
    return event.isARepeat
  }

  func itemCommands() -> [AppCommand] {
    var commands = [AppCommand]()
    for rule in activeRules.mapLocal {
      commands.append(ruleCommand(rule.id, name: rule.name, detail: "Map Local", symbol: AppliedRule.Kind.mapLocal.glyph))
    }
    for rule in activeRules.rewrite {
      commands.append(ruleCommand(rule.id, name: rule.name, detail: "Rewrite", symbol: AppliedRule.Kind.rewrite.glyph))
    }
    for rule in activeRules.breakpoints {
      commands.append(ruleCommand(rule.id, name: rule.name, detail: "Breakpoint", symbol: AppliedRule.Kind.breakpoint.glyph))
    }
    for run in appStore.sessions.library.runs {
      commands.append(AppCommand(command: Command(
        id: "session.\(run.id.uuidString)",
        verbatimTitle: run.name,
        kind: .session,
        symbol: "tray.full",
        keywords: run.tags,
      )) { [weak self] in
        self?.showSession(run.id)
        self?.pageKeyboard.giveToList()
      })
    }
    let openTabs = appStore.collectionsRequest.tabs
    let spaceID = activeSpaceId
    let openIDs = Set(openTabs.map(\.editor.id))
    for tab in openTabs {
      let id = tab.id
      let editor = tab.editor
      let key = editor.isEditingSavedRequest ? "request.\(editor.id.uuidString)" : "draft.\(id.uuidString)"
      commands.append(AppCommand(command: Command(
        id: key,
        verbatimTitle: tab.title,
        kind: .request,
        symbol: "rectangle.on.rectangle",
        keywords: [editor.method, editor.urlString],
      )) { [weak self] in
        guard let self, activeSpaceId == spaceID, appStore.collectionsRequest.tabs[id: id] != nil else { return }
        rememberPlace(on: .collections, unless: appStore.collectionsRequest.activeTabID == id)
        selectedSidebarSection = .collections
        appStore.send(.collectionsRequest(.selectTab(id)))
      })
    }
    for request in savedRequestsInActiveSpace() where !openIDs.contains(request.id) {
      commands.append(AppCommand(command: Command(
        id: "request.\(request.id.uuidString)",
        verbatimTitle: request.name.isEmpty ? request.urlString : request.name,
        kind: .request,
        symbol: "paperplane",
        keywords: [request.method, request.urlString],
      )) { [weak self] in self?.showSavedRequest(request.id) })
    }
    for space in spaces where space.id != activeSpaceId {
      commands.append(AppCommand(command: Command(
        id: "space.\(space.id.uuidString)",
        title: "Switch to \(space.name)",
        kind: .space,
        symbol: "square.stack",
        keywords: [space.name],
      )) { [weak self] in self?.requestSpaceSwitch(to: space.id) })
    }
    for (host, _) in trafficMirror.hostsByActivity.prefix(Self.commandBarHostLimit) {
      commands.append(AppCommand(command: Command(
        id: "host.\(host)",
        title: "Show Only \(host)",
        kind: .host,
        symbol: "network",
        keywords: [host],
      )) { [weak self] in self?.chosenSection = .hostFilter(host) })
    }
    return commands
  }

  private static let commandBarHostLimit = 50

  private func ruleCommand(_ id: UUID, name: String, detail: String, symbol: String) -> AppCommand {
    AppCommand(command: Command(
      id: "rule.\(id.uuidString)",
      verbatimTitle: name.isEmpty ? String(localized: "Untitled \(detail) rule") : name,
      kind: .rule,
      symbol: symbol,
      keywords: [detail],
    )) { [weak self] in self?.showRule(id) }
  }

  private func savedRequestsInActiveSpace() -> [SavedRequestSummary] {
    @Dependency(\.defaultDatabase) var database
    let spaceId = activeSpaceId
    return (try? database.read { try CollectionsRequest(spaceId: spaceId).fetch($0).requests }) ?? []
  }
}
