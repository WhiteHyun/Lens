import Foundation
import Sentry

@MainActor
public enum CrashReports {
  public enum Process: String, Sendable {
    case app
    case core
  }

  private static var process: Process?
  private static var keys: TelemetryKeys = .bundled

  public static func start(process: Process, keys: TelemetryKeys = .bundled) {
    self.process = process
    self.keys = keys
    settingsChanged()
  }

  public static func settingsChanged() {
    let shares = TelemetrySettings.sharesCrashReports()
    if let process, let dsn = keys.sentryDSN {
      if shares, !SentrySDK.isEnabled {
        SentrySDK.start { options in
          configure(options, dsn: dsn, process: process)
        }
      } else if !shares, SentrySDK.isEnabled {
        SentrySDK.close()
      }
    }
    if !shares {
      TelemetrySettings.forgetCrashReportID()
    }
  }

  nonisolated static func configure(_ options: Options, dsn: String, process: Process) {
    options.dsn = dsn
    options.releaseName = releaseName()
    options.environment = "production"
    options.sendDefaultPii = false
    options.enableCrashHandler = true
    options.enableUncaughtNSExceptionReporting = true
    options.enableAppHangTracking = true
    options.enableAutoSessionTracking = false
    options.enableNetworkBreadcrumbs = false
    options.enableNetworkTracking = false
    options.enableCaptureFailedRequests = false
    options.failedRequestTargets = []
    options.tracePropagationTargets = []
    options.enableAutoPerformanceTracing = false
    options.enableFileIOTracing = false
    options.enableCoreDataTracing = false
    options.tracesSampleRate = 0
    options.enableLogs = false
    options.enableMetrics = false
    options.enableMetricKit = false
    options.urlSession = TelemetryNetwork.directSession
    options.beforeBreadcrumb = { breadcrumb in
      allowedBreadcrumbCategories.contains(breadcrumb.category) ? breadcrumb : nil
    }
    options.beforeSend = { event in
      scrub(event)
    }
    options.initialScope = { scope in
      scope.setTag(value: process.rawValue, key: "process")
      return scope
    }
  }

  nonisolated static let allowedBreadcrumbCategories: Set<String> = ["app.lifecycle", "device.event", "started"]

  nonisolated static func scrub(_ event: Event) -> Event {
    if let message = event.message {
      event.message = SentryMessage(formatted: TelemetryRedaction.scrub(message.formatted))
    }
    for exception in event.exceptions ?? [] {
      exception.value = TelemetryRedaction.scrub(exception.value)
    }
    event.breadcrumbs = event.breadcrumbs?.filter { allowedBreadcrumbCategories.contains($0.category) }
    for breadcrumb in event.breadcrumbs ?? [] {
      breadcrumb.message = TelemetryRedaction.scrub(breadcrumb.message)
      breadcrumb.data = nil
    }
    for image in event.debugMeta ?? [] {
      image.codeFile = TelemetryRedaction.scrubUserPath(image.codeFile)
    }
    let stacks = (event.threads ?? []).compactMap(\.stacktrace) + (event.exceptions ?? []).compactMap(\.stacktrace)
    for frame in stacks.flatMap(\.frames) {
      frame.package = TelemetryRedaction.scrubUserPath(frame.package)
    }
    event.request = nil
    event.serverName = nil
    event.extra = nil
    event.user = User(userId: TelemetrySettings.crashReportID())
    return event
  }

  private nonisolated static func releaseName() -> String {
    let info = Bundle.main.infoDictionary ?? [:]
    let version = info["CFBundleShortVersionString"] as? String ?? "0"
    let build = info["CFBundleVersion"] as? String ?? "0"
    return "lens@\(version)+\(build)"
  }
}
