import AppKit
import ComposableArchitecture
import DesignTokens
import Foundation
import LensFoundation
import RuleEditorUI
import SwiftUI
import Testing
@testable import RulesFeature

@MainActor
struct RuleListScrollTests {
  private static let margin = AppLayout.Padding.sm
  private static let rowHeight: CGFloat = 40
  private static let viewHeight: CGFloat = 300

  @Test
  func `a row that can be seen whole moves nothing`() {
    #expect(offset(showing: 0 ... 200, from: 0) == 0)
    #expect(offset(showing: 120 ... 400, from: 100) == 100)
    #expect(offset(showing: nil, from: 100) == 100)
  }

  @Test
  func `a row cut off at either edge comes in whole, and no further`() {
    #expect(offset(showing: 280 ... 480, from: 0) == 480 + Self.margin - Self.viewHeight)
    #expect(offset(showing: 60 ... 200, from: 100) == 60 - Self.margin)
  }

  @Test
  func `a row taller than the list shows its top`() {
    #expect(offset(showing: 280 ... 900, from: 0) == 280 - Self.margin)
    #expect(offset(showing: 280 ... 900, from: 700) == 280 - Self.margin)
  }

  @Test
  func `the list never goes past its ends`() {
    #expect(offset(showing: 0 ... 40, from: 20) == 0)
    #expect(offset(showing: 940 ... 1000, from: 0) == 700)
    #expect(offset(showing: nil, from: 600, rowsHeight: 500) == 200)
    #expect(offset(showing: nil, from: 600, rowsHeight: 100) == 0)
  }

  @Test
  func `a part of a row comes with the row's top, if both fit`() {
    expectNoDifference(region(of: 280 ... 900, part: 400 ... 420), rect(280 ... 420))
    expectNoDifference(region(of: 280 ... 900, part: 700 ... 720), rect(700 ... 720))
    expectNoDifference(region(of: 280 ... 900, part: nil), rect(280 ... 900))
  }

  private func region(of row: ClosedRange<CGFloat>, part: ClosedRange<CGFloat>?) -> CGRect {
    RuleListScroller.region(of: rect(row), part: part.map(rect), viewHeight: Self.viewHeight)
  }

  private func offset(showing row: ClosedRange<CGFloat>?, from offset: CGFloat, rowsHeight: CGFloat = 1000) -> CGFloat {
    RuleListScroller.offset(
      showing: row.map(rect),
      from: offset,
      viewHeight: Self.viewHeight,
      rowsHeight: rowsHeight,
    )
  }

  private func rect(_ rows: ClosedRange<CGFloat>) -> CGRect {
    CGRect(x: 0, y: rows.lowerBound, width: 400, height: rows.upperBound - rows.lowerBound)
  }

  @Test
  func `opening the last card brings all of it into view`() async throws {
    let mounted = try await Mounted(rows: 20)
    defer { mounted.close() }

    mounted.model.open(row: 19, height: 200)

    #expect(await mounted.settles(at: 19 * 40 + 200 - 300))
    #expect(mounted.visibleRect.contains(NSRect(x: 0, y: 760, width: 1, height: 200)))
  }

  @Test
  func `a card the list can't hold shows its header at the top`() async throws {
    let mounted = try await Mounted(rows: 20)
    defer { mounted.close() }

    mounted.model.open(row: 7, height: 600)

    #expect(await mounted.settles(at: 7 * 40 - Self.margin))
  }

  @Test
  func `a field in the way of a save comes into view, with its card's header if both fit`() async throws {
    let mounted = try await Mounted(rows: 20, offset: 500)
    defer { mounted.close() }
    mounted.model.fields = [.pattern: 100, .status: 520]
    mounted.model.open(row: 7, height: 600)
    #expect(await mounted.settles(at: 7 * 40 - Self.margin))

    mounted.model.reveal(row: 7, part: .field(.status))
    #expect(await mounted.settles(at: 7 * 40 + 540 + Self.margin - 300))
    mounted.model.reveal(row: 7, part: .field(.status))
    #expect(await mounted.settles(at: 7 * 40 + 540 + Self.margin - 300))

    mounted.model.reveal(row: 7, part: .field(.pattern))
    #expect(await mounted.settles(at: 7 * 40 - Self.margin))
  }

