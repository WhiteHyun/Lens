import AppFeature
import AppKit
import BreakpointEditorFeature
import ComposableArchitecture
import CustomDump
import Foundation
import LensCoreKit
import LensDatabase
import LensFoundation
import LensPersistence
import MapLocalEditorFeature
import RequestWindowFeature
import RuleEditorFeature
import RulesFeature
import SpaceAccessClient
import SpacesFeature
import Testing
@testable import Lens
@testable import ProxyEngine

@MainActor
struct AppStateWorkspaceCommandTests {
  @Test
  func `viewer rule command rejects optimistic runtime and reloads committed rows`() async throws {
    let persistence = try makePersistence()
    let stored = [BreakpointRule(name: "Server")]
    try persistence.replaceBreakpointRules(stored, forSpace: Space.defaultID)
    var refreshes = [UUID]()
    let appState = AppState(
      breakpointRules: stored,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { _ in .viewer },
        requestRefresh: { refreshes.append($0) },
      ),
    )
    appState.coordinator.breakpointEngine.rules = [BreakpointRule(name: "Optimistic")]
    var didCommit = true

    await expectDifference(appState.coordinator.breakpointEngine.rules) {
      didCommit = await appState.replaceBreakpointRules(
        [BreakpointRule(name: "Rejected")],
        forSpace: Space.defaultID,
      )
    } changes: {
      $0 = stored
    }

