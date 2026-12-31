import AppKit
import ComposableArchitecture
import Foundation
import LensFoundation
import SpaceAccessClient
import SpaceManagementClient
import SpacesFeature
import SwiftUI
import Testing
@testable import ManageSpacesFeature

@MainActor
@Suite(.serialized)
struct SpacePanelMenuTests {
  private let work: Space = .init(id: UUID(1), name: "Work", sortOrder: 1)

  @Test(arguments: [
    (SpaceAccess.personal, true, ["Rename", "Edit Theme Color…", "", "Copy Space ID", "", "Delete Space…"]),
    (.personal, false, ["Rename", "", "Copy Space ID", "", "Delete Space…"]),
    (.viewer, true, ["Edit Theme Color…", "", "Copy Space ID"]),
    (.viewer, false, ["Copy Space ID"]),
  ])
  func `the theme is edited in its editor, and only where it can be`(
    access: SpaceAccess,
    editsTheme: Bool,
    titles: [String],
  ) async throws {
    let page = makePage(editsTheme: editsTheme)
    let opened = try await OpenMenu { page.panelMenuItems(work, role: SpaceRolePresentation(access: access)) }
    defer { opened.close() }

    expectNoDifference(opened.menu.items.map(\.title), titles)
    #expect(opened.menu.items.allSatisfy { !$0.hasSubmenu })
  }

  @Test
  func `Edit Theme Color… saves the name being edited, closes the manager and asks for that Space`() async throws {
    let steps = LockIsolated<[String]>([])
    let saved = LockIsolated<[Space]>([])
    var state = ManageSpaces.State()
    state.editing.sharing = [work.id: .init(access: .personal, participantCount: 0)]
    state.editing.renamingSpaceId = work.id
    state.editing.nameDraft = "Research"
    let page = makePage(
      state,
      onDismiss: { steps.withValue { $0.append("closed") } },
      onEditTheme: { id in steps.withValue { $0.append("theme of \(id)") } },
      updateSpace: { space in saved.withValue { $0.append(space) } },
    )
    let opened = try await OpenMenu { page.panelMenuItems(work, role: SpaceRolePresentation(access: .personal)) }
    defer { opened.close() }

    let place = try #require(opened.menu.items.firstIndex { $0.title == "Edit Theme Color…" })
    opened.menu.performActionForItem(at: place)
    for _ in 0 ..< 100 where saved.value.isEmpty || steps.value.count < 2 {
      try await Task.sleep(for: .milliseconds(20))
    }

    expectNoDifference(steps.value, ["closed", "theme of \(work.id)"])
    var renamed = work
    renamed.name = "Research"
    expectNoDifference(saved.value, [renamed])
    #expect(page.editing.renamingSpaceId == nil)
  }

  private func makePage(
    _ state: ManageSpaces.State = ManageSpaces.State(),
    editsTheme: Bool = true,
    onDismiss: @escaping () -> Void = {
    },
    onEditTheme: @escaping (UUID) -> Void = { _ in },
    updateSpace: @escaping @MainActor @Sendable (Space) -> Void = { _ in },
  ) -> ManageSpacesView<Color> {
    let store = Store(initialState: state) {
      ManageSpaces()
    } withDependencies: {
      $0.spaceManagement.updateSpace = updateSpace
    }
    return ManageSpacesView(
      store: store,
      spaces: Store(initialState: SpaceFeature.State(spaces: [.makeDefault(), work])) { SpaceFeature() },
      canEditTheme: { _ in editsTheme },
      colorHex: { $0.colorHex },
      onDismiss: onDismiss,
      onEditTheme: onEditTheme,
      onNewSpace: {
      },
      wash: { _ in Color.clear },
    )
  }
}

@MainActor
private final class OpenMenu {
  let menu: NSMenu
  private let window: NSWindow

  init(@ViewBuilder _ content: () -> some View) async throws {
    _ = NSApplication.shared
    let items = content()
    let host = NSHostingView(rootView: Color.white.frame(width: 200, height: 40).contextMenu { items })
    let window = NSWindow(
      contentRect: CGRect(x: -20000, y: -30000, width: 200, height: 40),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    self.window = window
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    let place = NSPoint(x: 100, y: 20)
    let click = try #require(NSEvent.mouseEvent(
      with: .rightMouseDown,
      location: place,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    ))
    menu = try #require(host.hitTest(place)?.menu(for: click))
    let made = menu.items
    menu.delegate?.menuNeedsUpdate?(menu)
    menu.delegate?.menuWillOpen?(menu)
    for _ in 0 ..< 100 where menu.items.first === made.first {
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  func close() {
    window.close()
  }
}
