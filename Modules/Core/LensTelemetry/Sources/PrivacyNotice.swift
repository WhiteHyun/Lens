import Foundation

public enum PrivacyNotice: Equatable, Sendable {
  case introduction
  case addition

  public static let currentRevision = 3

  public static func due(hasSeenIntroduction: Bool, seenRevision: Int, sharesAnalytics: Bool) -> PrivacyNotice? {
    guard hasSeenIntroduction else { return .introduction }
    return sharesAnalytics && seenRevision < currentRevision ? .addition : nil
  }
}
