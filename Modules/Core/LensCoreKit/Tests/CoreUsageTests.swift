import Foundation
import LensMCPProtocol
import LensTelemetry
import ProxyEngine
import Synchronization
import Testing
@testable import LensCoreKit

@MainActor
struct CoreUsageTests {
  private let space: UUID = .init()
  private let agentRule: UUID = .init()

  private func file() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("usage-\(UUID().uuidString).json")
  }

  final class Uploads: Sendable {
    let bodies: Mutex<[Data]> = .init([])

    func transport() -> AnalyticsOutbox.Transport {
      { [self] request in
        bodies.withLock { $0.append(request.httpBody ?? Data()) }
        return 200
      }
    }

    var events: [[String: Any]] {
      bodies.withLock { $0 }.flatMap { body in
        let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        return json?["events"] as? [[String: Any]] ?? []
      }
    }

    var names: [String] {
      events.compactMap { $0["event_type"] as? String }
    }

    func properties(of name: String) -> [String: Any]? {
      events.first { $0["event_type"] as? String == name }?["event_properties"] as? [String: Any]
    }
  }

  private func makeUsage(
    uploads: Uploads,
    now: @escaping () -> Date,
    allowed: @escaping () -> Bool = { true },
    fileURL: URL? = nil,
  ) -> CoreUsage {
    let outbox = AnalyticsOutbox(
      fileURL: file(),
      apiKey: "key",
      context: AnalyticsContext(appVersion: "1", osVersion: "26", architecture: "arm64"),
      isAllowed: { true },
      deviceID: { "device" },
      transport: uploads.transport(),
    )
    let usage = CoreUsage(
      outbox: outbox,
      fileURL: fileURL ?? file(),
      now: now,
      isAllowed: allowed,
      deviceID: { "device" },
    )
    usage.activeSpaceID = { [space] in space }
    usage.isAgentRule = { [agentRule] in $0 == agentRule }
    return usage
  }

  @Test
  func `a day's captures, rule hits and tool calls are sent once the day is over`() async throws {
    let uploads = Uploads()
    let clock = Mutex(Date(timeIntervalSince1970: 1_796_000_000))
    let usage = makeUsage(uploads: uploads, now: { clock.withLock { $0 } })

    usage.record(.captured(from: .thisMac, foundSender: true))
    usage.record(.captured(from: .thisMac, foundSender: true))
    usage.record(.ruleApplied(AppliedRule(ruleID: agentRule, ruleName: "x", kind: .mapLocal, phase: .response)))
    usage.record(.ruleApplied(AppliedRule(ruleID: UUID(), ruleName: "y", kind: .breakpoint, phase: .request)))
    usage.recordCall(tool: "create_rule", client: ClientIdentity(name: "claude-code", version: "2"), failed: false)

    await usage.sendFinishedDays()
    #expect(uploads.names.isEmpty)

    clock.withLock { $0 = $0.addingTimeInterval(86400) }
    await usage.sendFinishedDays()

    #expect(Set(uploads.names) == ["daily_usage", "daily_mcp_usage"])
    let daily = try #require(uploads.properties(of: "daily_usage"))
    #expect(daily["captured"] as? Int == 2)
    #expect(daily["map_local_applied"] as? Int == 1)
    #expect(daily["breakpoint_applied"] as? Int == 1)
    #expect(daily["agent_rule_applied"] as? Int == 1)
    #expect(daily["space_id"] as? String == space.uuidString)
    let calls = try #require(uploads.properties(of: "daily_mcp_usage"))
    #expect(calls["client"] as? String == "claude-code")
    #expect(calls["tool"] as? String == "create_rule")
    #expect(usage.counts.isEmpty)
  }

  @Test
  func `a day says how rules for some devices did, and names no device`() async throws {
    let uploads = Uploads()
    let clock = Mutex(Date(timeIntervalSince1970: 1_796_000_000))
    let usage = makeUsage(uploads: uploads, now: { clock.withLock { $0 } })
    let forPro = UUID()
    let pro = TrafficClientID.simulator("5F1C1A5E-0000-4000-8000-000000000001")
    let air = TrafficClientID.simulator("5F1C1A5E-0000-4000-8000-000000000002")

    usage.record(.captured(from: pro, foundSender: true))
    usage.record(.captured(from: .thisMac, foundSender: false))
    usage.deviceTargets = { RuleDeviceTargets([forPro: [pro], UUID(): []]) }
    usage.record(.captured(from: pro, foundSender: true))
    usage.record(.captured(from: air, foundSender: true))
    usage.record(.captured(from: .thisMac, foundSender: true))
    usage.record(.captured(from: .thisMac, foundSender: false))
    usage.record(.captured(from: .device("192.168.0.24"), foundSender: false))
    usage.record(.ruleApplied(AppliedRule(ruleID: forPro, ruleName: "x", kind: .mapLocal, phase: .response)))
    usage.record(.ruleApplied(AppliedRule(ruleID: UUID(), ruleName: "y", kind: .mapLocal, phase: .response)))
    clock.withLock { $0 = $0.addingTimeInterval(86400) }
    await usage.sendFinishedDays()

    let daily = try #require(uploads.properties(of: "daily_usage"))
    #expect(daily["simulators"] as? Int == 2)
    #expect(daily["device_rules"] as? Int == 2)
    #expect(daily["device_rules_unset"] as? Int == 1)
    #expect(daily["device_rule_applied"] as? Int == 1)
    #expect(daily["device_rule_captured"] as? Int == 5)
    #expect(daily["device_rule_unknown_sender"] as? Int == 1)
    #expect(daily["captured"] as? Int == 7)
    let sent = uploads.bodies.withLock { $0 }.map { String(decoding: $0, as: UTF8.self) }.joined()
    #expect(!sent.contains("5F1C1A5E") && !sent.contains("192.168.0.24"))
  }

  @Test
  func `a day without simulators or such rules says nothing of devices`() async throws {
    let uploads = Uploads()
    let clock = Mutex(Date(timeIntervalSince1970: 1_796_000_000))
    let usage = makeUsage(uploads: uploads, now: { clock.withLock { $0 } })

    usage.record(.captured(from: .thisMac, foundSender: false))
    clock.withLock { $0 = $0.addingTimeInterval(86400) }
    await usage.sendFinishedDays()

    let daily = try #require(uploads.properties(of: "daily_usage"))
    #expect(daily["simulators"] == nil && daily["device_rules"] == nil)
  }

  @Test
  func `a rule whose simulators were all deleted counts as one to choose again`() async throws {
    let uploads = Uploads()
    let clock = Mutex(Date(timeIntervalSince1970: 1_796_000_000))
    let kept = TrafficSimulator(udid: "5F1C1A5E-0000-4000-8000-000000000001", name: "iPhone 17 Pro")
    let copy = TrafficSimulator(udid: "5F1C1A5E-0000-4000-8000-000000000002", name: "Clone 1 of iPhone 17 Pro")
    let installed = InstalledSimulators(shutdown: [kept], unlisted: [copy])
    let usage = makeUsage(uploads: uploads, now: { clock.withLock { $0 } })
    usage.readSimulators = { installed }
    let deleted = TrafficClientID.simulator("5F1C1A5E-0000-4000-8000-000000000003")
    let targets: [UUID: Set<TrafficClientID>] = [
      UUID(): [deleted],
      UUID(): [deleted, .simulator(kept.udid)],
      UUID(): [.simulator(copy.udid)],
      UUID(): [.device("192.168.0.24")],
    ]
    usage.deviceTargets = { RuleDeviceTargets(targets) }
    func unset() async throws -> Int? {
      usage.record(.captured(from: .thisMac, foundSender: true))
      clock.withLock { $0 = $0.addingTimeInterval(86400) }
      uploads.bodies.withLock { $0 = [] }
      await usage.sendFinishedDays()
      return try #require(uploads.properties(of: "daily_usage"))["device_rules_unset"] as? Int
    }

    #expect(try await unset() == 0)
    await usage.updateDeletedSimulators()
    #expect(try await unset() == 1)
    let new = TrafficClientID.simulator("5F1C1A5E-0000-4000-8000-000000000004")
    usage.deviceTargets = { RuleDeviceTargets(targets.merging([UUID(): [new]]) { $1 }) }
    #expect(try await unset() == 1)
  }

  @Test
  func `only the rules that are on count as rules for some devices`() {
    let coordinator = ProxyCoordinator()
    defer { ClientProcessResolver.shared.answersEveryLookup = false }
    let on = BreakpointRule(name: "On")
    var off = MapLocalRule(name: "Off")
    off.isEnabled = false
    let inOffFolder = RewriteRule(name: "In a folder that is off")
    coordinator.breakpointEngine.rules = [on]
    coordinator.mapLocalEngine.rules = [off]
    coordinator.rewriteEngine.rules = [inOffFolder]
    coordinator.rewriteEngine.inactiveRuleIDs = [inOffFolder.id]
    let phone: Set<TrafficClientID> = [.device("192.168.0.24")]
    coordinator.mapLocalEngine.deviceTargets = RuleDeviceTargets([on.id: phone, off.id: phone, inOffFolder.id: phone])

    #expect(coordinator.activeDeviceTargets == RuleDeviceTargets([on.id: phone]))
  }

  @Test
  func `turning analytics off forgets the counts and stops counting`() {
    let uploads = Uploads()
    let allowed = Mutex(true)
    let fileURL = file()
    let usage = makeUsage(uploads: uploads, now: Date.init, allowed: { allowed.withLock { $0 } }, fileURL: fileURL)
    usage.record(.captured(from: .thisMac, foundSender: true))
    usage.save()
    #expect(FileManager.default.fileExists(atPath: fileURL.path))

    allowed.withLock { $0 = false }
    usage.settingsChanged()
    usage.record(.captured(from: .thisMac, foundSender: true))

    #expect(usage.counts.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: fileURL.path))
  }

  @Test
  func `a core that starts with analytics off forgets what an earlier one kept`() {
    let uploads = Uploads()
    let fileURL = file()
    let earlier = makeUsage(uploads: uploads, now: Date.init, fileURL: fileURL)
    earlier.record(.captured(from: .thisMac, foundSender: true))
    earlier.stop()
    #expect(FileManager.default.fileExists(atPath: fileURL.path))

    let next = makeUsage(uploads: uploads, now: Date.init, allowed: { false }, fileURL: fileURL)

    #expect(next.counts.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: fileURL.path))
  }

  @Test
  func `counts kept on disk carry over to the next core`() {
    let uploads = Uploads()
    let fileURL = file()
    defer { try? FileManager.default.removeItem(at: fileURL) }
    let first = makeUsage(uploads: uploads, now: Date.init, fileURL: fileURL)
    first.record(.captured(from: .thisMac, foundSender: true))
    first.stop()

    let next = makeUsage(uploads: uploads, now: Date.init, fileURL: fileURL)
    #expect(next.counts == first.counts)
    #expect(!next.counts.isEmpty)
  }
}
