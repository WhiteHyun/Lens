import Foundation
import LensMCPProtocol

public struct DailyUsage: Codable, Equatable, Sendable {
  public enum RuleKind: String, Codable, Sendable {
    case mapLocal
    case rewrite
    case breakpoint
  }

  struct SpaceDay: Hashable, Codable {
    var day: String
    var spaceID: UUID?
    var appVersion: String?
  }

  struct SpaceCounts: Equatable, Codable {
    var captured = 0
    var mapLocalApplied = 0
    var rewriteApplied = 0
    var breakpointApplied = 0
    var agentRuleApplied = 0
    var devices: DeviceCounts?
  }

  struct DeviceCounts: Equatable, Codable {
    var simulators: Set<String> = []
    var rules = 0
    var unsetRules = 0
    var applied = 0
    var captured = 0
    var unknownSender = 0
  }

  public struct DeviceRules: Equatable, Sendable {
    public var count: Int
    public var unset: Int

    public init(count: Int = 0, unset: Int = 0) {
      self.count = count
      self.unset = unset
    }
  }

  struct ToolDay: Hashable, Codable {
    var day: String
    var spaceID: UUID?
    var appVersion: String?
    var client: String
    var tool: String
  }

  struct ToolCounts: Equatable, Codable {
    var calls = 0
    var errors = 0
  }

  private(set) var spaces: [SpaceDay: SpaceCounts] = [:]
  private(set) var tools: [ToolDay: ToolCounts] = [:]

  public init() {
  }

  public var isEmpty: Bool {
    spaces.isEmpty && tools.isEmpty
  }

  public mutating func recordCapture(day: String, spaceID: UUID?, appVersion: String = AnalyticsContext.runningVersion) {
    spaces[SpaceDay(day: day, spaceID: spaceID, appVersion: appVersion), default: SpaceCounts()].captured += 1
  }

  public mutating func recordSender(
    simulator: String?,
    isUnknown: Bool,
    rules: DeviceRules,
    day: String,
    spaceID: UUID?,
    appVersion: String = AnalyticsContext.runningVersion,
  ) {
    guard simulator != nil || rules.count > 0 else { return }
    recordDevices(SpaceDay(day: day, spaceID: spaceID, appVersion: appVersion)) { devices in
      if let simulator {
        devices.simulators.insert(simulator)
      }
      guard rules.count > 0 else { return }
      devices.rules = max(devices.rules, rules.count)
      devices.unsetRules = max(devices.unsetRules, rules.unset)
      devices.captured += 1
      devices.unknownSender += isUnknown ? 1 : 0
    }
  }

  private mutating func recordDevices(_ key: SpaceDay, _ change: (inout DeviceCounts) -> Void) {
    var devices = spaces[key]?.devices ?? DeviceCounts()
    change(&devices)
    spaces[key, default: SpaceCounts()].devices = devices
  }

  public mutating func recordRule(
    _ kind: RuleKind,
    byAgent: Bool,
    forDevices: Bool = false,
    day: String,
    spaceID: UUID?,
    appVersion: String = AnalyticsContext.runningVersion,
  ) {
    let key = SpaceDay(day: day, spaceID: spaceID, appVersion: appVersion)
    switch kind {
    case .mapLocal: spaces[key, default: SpaceCounts()].mapLocalApplied += 1
    case .rewrite: spaces[key, default: SpaceCounts()].rewriteApplied += 1
    case .breakpoint: spaces[key, default: SpaceCounts()].breakpointApplied += 1
    }
    if byAgent {
      spaces[key, default: SpaceCounts()].agentRuleApplied += 1
    }
    if forDevices {
      recordDevices(key) { $0.applied += 1 }
    }
  }

  public mutating func recordCall(
    tool: String,
    client: String?,
    failed: Bool,
    day: String,
    spaceID: UUID?,
    appVersion: String = AnalyticsContext.runningVersion,
  ) {
    let key = ToolDay(
      day: day,
      spaceID: spaceID,
      appVersion: appVersion,
      client: Self.clientBucket(client),
      tool: Self.toolBucket(tool),
    )
    tools[key, default: ToolCounts()].calls += 1
    if failed {
      tools[key, default: ToolCounts()].errors += 1
    }
  }

