import AppKit
import ComposableArchitecture
import Foundation
import SwiftUI
import Testing
@testable import RequestWindowFeature

@MainActor
struct RequestTabLayoutTests {
  @Test(arguments: [
    "List accounts",
    "GET /api/users",
    "Wj",
    "계정 목록 조회",
    "주문 취소 (v2)",
    "日本語のリクエスト",
    "emoji 😀 name",
    "Untitled Request",
  ])
  func `a title has the room for every way it is drawn`(title: String) {
    let room = RequestTabLayout.width(of: title)
    for weight in [Font.Weight.regular, .semibold] {
      for isItalic in [false, true] {
        let text = Text(verbatim: title).font(.system(size: 12).weight(weight)).italic(isItalic).lineLimit(1)
        let size = NSHostingController(rootView: text).sizeThatFits(in: CGSize(width: 1000, height: 100))
        #expect(size.width <= room, "\(title), \(weight), italic: \(isItalic)")
      }
    }
  }

  @Test
  func `a long title is cut at 180 points, however many letters that is`() {
    let layout = layout(String(repeating: "W", count: 60), String(repeating: "가", count: 60), "List accounts", "")
    #expect(layout.places.map(\.titleWidth) == [180, 180, RequestTabLayout.width(of: "List accounts"), 0])
    #expect(layout.places.map(\.isCut) == [true, true, false, false])
  }

  @Test
  func `nothing moves with the selection, the dot or a preview that is kept`() {
    var layout = layout("List accounts", "Create checkout", "Health")
    let places = layout.places
    layout.show(.init(tabs: layout.content.tabs, selection: UUID(3)), pointer: nil)
    expectNoDifference(layout.places, places)

    var tabs = layout.content.tabs
    tabs[0].isEdited = true
    tabs[1].isPreview = true
    layout.show(.init(tabs: tabs, selection: UUID(1)), pointer: places[1].x)
    expectNoDifference(layout.places, places)
  }

  @Test
  func `a tab is its title and the sixteen points after it`() {
    let layout = layout("List accounts", "Health")
    let first = layout.places[0]
    expectNoDifference(layout.spot(at: 0), .init(id: UUID(1), part: .title))
    expectNoDifference(layout.spot(at: first.titleWidth - 1), .init(id: UUID(1), part: .title))
    expectNoDifference(layout.spot(at: first.titleWidth), .init(id: UUID(1), part: .mark))
    expectNoDifference(layout.spot(at: first.titleWidth + 15), .init(id: UUID(1), part: .mark))
    expectNoDifference(layout.spot(at: first.titleWidth + 16), .init(id: UUID(2), part: .title))
    #expect(layout.spot(at: layout.length) == nil)
  }

