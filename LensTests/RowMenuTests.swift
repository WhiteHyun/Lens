import AppFeature
import ComposableArchitecture
import CustomDump
import Dependencies
import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import SessionsFeature
import SpaceAccessClient
import SpacesFeature
import Testing
@testable import Lens
@testable import ProxyEngine
@testable import ToastUI
@testable import TrafficFeature

@MainActor
struct RowMenuTests {
  private let api: TrafficPage = .init(host: "api.example.com")

  @Test
  func `Show Only opens the sidebar's page with the request, and Back is as it was`() throws {
    let appState = try makeAppState()
    let search = TrafficFilter(searchText: "orders")
    appState.appStore.send(.traffic(.binding(.set(\.filter, search))))
    let left = TrafficSelection(row: UUID(), isOpen: true)
    let request = UUID()
    appState.trafficPlaces.activate(spaceID: appState.activeSpaceId)
    _ = appState.trafficPlaces.arrive(at: .wholeCapture)
    let latest = TrafficPlace.Mark(id: UUID(), number: 1)
    appState.trafficPlaces.now = { row in
      TrafficPlace(latest: latest, selection: row.map { TrafficSelection(row: $0, isOpen: true) } ?? left)
    }

    appState.openTrafficPage(api, with: request)
    #expect(appState.selectedSidebarSection == .hostFilter("api.example.com"))
    expectNoDifference(
      appState.trafficPlaces.place(on: api)?.selection,
      TrafficSelection(row: request, isOpen: true),
    )
    #expect(appState.appStore.traffic.filter == search)

    appState.goBack()
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(appState.appStore.traffic.filter == search)
    expectNoDifference(appState.trafficPlaces.place(on: .wholeCapture)?.selection, left)
  }

  @Test(arguments: [
    SidebarSection.allTraffic,
    .hostFilter("api.example.com"),
    .deviceFilter(.device("192.168.0.12")),
    .deviceFilter(.thisMac, app: "com.example.shop"),
    .deviceFilter(.thisMac, app: "com.example.shop", host: "api.example.com"),
    .deviceFilter(.lens, host: "api.example.com"),
  ])
  func `every page of the capture has its row in the sidebar`(section: SidebarSection) throws {
    let page = try #require(section.trafficPage)
    #expect(SidebarSection(page) == section)
  }

  @Test
  func `Mute says so, and Undo takes it back`() throws {
    let appState = try makeAppState()
    appState.muteButtonTapped(host: "API.muted-1.example:443")
    #expect(appState.isHostMuted("api.muted-1.example:443"))

    let toast = try #require(shownToast("Muted API.muted-1.example"))
    #expect(toast.actionTitle == "Undo")
    ToastCenter.shared.performAction(of: toast.id)
    #expect(appState.mutedHosts.isEmpty)
  }

  @Test
  func `unmuting says nothing, and Undo doesn't mute again`() throws {
    let appState = try makeAppState()
    appState.muteButtonTapped(host: "muted-2.example")
    let toast = try #require(shownToast("Muted muted-2.example"))
    let count = ToastCenter.shared.queue.toasts.count
    appState.muteButtonTapped(host: "muted-2.example")
    #expect(appState.mutedHosts.isEmpty)
    #expect(ToastCenter.shared.queue.toasts.count == count)

    ToastCenter.shared.performAction(of: toast.id)
    #expect(appState.mutedHosts.isEmpty)
  }

  @Test
  func `a Space that doesn't take the change has no toast`() {
    let appState = AppState(spaceAccess: SpaceAccessClient(
      access: { _ in .personal },
      workspaceMutationsAllowed: { false },
      requestRefresh: { _ in },
    ))
    appState.muteButtonTapped(host: "muted-3.example")
    #expect(appState.mutedHosts.isEmpty)
    #expect(appState.workspaceMutationNotice == .spaceUnavailable)
    #expect(shownToast("Muted muted-3.example") == nil)
  }

  @Test
  func `Undo is about the Space whose host was muted`() throws {
    let appState = try makeAppState()
    appState.toggleMute(host: "quiet.example")
    appState.muteButtonTapped(host: "muted-4.example")
    let toast = try #require(shownToast("Muted muted-4.example"))
    let work = appState.createSpace(name: "Work").id
    appState.switchSpace(to: work)
    appState.toggleMute(host: "muted-4.example")

    ToastCenter.shared.performAction(of: toast.id)
    #expect(appState.mutedHosts == ["muted-4.example"])
    appState.switchSpace(to: Space.defaultID)
    #expect(appState.mutedHosts == ["quiet.example"])
  }

  private func shownToast(_ message: String) -> Toast? {
    ToastCenter.shared.queue.toasts.last { $0.message == message }
  }

  private func makeAppState() throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    let appState = withDependencies { $0.uuid = .incrementing } operation: { AppState(persistence: persistence) }
    let space = SessionSpace(name: "Default", access: .personal)
    appState.appStore.send(.sessions(.spacesChanged([Space.defaultID: space])))
    return appState
  }
}
