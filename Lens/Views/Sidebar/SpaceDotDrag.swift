import LensFoundation
import MotionUI
import SwiftUI

nonisolated struct SpaceDotDrag: Equatable {
  static let slotWidth: CGFloat = 14

  let id: UUID
  let spaces: [Space]
  private(set) var isSettling = false

  private var line: LineDrag

  init?(_ id: UUID, among spaces: [Space], movable: Set<UUID>) {
    let places = spaces.indices.filter { movable.contains(spaces[$0].id) }
    guard
      let first = places.first, let last = places.last, movable.contains(id),
      let start = spaces.firstIndex(where: { $0.id == id }),
      let line = LineDrag(start, of: spaces.map { _ in Self.slotWidth }, among: first ... last)
    else { return nil }
    self.id = id
    self.spaces = spaces
    self.line = line
  }

  var order: [UUID] {
    line.order(of: spaces.map(\.id))
  }

  var hasMoved: Bool {
    line.target != line.start
  }

  mutating func move(to distance: CGFloat) -> Bool {
    line.move(to: distance)
  }

  mutating func settle() {
    isSettling = true
    line.settle()
  }

  func offset(at index: Int) -> CGFloat {
    line.offset(at: index)
  }
}
