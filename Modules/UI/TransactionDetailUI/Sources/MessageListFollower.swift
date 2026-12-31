import AppKit
import SwiftUI

@MainActor
final class MessageListFollower {
  weak var table: NSTableView?

  private static let slack: CGFloat = 1

  private var end: CGFloat?

  func rowsAdded(after row: Int) {
    guard let table, let scrollView = table.enclosingScrollView else { return }
    table.layoutSubtreeIfNeeded()
    let seen = scrollView.documentVisibleRect
    guard wasAtEnd(row, of: table, seen: seen) else {
      end = nil
      return
    }
    table.scrollRowToVisible(table.numberOfRows - 1)
    table.layoutSubtreeIfNeeded()
    table.scrollRowToVisible(table.numberOfRows - 1)
    end = scrollView.documentVisibleRect.minY
  }

  func rowsFiltered() {
    end = nil
  }

  private func wasAtEnd(_ row: Int, of table: NSTableView, seen: CGRect) -> Bool {
    if let end, seen.minY >= end - Self.slack {
      return true
    }
    return row < table.numberOfRows && table.rect(ofRow: row).maxY <= seen.maxY + Self.slack
  }
}

struct MessageTableProbe: NSViewRepresentable {
  let follower: MessageListFollower

  final class Probe: NSView {
    weak var follower: MessageListFollower?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil, let table = enclosingScrollView?.documentView as? NSTableView {
        follower?.table = table
      }
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }
  }

  func makeNSView(context _: Context) -> Probe {
    let probe = Probe()
    probe.follower = follower
    return probe
  }

  func updateNSView(_: Probe, context _: Context) {
  }
}
