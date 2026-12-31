import SwiftUI

extension Animation {
  public static let lensHover: Animation = .easeOut(duration: 0.12)

  public static let lensToggle: Animation = .easeInOut(duration: 0.16)

  public static let lensFade: Animation = .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.3)

  public static let lensSmooth: Animation = .spring(response: 0.5, dampingFraction: 1)

  public static let lensSnappy: Animation = .spring(response: 0.25, dampingFraction: 0.7)

  public static let lensPop: Animation = .spring(response: 0.3, dampingFraction: 0.6)
}

extension Animation {
  public func unlessReduced(_ reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : self
  }
}
