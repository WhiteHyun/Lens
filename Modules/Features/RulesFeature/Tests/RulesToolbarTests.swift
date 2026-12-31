import AppKit
import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RulesClient
import SwiftUI
import Testing
@testable import RulesFeature

@MainActor
@Suite(.serialized)
struct RulesToolbarTests {
  private static let breakpoint: BreakpointRule = .init(id: UUID(1), name: "Checkout", matchPattern: "*/checkout")

  @Test
  func `the toolbar and an empty page both say New Rule`() async throws {
    let page = Page(rules: RulesSnapshot(), width: 900)
    defer { page.close() }
    try await page.settle()

    let names = page.buttons.map(\.label)
    expectNoDifference(names.filter { $0.contains("Rule") }, ["New Rule", "New Rule"])
    #expect(!names.contains("Add"))
  }

  @Test(arguments: [590, 700, 760, 780, 800, 820, 860, 1100] as [CGFloat])
  func `New Rule stays in the page and clear of the chips`(width: CGFloat) async throws {
    let page = Page(rules: Self.rules, width: width)
    defer { page.close() }
    try await page.settle()

    let newRule = try #require(page.buttons.first { $0.label == "New Rule" }).frame
    let chips = page.buttons.filter { $0.identifier.hasPrefix("quick-filter-") }.map(\.frame)
    try #require(chips.count == 4)
    #expect(newRule.width > 0)
    #expect(page.frame.contains(newRule), "\(newRule) in \(page.frame)")
    #expect(chips.allSatisfy { page.frame.contains($0) && !$0.intersects(newRule) }, "\(newRule) by \(chips)")
  }

  @Test
  func `search and New Rule take a second row only while one has no room`() async throws {
    var isWrapped = [Bool]()
    for width: CGFloat in [590, 1100] {
      let page = Page(rules: Self.rules, width: width)
      defer { page.close() }
      try await page.settle()
      let newRule = try #require(page.buttons.first { $0.label == "New Rule" }).frame
      let all = try #require(page.buttons.first { $0.identifier == "quick-filter-All" }).frame
      isWrapped.append(newRule.maxY <= all.minY)
    }
    expectNoDifference(isWrapped, [true, false])
  }

  private static var rules: RulesSnapshot {
    RulesSnapshot(
      breakpoints: [breakpoint],
      tree: RuleTree(folders: [], rules: [.init(id: breakpoint.id, kind: .breakpoint, sortOrder: 0)]),
    )
  }
}

@MainActor
private final class Page {
  struct Button {
    var label: String
    var identifier: String
    var frame: CGRect
  }

  private let window: NSWindow

  init(rules: RulesSnapshot, width: CGFloat) {
    _ = NSApplication.shared
    var state = RulesFeature.State()
    state.access = .personal
    state.snapshot = rules
    let store = Store(initialState: state) {
      RulesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
    }
    let size = CGSize(width: width, height: 500)
    window = NSWindow(
      contentRect: CGRect(origin: CGPoint(x: -20000, y: -34000), size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(
      rootView: RulesPageView(store: store)
        .environment(TrafficStore())
        .frame(width: size.width, height: size.height)
    )
    window.orderFrontRegardless()
  }

  var frame: CGRect {
    window.frame
  }

  var buttons: [Button] {
    window.contentView.map { buttons(in: $0) } ?? []
  }

  func settle() async throws {
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    for _ in 0 ..< 100 {
      window.contentView?.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(25))
      if buttons.contains(where: { $0.label == "New Rule" && !$0.frame.isEmpty }) {
        break
      }
    }
  }

  func close() {
    window.contentView = nil
    window.close()
  }

  private func buttons(in element: AnyObject) -> [Button] {
    let children = (element.accessibilityChildren?() ?? nil) ?? []
    let found = children.flatMap { buttons(in: $0 as AnyObject) }
    guard element.accessibilityRole?() == .button else { return found }
    let button = Button(
      label: (element.accessibilityLabel?() ?? nil) ?? "",
      identifier: element.accessibilityIdentifier?() ?? "",
      frame: element.accessibilityFrame?() ?? .zero,
    )
    return [button] + found
  }
}
