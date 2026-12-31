import AppKit
import CustomDump
import SwiftUI
import Testing
@testable import WorkspaceChromeUI

@MainActor
struct PageToolbarLayoutTests {
  @Test
  func `the filters have a second row where the field would get too narrow`() async throws {
    let screen = try await Screen(filterWidth: 100)
    defer { screen.close() }
    expectNoDifference(screen.places, Places(
      search: CGRect(x: 0, y: 0, width: 244, height: 24),
      filters: CGRect(x: 252, y: 2, width: 100, height: 20),
      tools: CGRect(x: 360, y: 2, width: 40, height: 20),
      height: 24,
    ))

    try await screen.setFilterWidth(200)
    expectNoDifference(screen.places, Places(
      search: CGRect(x: 0, y: 0, width: 352, height: 24),
      filters: CGRect(x: 0, y: 28, width: 200, height: 20),
      tools: CGRect(x: 360, y: 2, width: 40, height: 20),
      height: 48,
    ))
  }

  @Test
  func `without filters the field has their room`() async throws {
    let screen = try await Screen(filterWidth: 0)
    defer { screen.close() }
    expectNoDifference(screen.places.search, CGRect(x: 0, y: 0, width: 352, height: 24))
    expectNoDifference(screen.places.height, 24)
  }

  @Test
  func `the field keeps the caret when the row wraps under it`() async throws {
    let screen = try await Screen(filterWidth: 100)
    defer { screen.close() }
    let field = try #require(screen.field)
    screen.window.makeFirstResponder(field)
    #expect(field.currentEditor() != nil)

    for width in [200, 100, 200] as [CGFloat] {
      try await screen.setFilterWidth(width)
      expectNoDifference(screen.places.filters.width, width)
      expectNoDifference(screen.places.height, width == 200 ? 48 : 24)
      #expect(screen.field === field)
      #expect(field.currentEditor() != nil)
    }
  }
}

private struct Places: Equatable {
  var search: CGRect = .zero
  var filters: CGRect = .zero
  var tools: CGRect = .zero
  var height: CGFloat = 0
}

@Observable
private final class Toolbar {
  var filterWidth: CGFloat
  @ObservationIgnored var places: Places = .init()

  init(filterWidth: CGFloat) {
    self.filterWidth = filterWidth
  }
}

private struct ToolbarView: View {
  let toolbar: Toolbar
  @State private var text = "orders"

  var body: some View {
    PageToolbarLayout(spacing: 8, rowSpacing: 4) {
      TextField("Search", text: $text)
        .textFieldStyle(.plain)
        .frame(minWidth: 120, idealWidth: 180, maxWidth: .infinity)
        .frame(height: 24)
        .modifier(PlaceReport { toolbar.places.search = $0 })
      Color.red
        .frame(width: toolbar.filterWidth, height: toolbar.filterWidth == 0 ? 0 : 20)
        .modifier(PlaceReport { toolbar.places.filters = $0 })
      Color.blue
        .frame(width: 40, height: 20)
        .modifier(PlaceReport { toolbar.places.tools = $0 })
    }
    .coordinateSpace(.named("toolbar"))
    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { toolbar.places.height = $0 }
    .frame(width: 400, height: 100, alignment: .top)
  }
}

private struct PlaceReport: ViewModifier {
  let changed: (CGRect) -> Void

  func body(content: Content) -> some View {
    content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named("toolbar")) } action: { changed($0) }
  }
}

@MainActor
private final class Screen {
  let window: NSWindow
  private let toolbar: Toolbar

  init(filterWidth: CGFloat) async throws {
    toolbar = Toolbar(filterWidth: filterWidth)
    window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 400, height: 100),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: ToolbarView(toolbar: toolbar))
    window.orderFrontRegardless()
    try await settle()
  }

  func close() {
    window.close()
  }

  func setFilterWidth(_ width: CGFloat) async throws {
    toolbar.filterWidth = width
    try await settle()
  }

  var places: Places {
    toolbar.places
  }

  var field: NSTextField? {
    window.contentView.flatMap { Self.field(in: $0) }
  }

  private func settle() async throws {
    try await Task.sleep(for: .milliseconds(100))
    window.contentView?.layoutSubtreeIfNeeded()
  }

  private static func field(in view: NSView) -> NSTextField? {
    view as? NSTextField ?? view.subviews.lazy.compactMap { field(in: $0) }.first
  }
}