  public func spaceIDs(before today: String) -> Set<UUID> {
    Set(spaces.keys.filter { $0.day < today }.compactMap(\.spaceID))
  }

  public mutating func takeEvents(
    before today: String,
    deviceID: String,
    isShared: (UUID) -> Bool,
  ) -> [AnalyticsEvent] {
    var events = [AnalyticsEvent]()
    for (key, counts) in spaces where key.day < today {
      var properties: [String: AnalyticsValue] = [
        "captured": .int(counts.captured),
        "map_local_applied": .int(counts.mapLocalApplied),
        "rewrite_applied": .int(counts.rewriteApplied),
        "breakpoint_applied": .int(counts.breakpointApplied),
        "agent_rule_applied": .int(counts.agentRuleApplied),
      ]
      if let devices = counts.devices {
        properties["simulators"] = .int(devices.simulators.count)
        properties["device_rules"] = .int(devices.rules)
        properties["device_rules_unset"] = .int(devices.unsetRules)
        properties["device_rule_applied"] = .int(devices.applied)
        properties["device_rule_captured"] = .int(devices.captured)
        properties["device_rule_unknown_sender"] = .int(devices.unknownSender)
      }
      if let spaceID = key.spaceID {
        properties["space_id"] = .string(spaceID.uuidString)
        properties["space_shared"] = .bool(isShared(spaceID))
      }
      events.append(AnalyticsEvent(
        name: "daily_usage",
        time: Self.noon(of: key.day),
        properties: properties,
        insertID: AnalyticsEvent.insertID(
          deviceID,
          "daily_usage",
          key.day,
          key.spaceID?.uuidString ?? "-",
          version: key.appVersion,
        ),
        appVersion: key.appVersion ?? "unknown",
      ))
    }
    for (key, counts) in tools where key.day < today {
      var properties: [String: AnalyticsValue] = [
        "client": .string(key.client),
        "tool": .string(key.tool),
        "calls": .int(counts.calls),
        "errors": .int(counts.errors),
      ]
      if let spaceID = key.spaceID {
        properties["space_id"] = .string(spaceID.uuidString)
      }
      events.append(AnalyticsEvent(
        name: "daily_mcp_usage",
        time: Self.noon(of: key.day),
        properties: properties,
        insertID: AnalyticsEvent.insertID(
          deviceID,
          "daily_mcp_usage",
          key.day,
          key.spaceID?.uuidString ?? "-",
          key.client,
          key.tool,
          version: key.appVersion,
        ),
        appVersion: key.appVersion ?? "unknown",
      ))
    }
    spaces = spaces.filter { $0.key.day >= today }
    tools = tools.filter { $0.key.day >= today }
    return events.sorted { ($0.time, $0.name, $0.insertID) < ($1.time, $1.name, $1.insertID) }
  }

  public static func day(of date: Date, calendar: Calendar = .current) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }

  static func noon(of day: String, calendar: Calendar = .current) -> Date {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return .now }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .now
  }

  public static func clientBucket(_ name: String?) -> String {
    guard let name = name?.lowercased(), !name.isEmpty else { return "other" }
    if name == ClientIdentity.lensCLIName {
      return "lens-cli"
    }
    if name.contains("claude-code") || name == "claude code" {
      return "claude-code"
    }
    if name.contains("claude") {
      return "claude-desktop"
    }
    if name.contains("codex") {
      return "codex"
    }
    if name.contains("cursor") {
      return "cursor"
    }
    if name.contains("vscode") || name.contains("visual studio code") || name.contains("copilot") {
      return "vscode"
    }
    if name.contains("gemini") {
      return "gemini"
    }
    return "other"
  }

  public static func toolBucket(_ tool: String) -> String {
    knownTools.contains(tool) ? tool : "unknown"
  }

  static let knownTools: Set<String> = Set(
    (LensToolCatalog.tools + LensToolCatalog.controlTools).map(\.name)
  )
}
