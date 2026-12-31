import Foundation
import Synchronization
import Testing
@testable import LensTelemetry

struct TelemetryRedactionTests {
  @Test
  func `a crash message loses every URL, host, address and token from traffic`() {
    let message = """
      Unexpected response from https://api.example.com/v1/users?token=abc for api.internal.corp:8443 \
      at 192.168.0.12:9090 by jane@example.com with eyJhbGciOi.eyJzdWIiOi.c2lnbmF0dXJl
      """
    let scrubbed = TelemetryRedaction.scrub(message)

    #expect(!scrubbed.contains("example.com"))
    #expect(!scrubbed.contains("token=abc"))
    #expect(!scrubbed.contains("internal.corp"))
    #expect(!scrubbed.contains("192.168"))
    #expect(!scrubbed.contains("jane"))
    #expect(!scrubbed.contains("eyJ"))
    #expect(scrubbed.hasPrefix("Unexpected response from <url> for <host> at <ip> by <email> with <token>"))
  }

  @Test
  func `a host with any top-level domain is removed, a file name isn't`() {
    let message = "Lost api.client.fr:8443 and pay.shop.ca while reading main.swift and rules.json"
    #expect(TelemetryRedaction.scrub(message) == "Lost <host> and <host> while reading main.swift and rules.json")
  }

  @Test
  func `a path into a home folder loses the user name`() {
    #expect(
      TelemetryRedaction.scrubUserPath("/Users/jane/Applications/Lens.app/Contents/MacOS/Lens")
        == "/Users/<user>/Applications/Lens.app/Contents/MacOS/Lens"
    )
    #expect(TelemetryRedaction
      .scrubUserPath("/Applications/Lens.app/Contents/MacOS/Lens") == "/Applications/Lens.app/Contents/MacOS/Lens")
  }

  @Test
  func `Swift type and file names stay readable`() {
    let message = "Fatal error in ProxyEngine.TrafficStore at TrafficStore.swift:120: index out of range"
    #expect(TelemetryRedaction.scrub(message) == message)
  }
}

struct TelemetryKeysTests {
  @Test
  func `a build without the release keys sends nothing`() {
    let keys = TelemetryKeys(info: [
      "LensSentryDSN": "",
      "LensAmplitudeAPIKey": "$(LENS_AMPLITUDE_API_KEY)",
    ])
    #expect(keys.sentryDSN == nil)
    #expect(keys.amplitudeAPIKey == nil)
  }

  @Test
  func `the release archive's keys are read`() {
    let keys = TelemetryKeys(info: [
      "LensSentryDSN": "https://public@o1.ingest.sentry.io/2",
      "LensAmplitudeAPIKey": " abc123 ",
    ])
    #expect(keys.sentryDSN == "https://public@o1.ingest.sentry.io/2")
    #expect(keys.amplitudeAPIKey == "abc123")
  }
}

struct DailyUsageTests {
  private let space: UUID = .init(uuidString: "11111111-1111-1111-1111-111111111111")!

  @Test
  func `versions split daily usage and deduplication`() throws {
    let day = "2026-12-01"
    var usage = DailyUsage()
    for version in ["1.11.0", "1.12.0", "1.12.0"] {
      usage.recordCapture(day: day, spaceID: space, appVersion: version)
      usage.recordRule(.rewrite, byAgent: false, day: day, spaceID: space, appVersion: version)
      usage.recordCall(tool: "list_transactions", client: nil, failed: false, day: day, spaceID: space, appVersion: version)
    }
    var copy = try JSONDecoder().decode(DailyUsage.self, from: JSONEncoder().encode(usage))
    let events = usage.takeEvents(before: "2026-12-02", deviceID: "device") { _ in false }
    let retried = copy.takeEvents(before: "2026-12-02", deviceID: "device") { _ in false }
    #expect(events.count == 4)
    #expect(Set(events.map(\.insertID)).count == 4)
    #expect(Set(events.map(\.insertID)) == Set(retried.map(\.insertID)))
    for event in events {
      let count = event.appVersion == "1.11.0" ? 1 : 2
      #expect(["1.11.0", "1.12.0"].contains(event.appVersion ?? ""))
      if event.name == "daily_usage" {
        #expect(event.properties["captured"] == .int(count))
        #expect(event.properties["rewrite_applied"] == .int(count))
      } else {
        #expect(event.properties["calls"] == .int(count))
      }
    }
  }