  @Test
  func `a card that fits where it is moves nothing`() async throws {
    let mounted = try await Mounted(rows: 20, offset: 120)
    defer { mounted.close() }
    #expect(await mounted.settles(at: 120))

    mounted.model.open(row: 4, height: 200)

    #expect(await mounted.settles(at: 120))
  }

  @Test
  func `an editor that takes its height late still ends up in view`() async throws {
    let mounted = try await Mounted(rows: 20)
    defer { mounted.close() }

    mounted.model.open(row: 7, height: 90)
    #expect(mounted.offset == 7 * 40 + 90 + Self.margin - 300)
    mounted.model.openHeight = 200

    #expect(await mounted.settles(at: 7 * 40 + 200 + Self.margin - 300))
  }

  @Test
  func `a new folder that takes long to come is still brought into view`() async throws {
    let mounted = try await Mounted(rows: 20)
    defer { mounted.close() }

    mounted.model.folderRow = 20
    mounted.model.reveal = .init(row: .folder(Model.id(20)), count: 1)
    #expect(await mounted.settles(at: 0))
    mounted.model.count = 21

    #expect(await mounted.settles(at: 21 * 40 - 300))
  }

  @Test
  func `a rule a chip hid moves nothing when it is listed again`() async throws {
    let mounted = try await Mounted(rows: 20)
    defer { mounted.close() }

    mounted.model.reveal = .init(row: .rule(Model.id(20)), count: 1)
    #expect(await mounted.settles(at: 0))
    mounted.model.count = 21

    #expect(await mounted.settles(at: 0))
  }

  @Test
  func `once the person scrolls, the list is theirs`() async throws {
    let mounted = try await Mounted(rows: 20)
    defer { mounted.close() }

    mounted.model.open(row: 7, height: 90)
    let start = mounted.offset
    #expect(start == 7 * 40 + 90 + Self.margin - 300)
    mounted.wheel(by: 30)
    #expect(mounted.offset == start - 30)
    mounted.model.openHeight = 200

    #expect(await mounted.settles(at: start - 30))
  }

  @Test
  func `a list comes back where it was left, whatever is open in it`() async throws {
    let first = try await Mounted(rows: 20, offset: 260)
    #expect(await first.settles(at: 260))
    first.model.isShown = false
    #expect(await first.eventually { first.model.left == 260 })
    first.close()

    let second = try await Mounted(rows: 20, offset: 260, open: 2, height: 200)
    defer { second.close() }
    #expect(await second.settles(at: 260))
  }

  @Test
  func `a list that comes back for a row starts at it`() async throws {
    let mounted = try await Mounted(rows: 20, offset: 0, open: 15, height: 100, isRevealed: true)
    defer { mounted.close() }

    #expect(await mounted.settles(at: 15 * 40 + 100 + Self.margin - 300))
  }

  @Test
  func `a closed folder's rows leave the list at its new end`() async throws {
    let mounted = try await Mounted(rows: 20, offset: 500)
    defer { mounted.close() }
    #expect(await mounted.settles(at: 500))

    mounted.model.count = 12

    #expect(await mounted.settles(at: 12 * 40 - 300))
  }

