import ComposableArchitecture
import CoreGraphics
import Foundation
import LensFoundation
import SettingsUI
import Testing
@testable import SettingsFeature

@MainActor
struct SettingsFeatureTests {
  private let certificates: [SettingsDestination] = [
    .macCertificate,
    .simulatorCertificate,
    .deviceGuides,
    .exportCertificate,
    .rotateCertificate,
  ]

  private func makeStore() -> TestStoreOf<SettingsFeature> {
    TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }
  }

  private func search(_ text: String, in store: TestStoreOf<SettingsFeature>) async {
    await store.send(.binding(.set(\.searchText, text))) {
      $0.searchText = text
      $0.selectedResult = SettingsDestination.matching(text).first
    }
  }

  @Test
  func `Settings opens on General`() {
    #expect(SettingsFeature.State().selectedTab == .general)
  }

  @Test
  func `the page looked at last opens again after a relaunch`() async {
    @Dependency(\.defaultAppStorage) var defaults
    let store = makeStore()
    await store.send(.pageChosen(.mcp)) {
      $0.$selectedTab.withLock { $0 = .mcp }
      $0.listTurn = 1
    }
    #expect(defaults.string(forKey: "settingsPage") == "mcp")
  }

  @Test
  func `a stored page is read, and one this version doesn't know is General`() {
    @Dependency(\.defaultAppStorage) var defaults
    defaults.set("privacy", forKey: "settingsPage")
    #expect(SettingsFeature.State().selectedTab == .privacy)
    defaults.set("advanced", forKey: "settingsPage")
    #expect(SettingsFeature.State().selectedTab == .general)
  }

  @Test
  func `the arrow keys go from page to page and stop at the ends`() async {
    let store = makeStore()
    await store.send(.pageListMoved(.up))
    await store.send(.pageListMoved(.down)) {
      $0.$selectedTab.withLock { $0 = .capture }
      $0.listTurn = 1
    }
    await store.send(.pageListMoved(.up)) {
      $0.$selectedTab.withLock { $0 = .general }
      $0.listTurn = 2
    }
    await store.send(.pageChosen(SettingsTab.allCases.last)) {
      $0.$selectedTab.withLock { $0 = .shortcuts }
      $0.listTurn = 3
    }
    await store.send(.pageListMoved(.down))
  }

  @Test
  func `a list that lost its selection chooses nothing`() async {
    let store = makeStore()
    await store.send(.pageChosen(nil))
  }

  @Test
  func `a page chosen in the list comes back where it was left`() async {
    let store = makeStore()
    await store.send(.pageChosen(.capture)) {
      $0.$selectedTab.withLock { $0 = .capture }
      $0.listTurn = 1
    }
    await store.send(.pageLeft(.general, offset: 120)) { $0.offsets = [.general: 120] }
    await store.send(.pageChosen(.general)) {
      $0.$selectedTab.withLock { $0 = .general }
      $0.listTurn = 2
    }
    #expect(store.state.offsets == [.general: 120])
    #expect(store.state.arrival == nil)
  }

  @Test
  func `a page opened from somewhere else begins at its top`() async {
    let store = makeStore()
    await store.send(.pageLeft(.account, offset: 300)) { $0.offsets = [.account: 300] }
    await store.send(.select(.account)) {
      $0.$selectedTab.withLock { $0 = .account }
      $0.offsets = [:]
      $0.arrival = .top
      $0.listTurn = 1
    }
    await store.send(.pageArrived) { $0.arrival = nil }

    await store.send(.select(.account)) {
      $0.arrival = .top
      $0.listTurn = 2
    }
  }

  @Test
  func `revealing a setting keeps it as the target, and choosing a page clears it`() async {
    let store = makeStore()
    await store.send(.reveal(.rotateCertificate)) {
      $0.$selectedTab.withLock { $0 = .https }
      $0.selectedDestination = .rotateCertificate
      $0.arrival = .setting(.rotateCertificate)
      $0.listTurn = 1
    }
    await store.send(.pageArrived) { $0.arrival = nil }
    await store.send(.select(.account)) {
      $0.$selectedTab.withLock { $0 = .account }
      $0.selectedDestination = nil
      $0.arrival = .top
      $0.listTurn = 2
    }
  }

  @Test
  func `device searches and installation guides open Connect a device`() async {
    let store = makeStore()
    store.exhaustivity = .off
    await search("안드로이드 프록시", in: store)
    await store.send(.searchSubmitted) {
      $0.$selectedTab.withLock { $0 = .devices }
      $0.selectedDestination = .deviceSetup
      $0.searchText = ""
    }
    await store.send(.reveal(.deviceGuides)) { $0.selectedDestination = .deviceGuides }
    #expect(SettingsDestination.matching("iPhone proxy") == [.deviceSetup])
    #expect(SettingsDestination.simulatorCertificate.tab == .https)
  }

  @Test
  func `proxy recovery opens HTTPS inspection when it is off, capture settings otherwise`() async {
    let store = makeStore()
    store.exhaustivity = .off
    await store.send(.selectProxyRecovery(httpsInspectionEnabled: false))
    await store.receive(\.reveal) {
      $0.$selectedTab.withLock { $0 = .https }
      $0.selectedDestination = .httpsInspection
    }
    await store.send(.selectProxyRecovery(httpsInspectionEnabled: true))
    await store.receive(\.select) {
      $0.$selectedTab.withLock { $0 = .capture }
      $0.selectedDestination = nil
    }
  }

  @Test
  func `the first result is selected while typing, also when the selected one goes`() async {
    let store = makeStore()
    await search("인증서", in: store)
    expectNoDifference(store.state.searchResults, certificates)
    #expect(store.state.selectedResult == .macCertificate)
    #expect(store.state.isSearching)

    await store.send(.resultsMoved(.up))
    await store.send(.resultsMoved(.down)) { $0.selectedResult = .simulatorCertificate }
    await search("인증서 교체", in: store)
    #expect(store.state.selectedResult == .rotateCertificate)
    await search("인증서 교체 없음", in: store)
    #expect(store.state.selectedResult == nil)
    await store.send(.resultsMoved(.down))
    await store.send(.searchSubmitted)
  }

  @Test
  func `the arrow keys go through the results and stop at the ends`() async {
    let store = makeStore()
    await search("인증서", in: store)
    for result in certificates.dropFirst() {
      await store.send(.resultsMoved(.down)) { $0.selectedResult = result }
    }
    await store.send(.resultsMoved(.down))
    await store.send(.resultsMoved(.up)) { $0.selectedResult = .exportCertificate }
  }

  @Test
  func `Return opens the selected result and clears the search`() async {
    let store = makeStore()
    await search("인증서", in: store)
    await store.send(.resultsMoved(.down)) { $0.selectedResult = .simulatorCertificate }
    await store.send(.resultsMoved(.down)) { $0.selectedResult = .deviceGuides }
    await store.send(.binding(.set(\.searchText, "인증서")))
    await store.send(.searchSubmitted) {
      $0.$selectedTab.withLock { $0 = .devices }
      $0.selectedDestination = .deviceGuides
      $0.selectedResult = nil
      $0.searchText = ""
      $0.arrival = .setting(.deviceGuides)
      $0.listTurn = 1
    }
  }

  @Test
  func `no page is marked while results are shown, and the arrows come into the list from its ends`() async {
    let store = makeStore()
    await store.send(.pageChosen(.mcp)) {
      $0.$selectedTab.withLock { $0 = .mcp }
      $0.listTurn = 1
    }
    #expect(store.state.markedTab == .mcp)
    await search("인증서", in: store)
    #expect(store.state.markedTab == nil)
    #expect(store.state.selectedTab == .mcp)

    await store.send(.pageListMoved(.down)) {
      $0.$selectedTab.withLock { $0 = .general }
      $0.searchText = ""
      $0.selectedResult = nil
      $0.listTurn = 2
    }
    #expect(store.state.markedTab == .general)
  }

  @Test
  func `only a pointer that moves selects a result`() async {
    let store = makeStore()
    await search("인증서", in: store)
    await store.send(.pointerMoved(CGPoint(x: 400, y: 300), over: .exportCertificate)) {
      _ = $0.pointer.move(to: CGPoint(x: 400, y: 300))
    }
    await store.send(.pointerMoved(CGPoint(x: 400, y: 310), over: .exportCertificate)) {
      _ = $0.pointer.move(to: CGPoint(x: 400, y: 310))
      $0.selectedResult = .exportCertificate
    }
    await store.send(.resultsMoved(.up)) {
      $0.pointer.rest()
      $0.selectedResult = .deviceGuides
    }
    await store.send(.resultsScrolled)
    await store.send(.pointerMoved(CGPoint(x: 400, y: 310), over: .rotateCertificate))
    #expect(store.state.selectedResult == .deviceGuides)
  }

  @Test
  func `a result that is pressed is the selected one`() async {
    let store = makeStore()
    await search("인증서", in: store)
    await store.send(.resultPressed(.exportCertificate)) { $0.selectedResult = .exportCertificate }
  }

  @Test
  func `escape empties the field with the page as it was, and once more goes to the page list`() async {
    let store = makeStore()
    await store.send(.reveal(.port)) {
      $0.$selectedTab.withLock { $0 = .capture }
      $0.selectedDestination = .port
      $0.arrival = .setting(.port)
      $0.listTurn = 1
    }
    await store.send(.pageArrived) { $0.arrival = nil }
    await search("인증서", in: store)

    await store.send(.searchCancelled) {
      $0.searchText = ""
      $0.selectedResult = nil
    }
    #expect(store.state.markedTab == .capture)
    #expect(store.state.selectedDestination == .port)
    await store.send(.searchCancelled) { $0.listTurn = 2 }
  }

  @Test
  func `the window opens again with its page, not with a search`() async {
    let store = makeStore()
    await store.send(.pageLeft(.general, offset: 80)) { $0.offsets = [.general: 80] }
    await search("인증서", in: store)
    await store.send(.windowClosed) {
      $0.searchText = ""
      $0.selectedResult = nil
      $0.listTurn = 1
    }
    #expect(store.state.offsets == [.general: 80])
  }

  @Test
  func `search accepts Korean and English aliases and ignores empty queries`() {
    #expect(SettingsDestination.matching("인증서").contains(.macCertificate))
    #expect(SettingsDestination.matching("SSL").contains(.httpsInspection))
    #expect(SettingsDestination.matching("CA").contains(.exportCertificate))
    #expect(!SettingsDestination.matching("CA").contains(.port))
    #expect(!SettingsDestination.matching("CA").contains(.bodyCaptureSize))
    #expect(SettingsDestination.matching("포트") == [.port])
    #expect(SettingsDestination.matching("syntax") == [.codeColors])
    #expect(SettingsDestination.matching("구문 강조") == [.codeColors])
    #expect(SettingsDestination.matching("Xcode theme") == [.codeColors])
    #expect(SettingsDestination.matching("zebra") == [.alternatingRows])
    #expect(SettingsDestination.matching("줄무늬") == [.alternatingRows])
    #expect(SettingsDestination.matching("mouse wheel") == [.smoothScrolling])
    #expect(SettingsDestination.matching("부드러운 스크롤") == [.smoothScrolling])
    #expect(SettingsDestination.matching("  ").isEmpty)
    #expect(SettingsDestination.matching("unrelated setting").isEmpty)
  }

  @Test
  func `no setting has a page's raw value: the command bar's ids are made of both`() {
    let pages = SettingsTab.allCases.map(\.rawValue)
    #expect(SettingsDestination.allCases.filter { pages.contains($0.rawValue) }.isEmpty)
  }
}