  @Test
  func `legacy counters keep old deduplication ID`() throws {
    let day = "2026-12-01"
    var usage = DailyUsage()
    usage.recordCapture(day: day, spaceID: nil, appVersion: "1.11.0")
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let legacy = try String(decoding: encoder.encode(usage), as: UTF8.self)
      .replacingOccurrences(of: #""appVersion":"1.11.0","#, with: "")
    var restored = try JSONDecoder().decode(DailyUsage.self, from: Data(legacy.utf8))
    let events = restored.takeEvents(before: "2026-12-02", deviceID: "device") { _ in false }
    #expect(events.only?.appVersion == "unknown")
    #expect(events.only?.insertID == AnalyticsEvent.insertID("device", "daily_usage", day, "-"))
  }

  @Test
  func `a finished day becomes one event per Space with its counts`() throws {
    var usage = DailyUsage()
    usage.recordCapture(day: "2026-12-01", spaceID: space)
    usage.recordCapture(day: "2026-12-01", spaceID: space)
    usage.recordRule(.mapLocal, byAgent: false, day: "2026-12-01", spaceID: space)
    usage.recordRule(.rewrite, byAgent: true, day: "2026-12-01", spaceID: space)
    usage.recordRule(.breakpoint, byAgent: false, day: "2026-12-02", spaceID: space)

    let events = usage.takeEvents(before: "2026-12-02", deviceID: "device") { _ in true }

    let event = try #require(events.only)
    #expect(event.name == "daily_usage")
    #expect(event.properties == [
      "captured": .int(2),
      "map_local_applied": .int(1),
      "rewrite_applied": .int(1),
      "breakpoint_applied": .int(0),
      "agent_rule_applied": .int(1),
      "space_id": .string(space.uuidString),
      "space_shared": .bool(true),
    ])
    #expect(DailyUsage.day(of: event.time) == "2026-12-01")
    #expect(usage.spaceIDs(before: "2026-12-03") == [space])
    #expect(usage.takeEvents(before: "2026-12-02", deviceID: "device") { _ in true }.isEmpty)
  }

  @Test
  func `a day sent twice has the same insert id, so Amplitude counts it once`() {
    var first = DailyUsage()
    first.recordCapture(day: "2026-12-01", spaceID: space)
    var second = first
    let a = first.takeEvents(before: "2026-12-02", deviceID: "device") { _ in false }
    let b = second.takeEvents(before: "2026-12-02", deviceID: "device") { _ in false }
    #expect(a.map(\.insertID) == b.map(\.insertID))
  }

  @Test
  func `tool calls are counted per known client and tool, never by free text`() throws {
    var usage = DailyUsage()
    usage.recordCall(tool: "list_transactions", client: "claude-code", failed: false, day: "2026-12-01", spaceID: space)
    usage.recordCall(tool: "list_transactions", client: "claude-code", failed: true, day: "2026-12-01", spaceID: space)
    usage.recordCall(tool: "steal_secrets", client: "My Secret Agent v2", failed: false, day: "2026-12-01", spaceID: nil)

    let events = usage.takeEvents(before: "2026-12-02", deviceID: "device") { _ in false }

    #expect(events.count == 2)
    let known = try #require(events.first { $0.properties["tool"] == .string("list_transactions") })
    #expect(known.name == "daily_mcp_usage")
    #expect(known.properties["client"] == .string("claude-code"))
    #expect(known.properties["calls"] == .int(2))
    #expect(known.properties["errors"] == .int(1))
    let unknown = try #require(events.first { $0.properties["tool"] == .string("unknown") })
    #expect(unknown.properties["client"] == .string("other"))
    #expect(unknown.properties["space_id"] == nil)
  }

  @Test
  func `client names fall into the clients Lens knows`() {
    #expect(DailyUsage.clientBucket("claude-code") == "claude-code")
    #expect(DailyUsage.clientBucket("claude-ai") == "claude-desktop")
    #expect(DailyUsage.clientBucket("codex-mcp-client") == "codex")
    #expect(DailyUsage.clientBucket("cursor-vscode") == "cursor")
    #expect(DailyUsage.clientBucket("lens-cli") == "lens-cli")
    #expect(DailyUsage.clientBucket(nil) == "other")
  }

  @Test
  func `counts survive being written and read back`() throws {
    var usage = DailyUsage()
    usage.recordCapture(day: "2026-12-01", spaceID: space)
    usage.recordCall(tool: "get_status", client: "codex", failed: false, day: "2026-12-01", spaceID: space)
    let data = try JSONEncoder().encode(usage)
    #expect(try JSONDecoder().decode(DailyUsage.self, from: data) == usage)
  }
}

