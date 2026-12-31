import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class RequestTabDragController {
  static let distance: CGFloat = 8
  nonisolated static let settlingTime: TimeInterval = 0.18

  private struct Press {
    var id: UUID
    var point: CGPoint
  }

  private(set) var held: UUID?
  private(set) var isSettling = false
  private(set) var x: CGFloat = 0
  private(set) var offsets: [UUID: CGFloat] = [:]

  @ObservationIgnored weak var scrollView: NSScrollView?
  @ObservationIgnored var reduceMotion = false
  @ObservationIgnored var moved: (UUID, Int) -> Void = { _, _ in }
  @ObservationIgnored var finished: () -> Void = {
  }

  @ObservationIgnored var feedback = {
    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
  }

  @ObservationIgnored private(set) var pointer: CGFloat = 0
  @ObservationIgnored private var press: Press?
  @ObservationIgnored private var drag: RequestTabDrag?
  @ObservationIgnored private var places: [RequestTabLayout.Place] = []
  @ObservationIgnored private var sight: RequestTabDrag.Sight = .init()
  @ObservationIgnored private var settling: Task<Void, Never>?

  var isFollowing: Bool {
    held != nil && !isSettling
  }

  func titlePressed(_ id: UUID, at point: CGPoint) {
    finish()
    press = Press(id: id, point: point)
  }

  func pointerMoved(to point: CGPoint) {
    pointer = point.x
    if isFollowing {
      follow()
    } else if let press, hypot(point.x - press.point.x, point.y - press.point.y) >= Self.distance {
      pickUp(press)
    }
  }

  func pointerReleased() {
    press = nil
    guard isFollowing, let drag else { return }
    settle()
    if let place = drag.newPlace {
      moved(drag.id, place)
    }
  }

  func dragCancelled() {
    press = nil
    guard isFollowing else { return }
    drag?.returnHome()
    settle()
  }

  func sightChanged(_ sight: RequestTabDrag.Sight) {
    self.sight = sight
    if isFollowing {
      follow()
    } else if let drag {
      x = drag.x - sight.scrolled
    }
  }

  func tabsChanged(_ places: [RequestTabLayout.Place]) {
    self.places = places
    guard isFollowing else { return }
    guard var next = drag?.over(places) else { return reset() }
    _ = next.move(to: pointer, in: sight)
    show(next)
  }

  func finish() {
    press = nil
    guard held != nil else { return }
    reset()
    finished()
  }

  private func pickUp(_ press: Press) {
    self.press = nil
    guard
      let place = places.first(where: { $0.id == press.id }),
      let picked = RequestTabDrag(press.id, among: places, grab: press.point.x - (place.x - sight.scrolled))
    else { return }
    settling?.cancel()
    drag = picked
    held = press.id
    isSettling = false
    follow()
  }

  private func follow() {
    guard var next = drag else { return }
    let isAtAnotherPlace = next.move(to: pointer, in: sight)
    show(next)
    if isAtAnotherPlace {
      feedback()
    }
  }

  private func settle() {
    guard var next = drag else { return }
    next.settle()
    isSettling = true
    show(next)
    let time: Duration = reduceMotion ? .milliseconds(32) : .seconds(Self.settlingTime + 0.02)
    settling = Task {
      try? await Task.sleep(for: time)
      if !Task.isCancelled {
        finish()
      }
    }
  }

  private func show(_ next: RequestTabDrag) {
    drag = next
    x = next.x - sight.scrolled
    let offsets = next.offsets
    if self.offsets != offsets {
      self.offsets = offsets
    }
  }

  private func reset() {
    settling?.cancel()
    settling = nil
    drag = nil
    held = nil
    isSettling = false
    offsets = [:]
  }
}
