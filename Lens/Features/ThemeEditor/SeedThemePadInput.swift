import CoreGraphics

struct SeedThemePadDragInput {
  let pointerAtBegin: CGPoint
  let knobCenterAtBegin: CGPoint?

  func colorPoint(for pointer: CGPoint) -> CGPoint {
    guard let center = knobCenterAtBegin else { return pointer }
    return CGPoint(
      x: center.x + (pointer.x - pointerAtBegin.x),
      y: center.y + (pointer.y - pointerAtBegin.y),
    )
  }
}
