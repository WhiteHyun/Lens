import Foundation
import LensFoundation
import Observation
import ProxyEngine

struct FirstCaptureLauncher {
  var launch: @MainActor (
    _ probe: FirstCaptureProbe,
    _ context: FirstCaptureVerification.Context,
  ) async throws -> Void

  static let live = Self { probe, context in
    switch context.target {
    case .mac:
      try await send(probe.url(for: .http))
      try await send(probe.url(for: .https))

    case .iOSSimulator:
      let pageURL = probe.verificationPageURL(endpoint: context.endpoint)
      let result = await runXcrun(arguments: ["simctl", "openurl", "booted", pageURL.absoluteString])
      guard result.exitCode == 0 else {
        throw FirstCaptureLaunchError.commandFailed(result.stderr)
      }

    case .iOSPhysicalDevice, .androidEmulator, .androidPhysicalDevice:
      break
    }
  }

  private static func send(_ url: URL) async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: url)
    request.timeoutInterval = 15
    request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
    _ = try await session.data(for: request)
  }

  private static func runXcrun(
    arguments: [String]
  ) async -> (exitCode: Int32, stderr: String) {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = arguments
        let stderrPipe = Pipe()
        process.standardOutput = Pipe()
        process.standardError = stderrPipe
        do {
          try process.run()
        } catch {
          continuation.resume(returning: (1, error.localizedDescription))
          return
        }
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let stderr = String(data: stderrData, encoding: .utf8)?
          .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        continuation.resume(returning: (process.terminationStatus, stderr))
      }
    }
  }
}

private enum FirstCaptureLaunchError: LocalizedError {
  case commandFailed(String)

  var errorDescription: String? {
    switch self {
    case let .commandFailed(message):
      message.isEmpty ? String(localized: "The target could not open the verification page.") : message
    }
  }
}

@Observable
@MainActor
final class FirstCaptureVerifier {
  private(set) var verification: FirstCaptureVerification = .init() {
    didSet {
      guard case .running = oldValue.state else { return }
      switch verification.state {
      case .running, .idle: return
      case .succeeded, .failed, .timedOut:
        if let event = ProductEvent.verification(verification.state) {
          AppTelemetry.track(event)
        }
      }
    }
  }

  private(set) var environment: FirstCaptureVerification.Environment?

  @ObservationIgnored private let launcher: FirstCaptureLauncher
  @ObservationIgnored private let timeout: Duration
  @ObservationIgnored private let now: () -> Date
  @ObservationIgnored private let makeProbe: () -> FirstCaptureProbe
  @ObservationIgnored var watchProbe: @MainActor (CaptureProbeMatcher) -> AsyncStream<TrafficRow> = { _ in
    AsyncStream { $0.finish() }
  }

  @ObservationIgnored private var watchedMatcher: CaptureProbeMatcher?
  @ObservationIgnored private var watchTask: Task<Void, Never>?
  @ObservationIgnored private var launchTask: Task<Void, Never>?
  @ObservationIgnored private var timeoutTask: Task<Void, Never>?

  init(
    launcher: FirstCaptureLauncher = .live,
    timeout: Duration = .seconds(45),
    now: @escaping () -> Date = Date.init,
    makeProbe: @escaping () -> FirstCaptureProbe = { FirstCaptureProbe() },
  ) {
    self.launcher = launcher
    self.timeout = timeout
    self.now = now
    self.makeProbe = makeProbe
  }

  func prepare(
    context: FirstCaptureVerification.Context,
    environment: FirstCaptureVerification.Environment,
  ) {
    self.environment = environment
    guard verification.state.context != context else { return }
    begin(context: context)
  }

  func updateEnvironment(_ environment: FirstCaptureVerification.Environment) {
    self.environment = environment
  }

  func retry() {
    guard let context = verification.state.context else { return }
    begin(context: context)
  }

  func reset() {
    cancelTasks()
    verification = FirstCaptureVerification()
    synchronizeProbeWatch()
    environment = nil
  }

  func isSuccessful(for context: FirstCaptureVerification.Context) -> Bool {
    verification.isSuccessful(for: context)
  }

  func coreChanged() {
    watchTask?.cancel()
    watchTask = nil
    watchedMatcher = nil
    synchronizeProbeWatch()
  }

  func observe(_ row: TrafficRow) {
    verification.observe(captureEvent(from: row))
    synchronizeProbeWatch()
    if case .succeeded = verification.state {
      cancelTasks()
    }
  }

  private func begin(context: FirstCaptureVerification.Context) {
    cancelTasks()
    let probe = makeProbe()
    verification.start(context: context, probe: probe, at: now())
    if let event = ProductEvent.verification(verification.state) {
      AppTelemetry.track(event)
    }
    synchronizeProbeWatch()

    timeoutTask = Task { @MainActor [weak self] in
      do {
        guard let self else { return }
        try await Task.sleep(for: timeout)
        guard currentProbeToken == probe.token, let environment else { return }
        verification.timeOut(environment: environment)
        synchronizeProbeWatch()
      } catch {
        return
      }
    }

    launchTask = Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        try await launcher.launch(probe, context)
      } catch {
        guard currentProbeToken == probe.token else { return }
        verification.fail(.launchFailed(error.localizedDescription))
        synchronizeProbeWatch()
        timeoutTask?.cancel()
      }
    }
  }

  private var currentProbeToken: UUID? {
    switch verification.state {
    case let .running(run), let .failed(run, _), let .timedOut(run, _): run.probe.token
    case let .succeeded(success): success.probe.token
    case .idle: nil
    }
  }

  private func captureEvent(from row: TrafficRow) -> FirstCaptureVerification.CaptureEvent {
    FirstCaptureVerification.CaptureEvent(
      url: row.url,
      isHTTPS: row.isHTTPS,
      startTime: row.startTime,
      statusCode: row.statusCode,
      completionTime: row.completionTime,
      connectionState: row.connectionState,
      clientAddress: row.clientAddress,
    )
  }

  private func synchronizeProbeWatch() {
    let matcher: CaptureProbeMatcher?
    if case let .running(run) = verification.state {
      let requiresRemoteClient =
        switch run.context.target {
        case .iOSPhysicalDevice, .androidPhysicalDevice:
          true
        case .mac, .iOSSimulator, .androidEmulator:
          false
        }
      matcher = CaptureProbeMatcher(
        startedAt: run.startedAt,
        httpURL: run.probe.url(for: .http),
        httpsURL: run.probe.url(for: .https),
        requiresRemoteClient: requiresRemoteClient,
        endpointHost: run.context.endpoint.host,
      )
    } else {
      matcher = nil
    }
    guard matcher != watchedMatcher else { return }
    watchTask?.cancel()
    watchTask = nil
    watchedMatcher = matcher
    guard let matcher else { return }
    let rows = watchProbe(matcher)
    watchTask = Task { [weak self] in
      for await row in rows {
        self?.observe(row)
      }
      guard !Task.isCancelled, let self, watchedMatcher == matcher else { return }
      watchedMatcher = nil
      watchTask = nil
    }
  }

  private func cancelTasks() {
    launchTask?.cancel()
    launchTask = nil
    timeoutTask?.cancel()
    timeoutTask = nil
  }
}