struct AnalyticsOutboxTests {
  private let context: AnalyticsContext = .init(appVersion: "1.5.0", osVersion: "26.1.0", architecture: "arm64")

  private func temporaryFile() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString).json")
  }

  @Test
  func `an upload carries the event and Lens's version, but no address`() async throws {
    let requests = Mutex<[URLRequest]>([])
    let outbox = AnalyticsOutbox(
      fileURL: temporaryFile(),
      apiKey: "key",
      context: context,
      isAllowed: { true },
      deviceID: { "device" },
      transport: { request in
        requests.withLock { $0.append(request) }
        return 200
      },
    )
    await outbox.send([AnalyticsEvent(
      name: "app_launched",
      time: Date(timeIntervalSince1970: 1),
      insertID: "id",
      appVersion: context.appVersion,
    )])

    let request = try #require(requests.withLock { $0.first })
    #expect(request.url == AmplitudeBatch.endpoint)
    let body = try #require(request.httpBody)
    let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(json["api_key"] as? String == "key")
    let event = try #require((json["events"] as? [[String: Any]])?.first)
    #expect(event["device_id"] as? String == "device")
    #expect(event["event_type"] as? String == "app_launched")
    #expect(event["time"] as? Int == 1000)
    #expect(event["insert_id"] as? String == "id")
    #expect(event["app_version"] as? String == "1.5.0")
    #expect(event["os_version"] as? String == "26.1.0")
    #expect(event["ip"] == nil)
    #expect((event["event_properties"] as? [String: Any])?["arch"] as? String == "arm64")
    #expect(await outbox.pendingEvents.isEmpty)
  }

  @Test
  func `outbox preserves versions across upgrades`() async throws {
    let file = temporaryFile()
    defer { try? FileManager.default.removeItem(at: file) }
    let legacy = #"{"name":"app_launched","time":1,"properties":{},"insertID":"abc"}"#
    let event = try JSONDecoder().decode(AnalyticsEvent.self, from: Data(legacy.utf8))
    let first = AnalyticsOutbox(
      fileURL: file,
      apiKey: "key",
      context: context,
      isAllowed: { true },
      deviceID: { "device" },
      transport: { _ in 503 },
    )
    await first.send([event, AnalyticsEvent(name: "app_launched", time: .now, appVersion: "1.11.0")])
    let bodies = Mutex<[Data]>([])
    let next = AnalyticsOutbox(
      fileURL: file,
      apiKey: "key",
      context: AnalyticsContext(appVersion: "1.12.0", osVersion: "26", architecture: "arm64"),
      isAllowed: { true },
      deviceID: { "device" },
      transport: { request in
        bodies.withLock { $0.append(request.httpBody ?? Data()) }
        return 200
      },
    )
    await next.flush()
    let data = try #require(bodies.withLock { $0.first })
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let events = try #require(json["events"] as? [[String: Any]])
    #expect(events.compactMap { $0["app_version"] as? String } == ["unknown", "1.11.0"])
    #expect(events.compactMap { ($0["event_properties"] as? [String: Any])?["event_app_version"] as? String }
      == ["unknown", "1.11.0"])
  }

  @Test
  func `events wait in the file while Amplitude can't be reached`() async {
    let file = temporaryFile()
    defer { try? FileManager.default.removeItem(at: file) }
    let outbox = AnalyticsOutbox(
      fileURL: file,
      apiKey: "key",
      context: context,
      isAllowed: { true },
      deviceID: { "device" },
      transport: { _ in 503 },
    )
    await outbox.send([AnalyticsEvent(name: "app_launched", time: .now)])
    #expect(await outbox.pendingEvents.count == 1)

    let reopened = AnalyticsOutbox(
      fileURL: file,
      apiKey: "key",
      context: context,
      isAllowed: { true },
      deviceID: { "device" },
      transport: { _ in 200 },
    )
    #expect(await reopened.pendingEvents.count == 1)
    await reopened.flush()
    #expect(await reopened.pendingEvents.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: file.path))
  }

  @Test
  func `nothing is queued or sent while analytics is off`() async {
    let sent = Mutex(0)
    let outbox = AnalyticsOutbox(
      fileURL: temporaryFile(),
      apiKey: "key",
      context: context,
      isAllowed: { false },
      deviceID: { "device" },
      transport: { _ in
        sent.withLock { $0 += 1 }
        return 200
      },
    )
    await outbox.send([AnalyticsEvent(name: "app_launched", time: .now)])
    #expect(await outbox.pendingEvents.isEmpty)
    #expect(sent.withLock { $0 } == 0)
  }

  @Test
  func `the direct session goes around the system proxy`() throws {
    let proxies = try #require(TelemetryNetwork.directSession.configuration.connectionProxyDictionary)
    #expect(proxies[kCFNetworkProxiesHTTPEnable as String] as? Bool == false)
    #expect(proxies[kCFNetworkProxiesHTTPSEnable as String] as? Bool == false)
  }
}

