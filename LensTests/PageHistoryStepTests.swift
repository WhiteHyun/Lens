import AppFeature
import AppKit
import BreakpointEditorFeature
import BreakpointQueueFeature
import CollectionsFeature
import CommandBarFeature
import ComposableArchitecture
import CustomDump
import Dependencies
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import RequestWindowFeature
import RuleEditorFeature
import RulesFeature
import SessionsFeature
import SQLiteData
import Testing
import ToastUI
import WorkspaceChromeUI
@testable import Lens
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct PageHistoryStepTests {
  private let host: SidebarSection = .hostFilter("api.example.com")
  private let mock: MapLocalRule = .init(name: "Mock orders", responseSource: .inlineBody, responseBody: "[]")
  private let pause: BreakpointRule = .init(name: "Pause orders")

  @Test
  func `every page that someone goes to is one, and its place comes back`() throws {
    let appState = try makeAppState()
    #expect(appState.placeBehind == nil)
    let rows = try stand(at: host, in: appState)
    appState.goToPage(.rules)
    appState.switchWorkspace(to: .collections)
    expectNoDifference(appState.placeBehind, .rules(nil))

    appState.goBack()
    #expect(appState.selectedSidebarSection == .rules)
    appState.goBack()
    #expect(appState.selectedSidebarSection == host)
    #expect(appState.appStore.traffic.filter.searchText == "orders")
    expectNoDifference(appState.trafficPlaces.place(on: TrafficPage(host: "api.example.com"))?.selection, rows)

    appState.goForward()
    #expect(appState.selectedSidebarSection == .rules)
    appState.goForward()
    #expect(appState.selectedSidebarSection == .collections)
    #expect(appState.placeAhead == nil)

    appState.goBack()
    appState.chosenSection = .sessions
    #expect(appState.placeAhead == nil)
    expectNoDifference(appState.placeBehind, .rules(nil))
  }

  @Test
  func `rows, the dock, a search and a chip are none, and change the place they are at`() throws {
    let appState = try makeAppState()
    appState.appStore.send(.traffic(.selectionChanged(UUID())))
    appState.appStore.send(.traffic(.detailDismissed))
    appState.appStore.send(.traffic(.binding(.set(\.filter, TrafficFilter(scope: .errors)))))
    appState.selectedSidebarSection = .allTraffic
    #expect(appState.placeBehind == nil)

    appState.goToPage(.rules)
    expectNoDifference(appState.placeBehind, .traffic(.allTraffic, TrafficFilter(scope: .errors), nil))
  }

  @Test
  func `a link that stays on the page is one, unless it leads where someone is`() async throws {
    let appState = try await makeRules()
    appState.showRule(mock.id)
    appState.showRule(mock.id)
    #expect(appState.pageHistories[Space.defaultID]?.back.count == 1)
    appState.showRule(pause.id)
    expectNoDifference(appState.placeBehind, .rules(mock.id))

    appState.goBack()
    #expect(appState.appStore.rules.openRuleID == mock.id)
    appState.goForward()
    #expect(appState.appStore.rules.openRuleID == pause.id)
  }

  @Test
  func `a link to the request underneath a comparison is one`() async throws {
    let appState = try makeAppState()
    let pair = try await RequestPair(
      older: appState.capture("https://api.example.com/orders"),
      newer: appState.capture("https://api.example.com/orders"),
    )
    appState.appStore.send(.traffic(.selectionChanged(pair.older)))
    appState.showInTraffic(pair.older)
    #expect(appState.placeBehind == nil)

    appState.appStore.send(.traffic(.compareButtonTapped(pair, from: pair.older)))
    appState.showInTraffic(pair.older)
    expectNoDifference(appState.placeBehind, .traffic(.allTraffic, TrafficFilter(), nil))
  }

  @Test
  func `a link within Collections is one, also to the folder that a new request covers`() throws {
    let appState = try makeAppState()
    let shop = try openCollections(in: appState)
    appState.appStore.send(.collections(.selectionChanged(.collection(shop.folder))))
    appState.showCollection(shop.folder)
    #expect(appState.placeBehind?.title == "Traffic")

    appState.appStore.send(.collections(.newRequestButtonTapped))
    let draft = try #require(appState.appStore.collectionsRequest.editor?.id)
    appState.showCollection(shop.folder)
    #expect(appState.appStore.collectionsRequest.editor == nil)
    expectNoDifference(appState.placeBehind, .collections(.request(draft)))

    appState.goBack()
    #expect(appState.appStore.collectionsRequest.editor?.id == draft)
    appState.goForward()
    #expect(appState.appStore.collectionsRequest.editor == nil)
    expectNoDifference(appState.appStore.collections.selection, .collection(shop.folder))
  }

  @Test
  func `each Space has its own, and going to one is none`() throws {
    let appState = try makeAppState()
    appState.goToPage(.rules)
    appState.switchSpace(to: appState.createSpace(name: "Work").id)
    #expect(appState.selectedSidebarSection == .rules)
    #expect(appState.placeBehind == nil)
    appState.goBack()
    #expect(appState.selectedSidebarSection == .rules)

    appState.goToPage(.sessions)
    appState.switchSpace(to: Space.defaultID)
    expectNoDifference(appState.placeBehind, .traffic(.allTraffic, TrafficFilter(), nil))
  }

  @Test
  func `a Traffic page has its place though another Space's was open since`() throws {
    let appState = try makeAppState()
    let work = appState.createSpace(name: "Work").id
    let rows = try stand(at: host, in: appState)
    appState.goToPage(.rules)
    appState.switchSpace(to: work)
    appState.goToPage(.allTraffic)
    appState.goToPage(.rules)
    appState.switchSpace(to: Space.defaultID)

    appState.goBack()
    #expect(appState.selectedSidebarSection == host)
    expectNoDifference(appState.trafficPlaces.place(on: TrafficPage(host: "api.example.com"))?.selection, rows)
  }

  @Test
  func `Rules comes back without a rule if none was open, and keeps one with edits`() async throws {
    let appState = try await makeRules()
    appState.goToPage(.rules)
    appState.showRule(pause.id)
    appState.goBack()
    #expect(appState.selectedSidebarSection == .rules)
    #expect(appState.appStore.rules.openRuleID == nil)

    appState.goForward()
    appState.appStore.send(.rules(.editor(.breakpoint(.binding(.set(\.name, "Pause checkout"))))))
    #expect(appState.appStore.rules.holdsExit)
    appState.goBack()
    #expect(appState.appStore.rules.openRuleID == pause.id)
    #expect(appState.appStore.rules.exitQuestion == nil)
  }

  @Test
  func `a rule deleted meanwhile leaves its page without it`() async throws {
    let appState = try await makeRules()
    appState.showRule(mock.id)
    appState.goToPage(.collections)
    let isDeleted = await appState.deleteRules(.rule(mock.id), inSpace: Space.defaultID)
    #expect(isDeleted)
    appState.appStore.send(.rules(.snapshotLoaded(appState.rulesSnapshot)))

    appState.goBack()
    #expect(appState.selectedSidebarSection == .rules)
    #expect(appState.appStore.rules.openRuleID == nil)
    #expect(appState.appStore.rules.pendingFocus == nil)
  }

  @Test
  func `a session that a page of the capture closed opens again as it was`() throws {
    let appState = try makeAppState()
    let run = try save("Checkout", in: appState)
    appState.selectedSidebarSection = .sessions
    appState.appStore.send(.sessions(.focusRun(run.id)))
    appState.openSession(run)
    expectNoDifference(appState.placeBehind, .sessions(run.id))
    let row = try #require(appState.captureRunLibrary.snapshotTransactions.last?.id)
    appState.appStore.send(.traffic(.selectionChanged(row)))
    let byStatus = TrafficSort(column: .status, ascending: true)
    appState.captureRunLibrary.reading.sort = byStatus
    appState.captureRunLibrary.reading.filter.scope = .errors
    appState.captureRunLibrary.reading.topRowID = row

    appState.goToPage(.allTraffic)
    #expect(!appState.captureRunLibrary.isViewingSnapshot)
    #expect(appState.placeBehind?.title == "Checkout")
    appState.goBack()
    #expect(appState.isSessionInFront)
    #expect(appState.appStore.traffic.selectedTransactionId == row)
    #expect(appState.appStore.traffic.isDockOpen)
    #expect(appState.captureRunLibrary.reading.sort == byStatus)
    #expect(appState.captureRunLibrary.reading.filter.scope == .errors)
    #expect(appState.captureRunLibrary.reading.topRowID == row)
    #expect(appState.captureRunLibrary.snapshotTransaction(byId: row)?.requestBody == Data("order 2".utf8))

    appState.goBack()
    #expect(!appState.captureRunLibrary.isViewingSnapshot)
    #expect(appState.appStore.sessions.selectedRunID == run.id)
    #expect(appState.appStore.traffic.selectedTransactionId == nil)
  }

  @Test
  func `a session that opens again is the selected one on the way back to the list`() throws {
    let appState = try makeAppState()
    let (first, second) = try (save("First", in: appState), save("Second", in: appState))
    appState.appStore.send(.sessions(.libraryLoaded(SessionsRequest.Value(runs: [second, first]))))
    appState.selectedSidebarSection = .sessions
    for run in [first, second] {
      appState.appStore.send(.sessions(.binding(.set(\.selectedRunID, run.id))))
      appState.openSession(run)
      if run == first {
        appState.showSessionList()
      }
    }

    appState.goBack()
    appState.goBack()
    #expect(appState.captureRunLibrary.openedRun?.id == first.id)
    appState.showSessionList()
    #expect(appState.appStore.sessions.selectedRunID == first.id)
  }

  @Test
  func `Back names a session as it is called now`() throws {
    let appState = try makeAppState()
    let run = try save("Checkout", in: appState)
    appState.selectedSidebarSection = .sessions
    appState.openSession(run)
    var renamed = run
    renamed.name = "Checkout, fixed"
    appState.appStore.send(.sessions(.libraryLoaded(SessionsRequest.Value(runs: [renamed]))))

    appState.goToPage(.rules)
    #expect(appState.placeBehind?.title == "Checkout, fixed")
  }

  @Test
  func `what a session's filter had hidden is still remembered when it opens again`() throws {
    let appState = try makeAppState()
    let run = try save("Checkout", in: appState)
    appState.selectedSidebarSection = .sessions
    appState.openSession(run)
    let row = try #require(appState.captureRunLibrary.snapshotTransactions.last?.id)
    let hidden = TrafficSelection(row: row, isOpen: true)
    appState.appStore.send(.traffic(.listChanged(selected: TrafficSelection(row: nil, isOpen: false), hidden: hidden)))

    appState.goToPage(.allTraffic)
    #expect(appState.appStore.traffic.hiddenSelection == nil)
    appState.goBack()
    #expect(appState.appStore.traffic.hiddenSelection == hidden)
    #expect(!appState.appStore.traffic.isDockOpen)
  }

  @Test
  func `a session deleted meanwhile leaves the list of them`() throws {
    let appState = try makeAppState()
    let run = try save("Checkout", in: appState)
    appState.selectedSidebarSection = .sessions
    appState.openSession(run)
    appState.goToPage(.allTraffic)
    appState.appStore.send(.sessions(.libraryLoaded(SessionsRequest.Value(runs: []))))

    appState.goBack()
    #expect(appState.selectedSidebarSection == .sessions)
    #expect(!appState.captureRunLibrary.isViewingSnapshot)
  }

  @Test
  func `Collections comes back to the tab that was in view`() throws {
    let appState = try makeAppState()
    let drafts = [draft("https://api.example.com/one"), draft("https://api.example.com/two")]
    appState.selectedSidebarSection = .collections
    for draft in drafts {
      appState.appStore.send(.collectionsRequest(.open(draft)))
    }
    appState.goToPage(.rules)
    let first = try #require(appState.appStore.collectionsRequest.tab(for: drafts[0].id))
    appState.appStore.send(.collectionsRequest(.selectTab(first.id)))

    appState.goBack()
    #expect(appState.selectedSidebarSection == .collections)
    #expect(appState.appStore.collectionsRequest.editor?.id == drafts[1].id)

    appState.goForward()
    appState.appStore.send(.collectionsRequest(.closeButtonTapped))
    appState.appStore.send(.collectionsRequest(.unsavedChoiceMade(.discard)))
    appState.goBack()
    #expect(appState.selectedSidebarSection == .collections)
    #expect(appState.appStore.collectionsRequest.editor?.id == drafts[0].id)
  }

  @Test
  func `Collections comes back with nothing open, as it was`() async throws {
    let appState = try makeAppState()
    let shop = try openCollections(in: appState)
    appState.showSavedRequest(shop.request)
    expectNoDifference(appState.placeBehind, .collections(nil))
    try await appState.waitForRequest(shop.request)

    appState.goBack()
    #expect(appState.appStore.collectionsRequest.editor == nil)
    #expect(appState.appStore.collections.selection == nil)
    appState.goForward()
    #expect(appState.appStore.collectionsRequest.editor?.id == shop.request)
  }

  @Test
  func `a folder comes back from behind a new request`() throws {
    let appState = try makeAppState()
    let shop = try openCollections(in: appState)
    appState.appStore.send(.collections(.selectionChanged(.collection(shop.folder))))
    appState.goToPage(.rules)
    appState.selectedSidebarSection = .collections
    appState.appStore.send(.collections(.newRequestButtonTapped))
    #expect(appState.appStore.collectionsRequest.editor != nil)

    appState.goBack()
    appState.goBack()
    #expect(appState.selectedSidebarSection == .collections)
    #expect(appState.appStore.collectionsRequest.editor == nil)
    expectNoDifference(appState.appStore.collections.selection, .collection(shop.folder))
  }

  @Test(arguments: [false, true])
  func `a saved request and a folder open again though another Space was open since`(isFolder: Bool) throws {
    let appState = try makeAppState()
    let work = appState.createSpace(name: "Work").id
    let shop = try openCollections(in: appState)
    let selection: CollectionsSelection = isFolder ? .collection(shop.folder) : .request(shop.request)
    appState.appStore.send(.collections(.selectionChanged(selection)))
    appState.goToPage(.rules)
    appState.switchSpace(to: work)
    appState.switchSpace(to: Space.defaultID)

    appState.goBack()
    #expect(appState.selectedSidebarSection == .collections)
    appState.appStore.send(.collections(.libraryLoaded(shop.library)))
    expectNoDifference(appState.appStore.collections.selection, selection)
  }

  @Test
  func `a request shown from Collections leads back there, by the button and by the key`() async throws {
    let appState = try makeAppState()
    let id = try await appState.capture("https://api.example.com/orders")
    appState.selectedSidebarSection = .collections

    appState.showInTraffic(id)
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(appState.isShownFromCollections)
    #expect(appState.placeBehind?.title == "Collections")
    appState.goBack()
    #expect(appState.selectedSidebarSection == .collections)
    #expect(!appState.isShownFromCollections)

    appState.showInTraffic(id)
    appState.goToPage(.rules)
    appState.goToPage(.allTraffic)
    #expect(!appState.isShownFromCollections)
    appState.selectedSidebarSection = .collections
    appState.showInTraffic(id)
    appState.switchSpace(to: appState.createSpace(name: "Work").id)
    #expect(!appState.isShownFromCollections)
  }

  @Test
  func `a request that is gone says so and leaves the page alone`() throws {
    let appState = try makeAppState()
    appState.selectedSidebarSection = .rules
    appState.showInTraffic(UUID())
    #expect(appState.selectedSidebarSection == .rules)
    let toast = try #require(ToastCenter.shared.queue.toasts.last { $0.message == "This request is no longer captured" })
    ToastCenter.shared.dismiss(toast.id)
  }

  @Test
  func `the command bar has them while they lead somewhere, named after it`() async throws {
    let appState = try makeAppState()
    #expect(appState.historyCommands().isEmpty)
    appState.selectedSidebarSection = host
    appState.goToPage(.rules)

    let back = try #require(appState.historyCommands().first)
    #expect(appState.historyCommands().count == 1)
    expectNoDifference([back.command.title, back.command.shortcut], ["Back to api.example.com", "⌘["])
    await back.run()
    #expect(appState.selectedSidebarSection == host)
    expectNoDifference(appState.historyCommands().map(\.command.title), ["Back to Traffic", "Forward to Rules"])

    let listed = ShortcutList.groups(commands: []).flatMap(\.items)
    for (keys, action) in [("⌘[", "Back"), ("⌘]", "Forward")] {
      expectNoDifference(listed.filter { $0.keys == keys }, [ShortcutList.Item(action: action, keys: keys)])
    }
  }

  @Test
  func `the mouse's back and forward buttons work in the main window alone`() throws {
    let appState = try makeAppState()
    let window = makeWindow(in: appState)
    defer { window.close() }
    appState.goToPage(.rules)

    #expect(appState.mouseButtonPressed(2, in: window) == false)
    #expect(appState.mouseButtonPressed(3, in: nil) == false)
    #expect(appState.selectedSidebarSection == .rules)
    let goesBack = appState.mouseButtonPressed(3, in: window)
    #expect(goesBack)
    #expect(appState.selectedSidebarSection == .allTraffic)
    let goesForward = appState.mouseButtonPressed(4, in: window)
    #expect(goesForward)
    #expect(appState.selectedSidebarSection == .rules)
  }

  @Test
  func `nothing changes behind onboarding or a sheet`() throws {
    let appState = try makeAppState()
    let window = makeWindow(in: appState)
    defer { window.close() }
    appState.goToPage(.rules)

    window.alphaValue = 0
    appState.goBack()
    #expect(appState.selectedSidebarSection == .rules)
    window.alphaValue = 1
    let sheet = NSWindow(contentRect: window.frame, styleMask: [.titled], backing: .buffered, defer: false)
    sheet.isReleasedWhenClosed = false
    window.beginSheet(sheet)
    appState.goBack()
    #expect(appState.selectedSidebarSection == .rules)
    window.endSheet(sheet)
    appState.goBack()
    #expect(appState.selectedSidebarSection == .allTraffic)
  }

  @Test
  func `what lies over the pages goes`() throws {
    let appState = try makeAppState()
    appState.goToPage(.rules)
    appState.goBack()
    appState.isManagingSpaces = true
    appState.appStore.send(.traffic(.queue(.openRequested(orderedIds: [UUID()]))))

    appState.goForward()
    #expect(!appState.isManagingSpaces)
    #expect(!appState.appStore.traffic.queue.isPresented)
  }

  private func makeAppState() throws -> AppState {
    let database = try LensDatabase.makeTemporary()
    let persistence = PersistenceManager(database: database)
    persistence.ensureDefaultSpace()
    let appState = withDependencies {
      $0.defaultDatabase = database
      $0.uuid = .incrementing
    } operation: { AppState(persistence: persistence) }
    let space = SessionSpace(name: "Default", access: .personal)
    appState.appStore.send(.sessions(.spacesChanged([Space.defaultID: space])))
    return appState
  }

  private func makeRules() async throws -> AppState {
    let appState = try makeAppState()
    let savesMock = await appState.replaceMapLocalRules([mock], forSpace: Space.defaultID)
    let savesPause = await appState.replaceBreakpointRules([pause], forSpace: Space.defaultID)
    #expect(savesMock && savesPause)
    appState.appStore.send(.rules(.snapshotLoaded(appState.rulesSnapshot)))
    return appState
  }

  private func stand(at section: SidebarSection, in appState: AppState) throws -> TrafficSelection {
    appState.selectedSidebarSection = section
    appState.appStore.send(.traffic(.binding(.set(\.filter, TrafficFilter(searchText: "orders")))))
    let pair = RequestPair(older: UUID(), newer: UUID())
    var rows = TrafficListSelectionModel()
    rows.selectAll([pair.older, pair.newer], start: nil)
    let selection = TrafficSelection(row: pair.older, isOpen: true, rows: rows, comparison: pair)
    _ = try appState.trafficPlaces.arrive(at: #require(section.trafficPage))
    let latest = TrafficPlace.Mark(id: UUID(), number: 1)
    appState.trafficPlaces.now = { _ in TrafficPlace(latest: latest, selection: selection) }
    return selection
  }

  private func openCollections(
    in appState: AppState
  ) throws -> (folder: UUID, request: UUID, library: CollectionsRequest.Value) {
    let database = try #require(appState.persistence?.database)
    let folder = SavedRequestCollection(
      id: UUID(),
      spaceId: Space.defaultID,
      name: "Shop",
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    let request = SavedRequest(
      id: UUID(),
      collectionId: folder.id,
      name: "Orders",
      method: "GET",
      urlString: "https://api.example.com/orders",
      headersData: Data("[]".utf8),
      sortOrder: 0,
      createdAtTimeInterval: 0,
    )
    try database.write { db in
      try SavedRequestCollection.insert { folder }.execute(db)
      try SavedRequest.insert { request }.execute(db)
    }
    let library = try database.read { try CollectionsRequest(spaceId: Space.defaultID).fetch($0) }
    appState.selectedSidebarSection = .collections
    appState.appStore.send(.collections(.libraryLoaded(library)))
    return (folder.id, request.id, library)
  }

  private func draft(_ url: String) -> RepeatableRequest {
    RepeatableRequest(id: UUID(), source: .new, name: "", method: "GET", urlString: url)
  }

  private func save(_ name: String, in appState: AppState) throws -> CaptureRunSummary {
    let transactions = try (1 ... 2).map { number in
      try HttpTransaction(
        sequenceNumber: number,
        startTime: .now,
        method: "GET",
        url: #require(URL(string: "https://api.example.com/orders/\(number)")),
        host: "api.example.com",
        requestHeaders: [],
        requestBody: Data("order \(number)".utf8),
        requestSize: 7,
        isHTTPS: true,
        clientAddress: nil,
      )
    }
    let run = try #require(appState.captureRunLibrary.saveCapture(
      metadata: CaptureMetadata(name: name),
      transactions: transactions,
      spaceId: appState.activeSpaceId,
    ))
    appState.appStore.send(.sessions(.libraryLoaded(SessionsRequest.Value(runs: [run]))))
    return run
  }

  private func makeWindow(in appState: AppState) -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 100),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.orderFrontRegardless()
    appState.mainWindow = window
    return window
  }
}

extension AppState {
  func capture(_ url: String) async throws -> UUID {
    let (id, url) = try (UUID(), #require(URL(string: url)))
    coordinator.trafficStore.recordNewRequest(
      id: id,
      method: "GET",
      url: url,
      host: url.host() ?? "",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
      clientAddress: "127.0.0.1",
    )
    for _ in 0 ..< 300 where trafficMirror.transaction(byId: id) == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(trafficMirror.transaction(byId: id) != nil)
    return id
  }

  fileprivate func waitForRequest(_ id: UUID) async throws {
    for _ in 0 ..< 300 where appStore.collectionsRequest.editor?.id != id {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(appStore.collectionsRequest.editor?.id == id)
  }
}
