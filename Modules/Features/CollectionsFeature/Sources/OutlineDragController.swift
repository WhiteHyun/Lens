import AppKit
import LensFoundation
import MotionUI
import Observation
import SidebarUI
import SwiftUI

@MainActor
@Observable
final class OutlineDragController {
  struct Outline {
    var rows = [CollectionsOutline.Row]()
    var tree: CollectionTree = .init(collections: [], requests: [])
    var canReorder = false
  }

  private struct Press {
    var item: CollectionTree.Item
    var point: CGPoint
  }

  private(set) var pressed: CollectionTree.Item?
  private(set) var drag: OutlineDrag?
  private(set) var isDragging = false
  private(set) var isSettling = false
  private(set) var heldTop: CGFloat = 0
  private(set) var origin: CGFloat = 0
  private(set) var height: CGFloat = 0

  @ObservationIgnored weak var table: NSTableView?
  @ObservationIgnored var reduceMotion = false
  @ObservationIgnored var moved: (CollectionTree.Item, CollectionsOutline.Move) -> Void = { _, _ in }
  @ObservationIgnored var opened: (UUID) -> Void = { _ in }
  @ObservationIgnored var feedback = {
    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
  }

  @ObservationIgnored var outline: Outline = .init()
  @ObservationIgnored private(set) var pointer: CGPoint = .zero
  @ObservationIgnored private var press: Press?
  @ObservationIgnored private var grab: CGFloat = 0
  @ObservationIgnored private var landing: CollectionsOutline.Move?
  @ObservationIgnored private var settling: Task<Void, Never>?
  @ObservationIgnored private var opening: (id: UUID, task: Task<Void, Never>)?

  var isFollowing: Bool {
    isDragging && !isSettling
  }

  func rowPressed(_ item: CollectionTree.Item, at point: CGPoint) {
    finish()
    press = Press(item: item, point: point)
    pressed = item
  }

  func pointerMoved(to point: CGPoint) {
    pointer = point
    if isFollowing {
      follow()
    } else if
      let press, outline.canReorder,
      hypot(point.x - press.point.x, point.y - press.point.y) >= SidebarMetrics.dragDistance {
      pickUp(press)
    }
  }

  func pointerReleased() {
    press = nil
    pressed = nil
    guard isFollowing else { return }
    follow()
    guard let drag else { return }
    let move = drag.target.move
    settle()
    if move != drag.home.move {
      landing = move
      moved(drag.item, move)
    }
  }

  func dragCancelled() {
    press = nil
    pressed = nil
    landing = nil
    guard var drag else { return }
    drag.returnHome()
    withAnimation(part) { self.drag = drag }
    settle()
  }

  func listMoved(origin: CGFloat, height: CGFloat) {
    self.origin = origin
    self.height = height
    if isFollowing {
      follow()
    }
  }

  func outlineChanged(_ outline: Outline) {
    self.outline = outline
    guard let drag else { return }
    if isSettling {
      if
        let landing, outline.tree.parent(of: drag.item) == landing.collectionID,
        outline.tree.items(in: landing.collectionID).firstIndex(of: drag.item) == landing.index {
        self.landing = nil
      }
      return
    }
    guard outline.canReorder, let next = drag.over(outline.rows, tree: outline.tree, pointer: pointed) else {
      press = nil
      return finish()
    }
    withAnimation(Animation.sidebarReflow.unlessReduced(reduceMotion)) { self.drag = next }
    waitToOpen(next.closedReceiver)
  }

  func moveFailed() {
    if landing != nil {
      dragCancelled()
    }
  }

  func finish() {
    settling?.cancel()
    settling = nil
    waitToOpen(nil)
    landing = nil
    pressed = nil
    guard isDragging else { return }
    drag = nil
    isDragging = false
    isSettling = false
  }

  private var part: Animation? {
    Animation.sidebarPart.unlessReduced(reduceMotion)
  }

  private var pointed: CGFloat {
    min(max(pointer.y, 0), height) - origin
  }

  private func pickUp(_ press: Press) {
    self.press = nil
    pressed = nil
    guard let drag = OutlineDrag(press.item, in: outline.rows, tree: outline.tree) else { return }
    grab = press.point.y - origin - drag.restingTop
    self.drag = drag
    isDragging = true
    moveHeld()
    Task {
      try? await Task.sleep(for: .milliseconds(16))
      if isFollowing {
        follow()
      }
    }
  }

  private func follow() {
    moveHeld()
    guard var next = drag, next.point(at: pointed) else { return }
    feedback()
    withAnimation(part) { drag = next }
    waitToOpen(next.closedReceiver)
  }

  private func moveHeld() {
    heldTop = min(max(pointer.y - grab, 0), max(height - SidebarMetrics.rowHeight, 0))
  }

  private func settle() {
    waitToOpen(nil)
    isSettling = true
    heldTop = origin + (drag?.restingTop ?? 0)
    settling?.cancel()
    settling = Task {
      try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 130))
      for _ in 0 ..< 60 where landing != nil && !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(16))
      }
      try? await Task.sleep(for: .milliseconds(32))
      if !Task.isCancelled {
        finish()
      }
    }
  }

  private func waitToOpen(_ id: UUID?) {
    guard opening?.id != id else { return }
    opening?.task.cancel()
    opening = id.flatMap { id in
      guard !outline.tree.items(in: id).isEmpty else { return nil }
      return (id, Task {
        try? await Task.sleep(for: .milliseconds(500))
        if !Task.isCancelled {
          opened(id)
        }
      })
    }
  }
}