extension Collection {
  fileprivate var only: Element? {
    count == 1 ? first : nil
  }
}

struct FeedbackTests {
  private let context: AnalyticsContext = .init(appVersion: "1.5.0", osVersion: "26.1.0", architecture: "arm64")

  @Test
  func `a message carries the person's words and the versions, nothing else`() throws {
    let message = FeedbackMessage(kind: .idea, text: "  Group rules by host  ", email: " ", context: context)
    #expect(message.isSendable)
    let json = try #require(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(message)) as? [String: Any]
    )
    #expect(Set(json.keys) == ["kind", "text", "appVersion", "osVersion", "arch"])
    #expect(json["text"] as? String == "Group rules by host")
    #expect(json["kind"] as? String == "idea")
  }

  @Test
  func `the length limit counts what the relay counts`() {
    let emoji = String(repeating: "😀", count: 2100)
    #expect(emoji.count <= FeedbackMessage.maxLength)
    #expect(!FeedbackMessage(kind: .idea, text: emoji, email: nil, context: context).isSendable)
  }

  @Test
  func `an empty message or an odd reply address can't be sent`() {
    #expect(!FeedbackMessage(kind: .bug, text: "   ", email: nil, context: context).isSendable)
    #expect(!FeedbackMessage(kind: .bug, text: "Crash", email: "not an address", context: context).isSendable)
    #expect(FeedbackMessage(kind: .bug, text: "Crash", email: "dev@example.com", context: context).isSendable)
  }

  @Test(arguments: [
    (200, nil),
    (400, FeedbackRelay.Failure.rejected),
    (429, .tooMany),
    (502, .unavailable),
  ])
  func `the relay's answer becomes a reason the window can show`(
    status: Int,
    failure: FeedbackRelay.Failure?,
  ) async {
    let relay = FeedbackRelay { request in
      #expect(request.url == FeedbackRelay.endpoint)
      #expect(request.httpMethod == "POST")
      return status
    }
    let message = FeedbackMessage(kind: .question, text: "How?", email: nil, context: context)
    do {
      try await relay.send(message)
      #expect(failure == nil)
    } catch {
      #expect(error == failure)
    }
  }
}
