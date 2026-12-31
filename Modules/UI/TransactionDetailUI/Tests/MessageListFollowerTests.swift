import AppKit
import Testing
@testable import TransactionDetailUI

@MainActor
struct MessageListFollowerTests {
  @Test
  func `a list at its end goes on to the new one`() {
    let list = MessageTable(rows: 20)
    list.scroll(to: 19)
    list.add(1)
    #expect(!list.shows(20))
    list.follower.rowsAdded(after: 19)
    #expect(list.shows(20))
  }

  @Test
  func `a list that is scrolled up stays where it is`() {
    let list = MessageTable(rows: 20)
    list.scroll(to: 19)
    list.scroll(to: 5)
    let top = list.top
    list.add(1)
    list.follower.rowsAdded(after: 19)
    #expect(list.top == top)
  }

  @Test
  func `a list that had room left follows the first message that finds none`() {
    let list = MessageTable(rows: 4)
    list.add(1)
    list.follower.rowsAdded(after: 3)
    #expect(list.top == 0)
    list.add(1)
    list.follower.rowsAdded(after: 4)
    #expect(list.shows(5))
  }

  @Test
  func `messages that come faster than they are drawn are followed to the last`() {
    let list = MessageTable(rows: 20)
    list.scroll(to: 19)
    list.add(1)
    list.follower.rowsAdded(after: 19)
    list.add(50)
    list.follower.rowsAdded(after: 60)
    #expect(list.shows(70))
  }

  @Test
  func `the place that was the end before is not the end`() {
    let list = MessageTable(rows: 20)
    list.scroll(to: 19)
    list.add(1)
    list.follower.rowsAdded(after: 19)
    let formerEnd = list.top

    list.scroll(to: 5)
    list.add(20)
    list.follower.rowsAdded(after: 20)
    list.scroll(to: 20)
    #expect(list.top == formerEnd)
    list.add(1)
    list.follower.rowsAdded(after: 40)
    #expect(list.top == formerEnd)
  }

  @Test
  func `a list that got lower still follows`() {
    let list = MessageTable(rows: 20)
    list.scroll(to: 19)
    list.add(1)
    list.follower.rowsAdded(after: 19)
    list.resize(to: 60)
    #expect(!list.shows(20))
    list.add(1)
    list.follower.rowsAdded(after: 20)
    #expect(list.shows(21))
  }

  @Test
  func `other rows because of a filter end the following`() {
    let list = MessageTable(rows: 20)
    list.scroll(to: 19)
    list.add(1)
    list.follower.rowsAdded(after: 19)
    let top = list.top

    list.follower.rowsFiltered()
    list.add(30)
    list.add(1)
    list.follower.rowsAdded(after: 50)
    #expect(list.top == top)
  }
}

@MainActor
private final class MessageTable: NSObject, NSTableViewDataSource {
  let follower: MessageListFollower = .init()
  private let table: NSTableView = .init()
  private let scrollView: NSScrollView
  private let window: NSWindow
  private var rows: Int

  init(rows: Int) {
    self.rows = rows
    let frame = NSRect(x: 0, y: 0, width: 200, height: 100)
    scrollView = NSScrollView(frame: frame)
    window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    super.init()
    table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("message")))
    table.headerView = nil
    table.style = .plain
    table.rowHeight = 20
    table.intercellSpacing = .zero
    table.dataSource = self
    scrollView.documentView = table
    window.isReleasedWhenClosed = false
    window.contentView = NSView(frame: frame)
    window.contentView?.addSubview(scrollView)
    table.reloadData()
    scrollView.layoutSubtreeIfNeeded()
    follower.table = table
  }

  var top: CGFloat {
    scrollView.documentVisibleRect.minY
  }

  func shows(_ row: Int) -> Bool {
    let seen = scrollView.documentVisibleRect
    let place = table.rect(ofRow: row)
    return place.minY >= seen.minY && place.maxY <= seen.maxY
  }

  func scroll(to row: Int) {
    table.scrollRowToVisible(row)
  }

  func add(_ count: Int) {
    rows += count
    table.noteNumberOfRowsChanged()
  }

  func resize(to height: CGFloat) {
    scrollView.setFrameSize(NSSize(width: 200, height: height))
    scrollView.layoutSubtreeIfNeeded()
  }

  func numberOfRows(in _: NSTableView) -> Int {
    rows
  }

  func tableView(_: NSTableView, objectValueFor _: NSTableColumn?, row _: Int) -> Any? {
    nil
  }
}