    #expect(!didCommit)
    try expectNoDifference(persistence.reloadBreakpointRules(forSpace: Space.defaultID), stored)
    expectNoDifference(refreshes, [Space.defaultID])
    #expect(appState.workspaceMutationNotice == .accessChangedToViewer)
  }

  @Test
  func `editor rule command publishes only the committed database result`() async throws {
    let persistence = try makePersistence()
    let initial = [RewriteRule(name: "Before")]
    let replacement = [RewriteRule(name: "After")]
    try persistence.replaceRewriteRules(initial, forSpace: Space.defaultID)
    var committedSpaceIDs = [UUID]()
    let appState = AppState(
      rewriteRules: initial,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { _ in .editor },
        requestRefresh: { _ in },
        workspaceMutationCommitted: {
          committedSpaceIDs.append($0)
          return .editor
        },
      ),
    )
    var didCommit = false

    await expectDifference(appState.coordinator.rewriteEngine.rules) {
      didCommit = await appState.replaceRewriteRules(replacement, forSpace: Space.defaultID)
    } changes: {
      $0 = replacement
    }

    #expect(didCommit)
    try expectNoDifference(persistence.reloadRewriteRules(forSpace: Space.defaultID), replacement)
    expectNoDifference(committedSpaceIDs, [Space.defaultID])
    #expect(appState.workspaceMutationNotice == nil)
  }

  @Test
  func `server viewer downgrade restores authoritative rules and shows the viewer notice`() async throws {
    let persistence = try makePersistence()
    let initial = [RewriteRule(name: "Before")]
    let optimistic = [RewriteRule(name: "Optimistic editor change")]
    let server = [RewriteRule(name: "Server authoritative")]
    try persistence.replaceRewriteRules(initial, forSpace: Space.defaultID)
    let appState = AppState(
      rewriteRules: initial,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { _ in .editor },
        requestRefresh: { _ in },
        workspaceMutationCommitted: { _ in
          do {
            try persistence.replaceRewriteRules(server, forSpace: Space.defaultID)
          } catch {
            Issue.record(error)
          }
          return .viewer
        },
      ),
    )

    let didCommit = await appState.replaceRewriteRules(optimistic, forSpace: Space.defaultID)

    #expect(!didCommit)
    expectNoDifference(appState.coordinator.rewriteEngine.rules, server)
    #expect(appState.workspaceMutationNotice == .accessChangedToViewer)
  }

  @Test
  func `transient sync failure keeps committed rules and reports pending synchronization`() async throws {
    let persistence = try makePersistence()
    let initial = [RewriteRule(name: "Before")]
    let replacement = [RewriteRule(name: "Saved locally")]
    try persistence.replaceRewriteRules(initial, forSpace: Space.defaultID)
    var refreshes = [UUID]()
    let appState = AppState(
      rewriteRules: initial,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { _ in .editor },
        requestRefresh: { refreshes.append($0) },
        workspaceMutationSettlement: { _ in .pending("The network is unavailable.") },
      ),
    )

    let didCommit = await appState.replaceRewriteRules(replacement, forSpace: Space.defaultID)

    #expect(didCommit)
    expectNoDifference(appState.coordinator.rewriteEngine.rules, replacement)
    try expectNoDifference(persistence.reloadRewriteRules(forSpace: Space.defaultID), replacement)
    expectNoDifference(refreshes, [])
    #expect(
      appState.workspaceMutationNotice
        == .synchronizationPending(
          "The change was saved on this Mac but has not synchronized yet. The network is unavailable."
        )
    )
  }

  @Test
  func `later successful sync clears an older pending rule notice`() async throws {
    let persistence = try makePersistence()
    let initial = [RewriteRule(name: "Before")]
    let first = [RewriteRule(name: "Saved while offline")]
    let second = [RewriteRule(name: "Saved and synchronized")]
    try persistence.replaceRewriteRules(initial, forSpace: Space.defaultID)
    var settlements: [WorkspaceMutationSettlement] = [
      .pending("The network is unavailable."),
      .synchronized(.editor),
    ]
    let appState = AppState(
      rewriteRules: initial,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { _ in .editor },
        requestRefresh: { _ in },
        workspaceMutationSettlement: { _ in settlements.removeFirst() },
      ),
    )

    #expect(await appState.replaceRewriteRules(first, forSpace: Space.defaultID))
    #expect(appState.workspaceMutationNotice?.title == "Workspace Change Pending")

    #expect(await appState.replaceRewriteRules(second, forSpace: Space.defaultID))

    #expect(appState.workspaceMutationNotice == nil)
    expectNoDifference(appState.coordinator.rewriteEngine.rules, second)
  }

  @Test
  func `older pending settlement cannot overwrite a newer successful sync`() async throws {
    let persistence = try makePersistence()
    let initial = [RewriteRule(name: "Before")]
    let first = [RewriteRule(name: "First")]
    let second = [RewriteRule(name: "Second")]
    try persistence.replaceRewriteRules(initial, forSpace: Space.defaultID)
    var continuations = [CheckedContinuation<WorkspaceMutationSettlement, Never>]()
    let appState = AppState(
      rewriteRules: initial,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { _ in .editor },
        requestRefresh: { _ in },
        workspaceMutationSettlement: { _ in
          await withCheckedContinuation { continuations.append($0) }
        },
      ),
    )

    let firstMutation = Task { @MainActor in
      await appState.replaceRewriteRules(first, forSpace: Space.defaultID)
    }
    while continuations.count < 1 {
      await Task.yield()
    }
    let secondMutation = Task { @MainActor in
      await appState.replaceRewriteRules(second, forSpace: Space.defaultID)
    }
    while continuations.count < 2 {
      await Task.yield()
    }

    continuations[1].resume(returning: .synchronized(.editor))
    #expect(await secondMutation.value)
    #expect(appState.workspaceMutationNotice == nil)

    continuations[0].resume(returning: .pending("The older sync failed."))
    #expect(await firstMutation.value)

    #expect(appState.workspaceMutationNotice == nil)
    expectNoDifference(appState.coordinator.rewriteEngine.rules, second)
  }

  @Test
  func `viewer can update only the local Map Local file binding`() throws {
    let persistence = try makePersistence()
    let rule = MapLocalRule(name: "Fixture", responseSource: .localFile)
    try persistence.replaceMapLocalRules([rule], forSpace: Space.defaultID)
    var committedSpaceIDs = [UUID]()
    let appState = AppState(
      mapLocalRules: [rule],
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { _ in .viewer },
        requestRefresh: { _ in },
        workspaceMutationCommitted: {
          committedSpaceIDs.append($0)
          return .viewer
        },
      ),
    )
    var didCommit = false

    expectDifference(appState.coordinator.mapLocalEngine.rules) {
      didCommit = appState.setMapLocalFileBinding(
        "/tmp/fixture.json",
        forRule: rule.id,
        inSpace: Space.defaultID,
      )
    } changes: {
      $0[0].localPath = "/tmp/fixture.json"
    }

    #expect(didCommit)
    #expect(try persistence.loadMapLocalFileBinding(forRule: rule.id, inSpace: Space.defaultID) == "/tmp/fixture.json")
    expectNoDifference(committedSpaceIDs, [])
    #expect(appState.workspaceMutationNotice == nil)
  }

  @Test
  func `account recovery barrier rejects Map Local file binding changes`() throws {
    let persistence = try makePersistence()
    let rule = MapLocalRule(name: "Fixture", responseSource: .localFile)
    try persistence.replaceMapLocalRules([rule], forSpace: Space.defaultID)
    try persistence.setMapLocalFileBinding(
      "/tmp/existing.json",
      forRule: rule.id,
      inSpace: Space.defaultID,
    )
    let stored = try persistence.reloadMapLocalRules(forSpace: Space.defaultID)
    var refreshes = [UUID]()
    let appState = AppState(
      mapLocalRules: stored,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { _ in .personal },
        workspaceMutationsAllowed: { false },
        requestRefresh: { refreshes.append($0) },
      ),
    )

    let didCommit = appState.setMapLocalFileBinding(
      "/tmp/reseed-overwrite.json",
      forRule: rule.id,
      inSpace: Space.defaultID,
    )

    #expect(!didCommit)
    expectNoDifference(appState.coordinator.mapLocalEngine.rules, stored)
    #expect(
      try persistence.loadMapLocalFileBinding(forRule: rule.id, inSpace: Space.defaultID)
        == "/tmp/existing.json"
    )
    expectNoDifference(refreshes, [Space.defaultID])
    #expect(appState.workspaceMutationNotice == .spaceUnavailable)
  }

  @Test
  func `shared active Space delete is rejected without changing active context`() throws {
    let persistence = try makePersistence()
    let shared = Space(name: "Shared", sortOrder: 1)
    try persistence.saveSpaceMetadata(shared)
    let appState = try AppState(
      spaces: persistence.reloadSpaces(),
      activeSpaceId: shared.id,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(access: { _ in .owner }, requestRefresh: { _ in }),
    )

    appState.deleteSpace(shared.id)

    #expect(appState.activeSpaceId == shared.id)
    #expect(appState.spaces.contains { $0.id == shared.id })
    #expect(try persistence.reloadSpaces().contains { $0.id == shared.id })
    #expect(appState.workspaceMutationNotice == .sharedSpaceCannotBeDeleted)
  }

  @Test
  func `unavailable shared Space cannot become the active runtime`() throws {
    let persistence = try makePersistence()
    let shared = Space(name: "Unavailable", sortOrder: 1)
    try persistence.saveSpaceMetadata(shared)
    var refreshes = [UUID]()
    let appState = try AppState(
      spaces: persistence.reloadSpaces(),
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { $0 == shared.id ? .unavailable : .personal },
        requestRefresh: { refreshes.append($0) },
      ),
    )

    appState.switchSpace(to: shared.id)

    #expect(appState.activeSpaceId == Space.defaultID)
    expectNoDifference(refreshes, [shared.id])
    #expect(appState.workspaceMutationNotice == .spaceUnavailable)
  }

  @Test
  func `deleting the open rule of a shared Space syncs to the end`() async throws {
    let rule = MapLocalRule(name: "Orders", matchPattern: "*/orders", responseSource: .inlineBody)
    let (syncs, synced) = AsyncStream.makeStream(of: Void.self)
    let appState = try sharedSpace(mapLocal: [rule], syncs: syncs)

    appState.appStore.send(.rules(.ruleTapped(rule.id)))
    let deletion = appState.appStore.send(.rules(.deleteRuleTapped(rule.id)))
    while !appState.activeRules.mapLocal.isEmpty {
      await Task.yield()
    }
    appState.appStore.send(.rules(.snapshotLoaded(appState.rulesSnapshot)))
    #expect(appState.appStore.rules.editor == nil)
    synced.yield()
    await deletion.finish()

    #expect(appState.workspaceMutationNotice == nil)
  }

  @Test
  func `a save that Discard leaves behind syncs to the end`() async throws {
    let rule = BreakpointRule(name: "Checkout")
    let (syncs, synced) = AsyncStream.makeStream(of: Void.self)
    let appState = try sharedSpace(breakpoints: [rule], syncs: syncs)

    appState.appStore.send(.rules(.ruleTapped(rule.id)))
    appState.appStore.send(.rules(.editor(.breakpoint(.binding(.set(\.name, "Checkout v2"))))))
    let save = appState.appStore.send(.rules(.editor(.breakpoint(.saveShortcutPressed))))
    while appState.activeRules.breakpoints.map(\.name) != ["Checkout v2"] {
      await Task.yield()
    }
    appState.appStore.send(.rules(.editor(.breakpoint(.binding(.set(\.name, "Checkout v3"))))))
    appState.appStore.send(.rules(.ruleTapped(rule.id)))
    appState.appStore.send(.rules(.exitQuestion(.presented(.discard))))
    #expect(appState.appStore.rules.editor == nil)
    synced.yield()
    await save.finish()

    expectNoDifference(appState.activeRules.breakpoints.map(\.name), ["Checkout v2"])
    #expect(appState.workspaceMutationNotice == nil)
  }

  @Test
  func `account recovery can force a revoked active Space back to Default`() throws {
    let persistence = try makePersistence()
    let shared = Space(name: "Recovering", sortOrder: 1)
    try persistence.saveSpaceMetadata(shared)
    let appState = try AppState(
      spaces: persistence.reloadSpaces(),
      activeSpaceId: shared.id,
      persistence: persistence,
      spaceAccess: SpaceAccessClient(
        access: { _ in .unavailable },
        workspaceMutationsAllowed: { false },
        requestRefresh: { _ in },
      ),
    )

    #expect(appState.fallBackFromUnavailableActiveSpace())
    #expect(appState.activeSpaceId == Space.defaultID)
    #expect(persistence.loadActiveSpaceId() == Space.defaultID)
  }

  @Test
  func `new request opens a blank editor in the Request window and asks before replacing a draft`() throws {
    let appState = try AppState(persistence: makePersistence())

    appState.newRequestButtonTapped()
    let editor = try #require(appState.appStore.requestWindow.editor)
    #expect(editor.source == .new)
    #expect(editor.method == "GET")
    #expect(editor.urlString == "https://")

    appState.appStore.send(.requestWindow(.editor(.binding(.set(\.urlString, "https://example.com/draft")))))
    appState.newRequestButtonTapped()
    #expect(appState.appStore.requestWindow.editor?.id == editor.id)
    #expect(appState.appStore.requestWindow.editor?.urlString == "https://example.com/draft")
    #expect(appState.appStore.requestWindow.pendingChange != nil)
  }

  @Test
  func `new request is unavailable without access to the active Space`() throws {
    let appState = try AppState(
      persistence: makePersistence(),
      spaceAccess: SpaceAccessClient(access: { _ in .unavailable }, requestRefresh: { _ in }),
    )

    appState.newRequestButtonTapped()

    #expect(appState.appStore.requestWindow.editor == nil)
  }

  @Test
  func `a closed request comes back from Traffic, but not behind a sheet`() throws {
    let appState = try makeAppState()
    let draft = close(draft: "https://example.com/draft", in: appState)
    appState.selectedSidebarSection = .allTraffic
    appState.isManagingSpaces = true

    let window = SheetWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    appState.mainWindow = window
    #expect(appState.reopenClosedRequest())
    #expect(appState.mainWindow === window)
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(appState.appStore.collectionsRequest.tabs.isEmpty)

    appState.mainWindow = nil
    #expect(!appState.reopenClosedRequest())
    #expect(appState.selectedSidebarSection == .collections)
    #expect(!appState.isManagingSpaces)
    #expect(appState.appStore.collectionsRequest.editor?.urlString == draft.urlString)

    appState.selectedSidebarSection = .allTraffic
    #expect(appState.reopenClosedRequest())
    #expect(appState.selectedSidebarSection == .allTraffic)
  }

  @Test
  func `a closed request the Request window has open by now leaves the page`() throws {
    let appState = try makeAppState()
    let draft = close(draft: "https://example.com/draft", in: appState)
    appState.appStore.send(.requestWindow(.open(draft)))
    appState.selectedSidebarSection = .allTraffic

    #expect(appState.reopenClosedRequest())
    #expect(appState.selectedSidebarSection == .allTraffic)
    #expect(appState.appStore.collectionsRequest.tabs.isEmpty)
    #expect(appState.appStore.collectionsRequest.nextClosedRequestID == nil)
  }

  private func makeAppState() throws -> AppState {
    try withDependencies {
      $0.uuid = .incrementing
    } operation: {
      try AppState(persistence: makePersistence())
    }
  }

  private func close(draft url: String, in appState: AppState) -> RepeatableRequest {
    let draft = RepeatableRequest(id: UUID(), source: .new, name: "", method: "GET", urlString: url)
    appState.appStore.send(.collectionsRequest(.open(draft)))
    appState.appStore.send(.collectionsRequest(.closeButtonTapped))
    appState.appStore.send(.collectionsRequest(.unsavedChoiceMade(.discard)))
    return draft
  }

  private func sharedSpace(
    breakpoints: [BreakpointRule] = [],
    mapLocal: [MapLocalRule] = [],
    syncs: AsyncStream<Void>,
  ) throws -> AppState {
    let persistence = try makePersistence()
    try persistence.replaceBreakpointRules(breakpoints, forSpace: Space.defaultID)
    try persistence.replaceMapLocalRules(mapLocal, forSpace: Space.defaultID)
    let appState = withDependencies {
      $0.uuid = .incrementing
    } operation: {
      AppState(
        breakpointRules: breakpoints,
        mapLocalRules: mapLocal,
        persistence: persistence,
        spaceAccess: SpaceAccessClient(
          access: { _ in .editor },
          requestRefresh: { _ in },
          workspaceMutationSettlement: { _ in
            for await _ in syncs {
              break
            }
            return Task.isCancelled ? .pending("The sync was cancelled.") : .synchronized(.editor)
          },
        ),
      )
    }
    appState.appStore.send(.rules(.snapshotLoaded(appState.rulesSnapshot)))
    return appState
  }

  private func makePersistence() throws -> PersistenceManager {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return persistence
  }
}

private final class SheetWindow: NSWindow {
  override var attachedSheet: NSWindow? {
    self
  }
}
