import CoreGraphics
import Foundation
import MotionUI

struct RequestTabDrag: Equatable {
  struct Sight: Equatable {
    var scrolled: CGFloat = 0
    var width: CGFloat = 0
  }

  let id: UUID
  private let ids: [UUID]
  private let home: CGFloat
  private let width: CGFloat
  private let grab: CGFloat
  private var line: LineDrag

  init?(_ id: UUID, among places: [RequestTabLayout.Place], grab: CGFloat) {
    guard
      let index = places.firstIndex(where: { $0.id == id }),
      let line = LineDrag(index, of: places.map { $0.maxX - $0.x }, among: 0 ... places.count - 1)
    else { return nil }
    self.id = id
    self.grab = grab
    self.line = line
    ids = places.map(\.id)
    home = places[index].x
    width = places[index].maxX - home
  }

  var x: CGFloat {
    home + line.offset
  }

  var newPlace: Int? {
    line.target == line.start ? nil : line.target
  }

  var offsets: [UUID: CGFloat] {
    let offsets = ids.indices.filter { $0 != line.start }.map { (ids[$0], line.offset(at: $0)) }
    return Dictionary(uniqueKeysWithValues: offsets.filter { $0.1 != 0 })
  }

  mutating func move(to pointer: CGFloat, in sight: Sight) -> Bool {
    let margin = RequestTabLayout.washOutset
    let last = max(margin, sight.width - margin - width)
    return line.move(to: min(max(pointer - grab, margin), last) + sight.scrolled - home)
  }

  mutating func settle() {
    line.settle()
  }

  mutating func returnHome() {
    line.returnHome()
  }

  func over(_ places: [RequestTabLayout.Place]) -> Self? {
    Self(id, among: places, grab: grab)
  }
}
