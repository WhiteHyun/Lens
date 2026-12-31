import Foundation
import LensFoundation
import LensMCPProtocol
import LensTelemetry
import ProxyEngine

@MainActor
public final class CoreUsage {
  private let outbox: AnalyticsOutbox
  private let fileURL: URL
  private let now: () -> Date
  private let isAllowed: () -> Bool
  private let deviceID: () -> String
  private var usage: DailyUsage
  private var allowed: Bool
  private var hasUnsavedCounts = false
  private var tick: Task<Void, Never>?

  var activeSpaceID: () -> UUID? = { nil }
  var isAgentRule: (UUID) -> Bool = { _ in false }
  var deviceTargets: () -> RuleDeviceTargets = { .init() }
  var spaceAccess: CoreSpaceAccess?
  private var deletedSimulators: Set<TrafficClientID> = []
  var readSimulators: @Sendable () async -> InstalledSimulators = { await .onThisMac() }

  public init(
    outbox: AnalyticsOutbox,
    fileURL: URL,
    now: @escaping () -> Date = Date.init,
    isAllowed: @escaping () -> Bool = { TelemetrySettings.sharesAnalytics() },
    deviceID: @escaping () -> String = { TelemetrySettings.deviceID() },
  ) {
    self.outbox = outbox
    self.deviceID = deviceID
    self.fileURL = fileURL
    self.now = now
    self.isAllowed = isAllowed
    allowed = isAllowed()
    usage = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(DailyUsage.self, from: $0) }
      ?? DailyUsage()
    if !allowed {
      forget()
    }
  }

  public static func live(keys: TelemetryKeys = .bundled) -> CoreUsage? {
    guard let outbox = AnalyticsOutbox.live(named: "analytics-core-outbox.json", keys: keys) else { return nil }
    return CoreUsage(outbox: outbox, fileURL: TelemetryFiles.url("analytics-usage.json"))
  }

  public func record(_ traffic: TrafficUsage) {
    guard allowed else { return }
    let day = DailyUsage.day(of: now())
    let spaceID = activeSpaceID()
    switch traffic {
    case let .captured(sender, foundSender):
      usage.recordCapture(day: day, spaceID: spaceID)
      usage.recordSender(
        simulator: sender.simulatorID,
        isUnknown: sender == .thisMac && !foundSender,
        rules: DailyUsage.DeviceRules(deviceTargets(), deletedSimulators: deletedSimulators),
        day: day,
        spaceID: spaceID,
      )

    case let .ruleApplied(rule):
      usage.recordRule(
        rule.kind.usageKind,
        byAgent: isAgentRule(rule.ruleID),
        forDevices: deviceTargets().devices[rule.ruleID] != nil,
        day: day,
        spaceID: spaceID,
      )
    }
    hasUnsavedCounts = true
  }

  public func recordCall(tool: String, client: ClientIdentity?, failed: Bool) {
    guard allowed else { return }
    usage.recordCall(
      tool: tool,
      client: client?.name,
      failed: failed,
      day: DailyUsage.day(of: now()),
      spaceID: activeSpaceID(),
    )
    hasUnsavedCounts = true
  }

  public func start(interval: Duration = .seconds(60)) {
    tick?.cancel()
    tick = Task { [weak self] in
      await self?.sendFinishedDays()
      while !Task.isCancelled {
        await self?.updateDeletedSimulators()
        try? await Task.sleep(for: interval)
        guard let self else { return }
        save()
        await sendFinishedDays()
      }
    }
  }

  func updateDeletedSimulators() async {
    let chosen = deviceTargets().devices.values.reduce(into: Set<TrafficClientID>()) { chosen, devices in
      chosen.formUnion(devices.filter(\.isSimulator))
    }
    guard allowed, !chosen.isEmpty else {
      deletedSimulators = []
      return
    }
    let installed = await readSimulators()
    deletedSimulators = chosen.subtracting((installed.all + installed.unlisted).map { .simulator($0.udid) })
  }

  public func stop() {
    tick?.cancel()
    tick = nil
    save()
  }

  public func settingsChanged() {
    allowed = isAllowed()
    if !allowed {
      forget()
    }
  }

  private func forget() {
    usage = DailyUsage()
    hasUnsavedCounts = false
    try? FileManager.default.removeItem(at: fileURL)
    Task { [outbox] in await outbox.discardAll() }
  }

  func sendFinishedDays() async {
    guard allowed else {
      await outbox.discardAll()
      return
    }
    let today = DailyUsage.day(of: now())
    var shared = [UUID: Bool]()
    for spaceID in usage.spaceIDs(before: today) {
      shared[spaceID] = await isShared(spaceID)
    }
    let events = usage.takeEvents(before: today, deviceID: deviceID()) { shared[$0] ?? false }
    if !events.isEmpty {
      await outbox.send(events)
      hasUnsavedCounts = true
      save()
    } else {
      await outbox.flush()
    }
  }

  private func isShared(_ spaceID: UUID) async -> Bool {
    guard let spaceAccess else { return false }
    switch await spaceAccess.access(spaceID) {
    case .owner, .editor, .viewer: return true
    case .personal, .unavailable, .setupIncomplete: return false
    }
  }

  func save() {
    guard hasUnsavedCounts else { return }
    hasUnsavedCounts = false
    if usage.isEmpty {
      try? FileManager.default.removeItem(at: fileURL)
      return
    }
    guard let data = try? JSONEncoder().encode(usage) else { return }
    try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: fileURL, options: .atomic)
  }

  var counts: DailyUsage {
    usage
  }
}

extension DailyUsage.DeviceRules {
  fileprivate init(_ targets: RuleDeviceTargets, deletedSimulators: Set<TrafficClientID>) {
    let unset = targets.devices.values.count { $0.isSubset(of: deletedSimulators) }
    self.init(count: targets.devices.count, unset: unset)
  }
}

extension TrafficClientID {
  fileprivate var simulatorID: String? {
    if case let .simulator(udid) = self {
      return udid
    }
    return nil
  }
}

extension InstalledSimulators {
  @concurrent
  fileprivate static func onThisMac() async -> Self {
    read()
  }
}

extension AppliedRule.Kind {
  fileprivate var usageKind: DailyUsage.RuleKind {
    switch self {
    case .mapLocal: .mapLocal
    case .rewrite: .rewrite
    case .breakpoint: .breakpoint
    }
  }
}