  @Test
  func `the tabs after a closed one bring their x under the pointer, one after another`() throws {
    var layout = layout("List accounts", "Create checkout", "Health", "Delete a very long customer record", "Ping")
    let mark = layout.places[1].maxX - 8
    let length = layout.length
    #expect(layout.spot(at: mark) == .init(id: UUID(2), part: .mark))
    #expect(!layout.isHeld)

    for next in [3, 4, 5] {
      try close(#require(layout.spot(at: mark)?.id), in: &layout, pointer: mark)
      #expect(layout.spot(at: mark) == .init(id: UUID(next), part: .mark))
      #expect(layout.isHeld)
      #expect(layout.length == length)
    }
    close(UUID(5), in: &layout, pointer: mark)
    #expect(layout.spot(at: mark) == nil)

    layout.letGo()
    #expect(!layout.isHeld)
    expectNoDifference(layout.places, self.layout("List accounts").places)
    #expect(layout.length == layout.places[0].maxX)
  }

  @Test
  func `each tab has the width of its title again once the pointer leaves`() {
    var layout = layout("Health", "Create checkout", "Ping")
    let mark = layout.places[0].maxX - 8
    close(UUID(1), in: &layout, pointer: mark)
    #expect(layout.places.map(\.titleWidth) == ["Health", "Ping"].map { RequestTabLayout.width(of: $0) })
    #expect(layout.places.map(\.isCut) == [true, false])
    layout.letGo()
    #expect(layout.places.map(\.titleWidth) == ["Create checkout", "Ping"].map { RequestTabLayout.width(of: $0) })
    #expect(layout.places.map(\.isCut) == [false, false])
  }

  @Test
  func `a tab that comes back while the strip is held takes its place from the next one`() {
    let all = layout("Health", "Create checkout", "Ping")
    var layout = all
    let mark = layout.places[0].maxX - 8
    close(UUID(1), in: &layout, pointer: mark)
    #expect(layout.isHeld)
    layout.show(all.content, pointer: mark)
    #expect(!layout.isHeld)
    expectNoDifference(layout.places, all.places)
  }

  @Test
  func `a tab that closes somewhere else holds nothing for the pointer`() {
    var layout = layout("Health", "Create checkout", "Ping")
    let widths = layout.places.map(\.titleWidth)
    close(UUID(1), in: &layout, pointer: nil)
    #expect(!layout.isHeld)
    #expect(layout.places.map(\.titleWidth) == Array(widths.dropFirst()))

    layout = self.layout("Health", "Create checkout", "Ping")
    close(UUID(1), in: &layout, pointer: layout.places[2].x)
    #expect(!layout.isHeld)
    #expect(layout.places.map(\.titleWidth) == Array(widths.dropFirst()))
  }

  @Test
  func `⌘W with the pointer on the tab holds nothing, and ends what an xmark held`() {
    var layout = layout("Health", "Create checkout", "Ping", "List accounts")
    let widths = layout.places.map(\.titleWidth)
    let mark = layout.places[0].maxX - 8
    close(UUID(1), in: &layout, pointer: mark, byPointer: false)
    #expect(!layout.isHeld)
    #expect(layout.places.map(\.titleWidth) == Array(widths.dropFirst()))

    layout = self.layout("Health", "Create checkout", "Ping", "List accounts")
    close(UUID(1), in: &layout, pointer: mark)
    #expect(layout.isHeld)
    close(UUID(3), in: &layout, pointer: mark, byPointer: false)
    #expect(!layout.isHeld)
    #expect(layout.places.map(\.titleWidth) == [widths[1], widths[3]])
  }

  @Test
  func `a preview that gives its place to another takes the width of its own title`() {
    var layout = layout("Health", "Ping")
    var tabs = layout.content.tabs
    tabs[0] = RequestTabItem(id: UUID(9), title: "Create checkout", isPreview: true)
    let old = layout
    layout.show(.init(tabs: tabs, selection: UUID(9)), pointer: 4)
    #expect(layout.places[0].titleWidth == RequestTabLayout.width(of: "Create checkout"))
    #expect(!layout.isHeld)
    #expect(!layout.slides(from: old))
  }

  @Test
  func `the name being typed has a field's width and takes its own clicks`() {
    var layout = layout("Health", "Ping")
    layout.show(.init(tabs: layout.content.tabs, selection: UUID(1), renaming: UUID(1)), pointer: nil)
    #expect(layout.places[0].titleWidth == 168)
    #expect(layout.spot(at: 4) == nil)
    #expect(layout.spot(at: 170) == nil)
    #expect(layout.spot(at: 190) == .init(id: UUID(2), part: .title))
  }

  @Test
  func `tabs slide over one that closed and apart for one that comes back`() {
    let all = layout("Health", "Ping", "Create checkout")
    let two = layout(ids: [1, 3], "Health", "Create checkout")
    let first = layout("Health", "Ping")
    #expect(two.slides(from: all))
    #expect(first.slides(from: all))
    #expect(all.slides(from: two))
    #expect(!all.slides(from: first))
    #expect(!all.slides(from: .init()))
    #expect(!all.slides(from: all))
  }

  private func layout(ids: [Int]? = nil, _ titles: String...) -> RequestTabLayout {
    var layout = RequestTabLayout()
    let ids = ids ?? Array(1 ... titles.count)
    let tabs = zip(ids, titles).map { RequestTabItem(id: UUID($0), title: $1) }
    layout.show(.init(tabs: tabs, selection: tabs.first?.id), pointer: nil)
    return layout
  }

  private func close(_ id: UUID, in layout: inout RequestTabLayout, pointer: CGFloat?, byPointer: Bool = true) {
    var content = layout.content
    content.tabs.removeAll { $0.id == id }
    layout.show(content, pointer: pointer, closedByPointer: byPointer ? id : nil)
  }
}
