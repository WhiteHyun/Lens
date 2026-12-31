import Foundation
import LensFoundation
import LensTelemetry

@MainActor
enum AppTelemetry {
  private static let outbox: AnalyticsOutbox? = .live(named: "analytics-app-outbox.json")

  static func start() {
    CrashReports.start(process: .app)
    guard isEnabled else { return }
    send(.appLaunched())
    let version = AnalyticsContext.runningVersion
    guard version != "unknown" else { return }
    if let previous = UserDefaults.standard.string(forKey: versionKey), previous != version {
      send(AnalyticsEvent(name: "app_updated", time: .now, properties: ["previous_version": .string(previous)]))
    }
    UserDefaults.standard.set(version, forKey: versionKey)
  }

  private static let versionKey = "analytics.previousVersion"
  private(set) static var epoch: UInt = 0
  static var isEnabled: Bool {
    outbox != nil && TelemetrySettings.sharesAnalytics()
  }

  private static var features: Set<FeatureUse> = []

  static func record(_ feature: FeatureUse) {
    guard !features.contains(feature), isEnabled else { return }
    features.insert(feature)
    send(AnalyticsEvent(name: feature.rawValue, time: .now))
  }

  static func track(_ product: @autoclosure () -> ProductEvent) {
    guard isEnabled else { return }
    send(product().event)
  }

  static func send(_ event: AnalyticsEvent) {
    guard let outbox, TelemetrySettings.sharesAnalytics() else { return }
    Task { await outbox.send([event]) }
  }

  static func settingsChanged() {
    CrashReports.settingsChanged()
    if !TelemetrySettings.sharesAnalytics() {
      epoch &+= 1
      features.removeAll()
      UserDefaults.standard.removeObject(forKey: versionKey)
      TelemetrySettings.forgetDeviceID()
      if let outbox {
        Task { await outbox.discardAll() }
      }
    }
    TelemetrySettings.postChange()
  }
}
