import CoreGraphics

public enum BodyEditorPlace: String, Sendable, CaseIterable {
  case mapLocal
  case rewrite

  public var storageKey: String {
    "bodyEditorHeight.\(rawValue)"
  }
}

public struct BodyEditorHeight: Equatable, Sendable {
  public static let minimum: CGFloat = 120
  public static let maximum: CGFloat = 720
  public static let savedFit: Double = -1

  public let defaultHeight: CGFloat

  public init(defaultHeight: CGFloat) {
    self.defaultHeight = defaultHeight
  }

  public func height(saved: Double, contentHeight: CGFloat) -> CGFloat {
    if saved > 0 {
      Self.clamped(CGFloat(saved))
    } else if saved < 0 {
      fitted(to: contentHeight)
    } else {
      defaultHeight
    }
  }

  public func saved(for height: CGFloat) -> Double {
    abs(height - defaultHeight) < 0.5 ? 0 : Double(Self.clamped(height))
  }

  public func dragged(from start: CGFloat, by translation: CGFloat) -> CGFloat {
    Self.clamped((start + translation).rounded())
  }

  public func fitted(to contentHeight: CGFloat) -> CGFloat {
    min(max(contentHeight.rounded(.up), defaultHeight), Self.maximum)
  }

  public func canFit(_ contentHeight: CGFloat) -> Bool {
    fitted(to: contentHeight) - defaultHeight >= 0.5
  }

  public func toggled(saved: Double, contentHeight: CGFloat) -> Double {
    saved == 0 && canFit(contentHeight) ? Self.savedFit : 0
  }

  private static func clamped(_ height: CGFloat) -> CGFloat {
    min(max(height, minimum), maximum)
  }
}
