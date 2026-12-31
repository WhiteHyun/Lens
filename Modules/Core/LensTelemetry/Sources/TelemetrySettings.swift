import Foundation
import LensMCPProtocol

public enum TelemetrySettings {
  public static let shareAnalyticsKey = "privacy.shareAnalytics"
  public static let shareCrashReportsKey = "privacy.shareCrashReports"
  public static let noticeShownKey = "privacy.noticeShown"
  public static let noticeRevisionKey = "privacy.noticeRevision"
  static let deviceIDKey = "analytics.deviceID"
  static let crashReportIDKey = "crashReports.installID"

  public static let changed = Notification.Name("\(LensPreferences.domain).privacySettingsChanged")

  public static func sharesAnalytics() -> Bool {
    LensPreferences.bool(shareAnalyticsKey, default: true)
  }

  public static func sharesCrashReports() -> Bool {
    LensPreferences.bool(shareCrashReportsKey, default: true)
  }

  public static func deviceID() -> String {
    storedID(deviceIDKey)
  }

  public static func forgetDeviceID() {
    forgetID(deviceIDKey)
  }

  public static func crashReportID() -> String {
    storedID(crashReportIDKey)
  }

  public static func forgetCrashReportID() {
    forgetID(crashReportIDKey)
  }

  private static func storedID(_ key: String) -> String {
    let domain = LensPreferences.domain as CFString
    CFPreferencesAppSynchronize(domain)
    if let id = CFPreferencesCopyAppValue(key as CFString, domain) as? String, !id.isEmpty {
      return id
    }
    let id = UUID().uuidString
    CFPreferencesSetAppValue(key as CFString, id as CFString, domain)
    CFPreferencesAppSynchronize(domain)
    return id
  }

  private static func forgetID(_ key: String) {
    let domain = LensPreferences.domain as CFString
    CFPreferencesSetAppValue(key as CFString, nil, domain)
    CFPreferencesAppSynchronize(domain)
  }

  public static func postChange() {
    DistributedNotificationCenter.default().postNotificationName(
      changed,
      object: nil,
      userInfo: nil,
      deliverImmediately: true,
    )
  }
}

public struct TelemetryKeys: Equatable, Sendable {
  public var sentryDSN: String?
  public var amplitudeAPIKey: String?

  public init(sentryDSN: String?, amplitudeAPIKey: String?) {
    self.sentryDSN = sentryDSN
    self.amplitudeAPIKey = amplitudeAPIKey
  }

  public init(info: [String: Any]) {
    sentryDSN = Self.value(info["LensSentryDSN"])
    amplitudeAPIKey = Self.value(info["LensAmplitudeAPIKey"])
  }

  public static var bundled: TelemetryKeys {
    TelemetryKeys(info: Bundle.main.infoDictionary ?? [:])
  }

  static func value(_ raw: Any?) -> String? {
    guard
      let value = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
      !value.isEmpty, !value.hasPrefix("$(")
    else { return nil }
    return value
  }
}
