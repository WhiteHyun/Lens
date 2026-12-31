import CoreGraphics

public nonisolated enum TooltipPlacement {
  public static let gap: CGFloat = 6
  public static let screenMargin: CGFloat = 8

  public static func frame(size: CGSize, anchor: CGRect, screen: CGRect) -> CGRect {
    var origin = CGPoint(x: anchor.midX - size.width / 2, y: anchor.minY - gap - size.height)
    if origin.y < screen.minY + screenMargin {
      origin.y = anchor.maxY + gap
    }
    let minX = screen.minX + screenMargin
    let maxX = screen.maxX - screenMargin - size.width
    origin.x = max(minX, min(origin.x, maxX))
    return CGRect(origin: origin, size: size)
  }
}