  @MainActor
  @Observable
  fileprivate final class Model {
    var count: Int
    var folderRow: Int?
    var openRow: Int?
    var openHeight: CGFloat
    var fields: [RuleEditorField: CGFloat] = [:]
    var reveal: RulesFeature.State.Reveal?
    var isShown = true
    var left: CGFloat?

    init(count: Int, openRow: Int?, openHeight: CGFloat, isRevealed: Bool) {
      self.count = count
      self.openRow = openRow
      self.openHeight = openHeight
      if isRevealed, let openRow {
        reveal = .init(row: .rule(Self.id(openRow)), count: 1)
      }
    }

    func open(row: Int, height: CGFloat) {
      openRow = row
      openHeight = height
      reveal = .init(row: .rule(Self.id(row)), count: (reveal?.count ?? 0) + 1)
    }

    func reveal(row: Int, part: RuleEditorPart) {
      reveal = .init(row: .rule(Self.id(row)), part: part, count: (reveal?.count ?? 0) + 1)
    }

    func item(_ row: Int) -> RuleTree.Item {
      row == folderRow ? .folder(Self.id(row)) : .rule(Self.id(row))
    }

    static func id(_ row: Int) -> UUID {
      UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", row))!
    }
  }

  private struct ListView: View {
    let model: Model
    let offset: CGFloat

    var body: some View {
      if model.isShown {
        list
      }
    }

    private var list: some View {
      RuleListScrollView(
        arrangement: .init(
          rows: (0 ..< model.count).map(model.item),
          openRuleID: model.openRow.map(Model.id),
          reveal: model.reveal,
        ),
        offset: offset,
        onDisappear: { model.left = $0 },
      ) { scroller in
        VStack(spacing: 0) {
          ForEach(0 ..< model.count, id: \.self) { row in
            Color.clear
              .frame(height: row == model.openRow ? model.openHeight : rowHeight)
              .overlay(alignment: .top) {
                if row == model.openRow {
                  fields
                }
              }
              .modifier(RuleListRow(item: model.item(row), reveal: model.reveal, scroller: scroller))
          }
        }
      }
    }

    private var fields: some View {
      ZStack(alignment: .top) {
        ForEach(Array(model.fields.keys), id: \.self) { field in
          Color.clear
            .frame(height: 20)
            .ruleEditorPart(.field(field))
            .padding(.top, model.fields[field])
        }
      }
    }
  }

  @MainActor
  private final class Mounted {
    let model: Model
    private let window: NSWindow
    private let scrollView: NSScrollView

    init(
      rows: Int,
      offset: CGFloat = 0,
      open: Int? = nil,
      height: CGFloat = 0,
      isRevealed: Bool = false,
    ) async throws {
      model = Model(count: rows, openRow: open, openHeight: height, isRevealed: isRevealed)
      let size = NSSize(width: 400, height: viewHeight)
      let root = NSHostingView(rootView: ListView(model: model, offset: offset).frame(width: size.width, height: size.height))
      window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false,
      )
      window.isReleasedWhenClosed = false
      window.contentView = root
      root.layoutSubtreeIfNeeded()
      scrollView = try #require(Self.scrollView(in: root))
    }

    var offset: CGFloat {
      window.contentView?.layoutSubtreeIfNeeded()
      return scrollView.contentView.bounds.minY
    }

    var visibleRect: NSRect {
      scrollView.documentVisibleRect
    }

    func wheel(by distance: CGFloat) {
      let clip = scrollView.contentView
      clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY - distance))
      scrollView.reflectScrolledClipView(clip)
      NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scrollView)
    }

    func settles(at goal: CGFloat) async -> Bool {
      guard await eventually({ offset == goal }) else {
        Issue.record("The list is at \(offset), not \(goal)")
        return false
      }
      try? await Task.sleep(for: RuleListScroller.settlingTime * 2)
      return offset == goal
    }

    func eventually(_ condition: () -> Bool) async -> Bool {
      for _ in 0 ..< 100 {
        if condition() {
          return true
        }
        try? await Task.sleep(for: .milliseconds(20))
      }
      return condition()
    }

    func close() {
      window.contentView = nil
      window.close()
    }

    private static func scrollView(in root: NSView) -> NSScrollView? {
      var queue = [root]
      while let view = queue.popLast() {
        if let scrollView = view as? NSScrollView {
          return scrollView
        }
        queue.append(contentsOf: view.subviews)
      }
      return nil
    }
  }
}
