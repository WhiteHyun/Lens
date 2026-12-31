import Foundation

public enum WhatsNewLaunchDecision: Equatable, Sendable {
  case nothing
  case record(String)
  case show(AppVersion)
}

public enum WhatsNewSchedule {
  public static func launchDecision(
    lastSeen: String?,
    wasSetUpBeforeLaunch: Bool,
    currentVersion: String,
    releases: [WhatsNewRelease],
  ) -> WhatsNewLaunchDecision {
    guard let current = AppVersion(currentVersion) else { return .nothing }
    let seen = lastSeen.flatMap { AppVersion($0) }
    if let seen, seen >= current {
      return .nothing
    }
    guard wasSetUpBeforeLaunch else {
      return .record(currentVersion)
    }
    let unseen = releases
      .filter { $0.version <= current }
      .filter { release in
        guard let seen else { return true }
        return release.version > seen
      }
      .max { $0.version < $1.version }
    guard let unseen else { return .record(currentVersion) }
    return .show(unseen.version)
  }

  public static func latestRelease(
    upTo currentVersion: String,
    in releases: [WhatsNewRelease],
  ) -> WhatsNewRelease? {
    guard let current = AppVersion(currentVersion) else { return nil }
    return releases
      .filter { $0.version <= current }
      .max { $0.version < $1.version }
  }
}
