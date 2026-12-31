import AppKit
import Carbon.HIToolbox
import Foundation
import LensFoundation
import ProxyEngine
import RulesClient
import Testing
import TransactionDetailUI
@testable import TrafficFeature

@MainActor
struct TrafficToolsTests {
  @Test
  func `marker shortcut recognizes korean and latin keyboards`() {
    let matches = TrafficShortcutMonitor.isMarkerShortcut
    let key = UInt16(kVK_ANSI_M)
    #expect(matches([.control, .option], "ㅡ", key))
    #expect(matches([.control, .option], "m", key))
    #expect(matches([.control, .option, .capsLock], "M", key))
    #expect(!matches([.control, .option], "q", key))
    #expect(!matches([.control, .option], "ㅜ", UInt16(kVK_ANSI_N)))
    #expect(!matches([.command], "m", key))
    #expect(!matches([.control, .option, .shift], "m", key))
  }

  private func makeRow(_ n: Int, _ path: String = "/order", method: String = "POST") -> HttpTransaction {
    let start = Date(timeIntervalSince1970: Double(n))
    let row = HttpTransaction(
      sequenceNumber: n,
      startTime: start,
      method: method,
      url: URL(string: "https://api.example.test" + path)!,
      host: "api.example.test",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    row.completionTime = start.addingTimeInterval(0.5)
    return row
  }

  @Test
  func `switching pages releases rows but keeps analysis in the same Space`() throws {
    let tools = TrafficTools()
    let space = UUID()
    tools.activate(spaceID: space)
    let row = makeRow(1)
    let field = TrafficField(row: row, location: .init([.key("points")]))
    tools.add(field, asColumn: false)
    tools.add(field, asColumn: true)
    tools.update([row], capture: [row])
    tools.addMarker(startingAt: row)
    let marker = try #require(tools.markers.first?.id)
    tools.suspend()
    #expect(tools.rows.isEmpty && tools.recent.isEmpty)
    tools.activate(spaceID: space)
    tools.update([row], capture: [row])
    #expect(tools.segment(marker).map(\.id) == [row.id])
    #expect(tools.watches == [field] && tools.columns == [field])
    tools.activate(spaceID: UUID())
    #expect(tools.fields.isEmpty && tools.markers.isEmpty)
  }

  @Test
  func `marker boundaries use start order and visible rows`() throws {
    let tools = TrafficTools()
    let a = makeRow(1)
    let b = makeRow(2)
    let c = makeRow(3)
    let d = makeRow(4)
    tools.update([a], capture: [a])
    tools.addMarker()
    let first = try #require(tools.markers.first?.id)
    tools.rename(first, to: "Checkout")
    tools.update([b, a], capture: [a, b, c])
    tools.addMarker()
    let second = try #require(tools.markers.last?.id)
    b.completionTime = Date()
    tools.update([d, b, a], capture: [a, b, c, d])
    #expect(tools.segment(first).map(\.id) == [b.id])
    #expect(tools.segment(second).map(\.id) == [d.id])
    tools.update([c, b, a, d], capture: [a, b, c, d])
    #expect(tools.segment(first).map(\.id) == [b.id, c.id])
    tools.removeMarker(second)
    #expect(tools.segment(first).map(\.id) == [b.id, c.id, d.id])
    tools.update([], capture: [])
    #expect(tools.markers.isEmpty)
  }

  @Test
  func `dividers follow the first visible request in both directions and skip empty segments`() throws {
    let tools = TrafficTools()
    let rows = (1 ... 6).map { makeRow($0) }
    tools.update(rows, capture: rows)
    for index in [0, 2, 4] {
      tools.addMarker(startingAt: rows[index])
    }
    tools.addMarker()
    let waiting = try #require(tools.waitingMarker)
    tools.addMarker()
    #expect(tools.markers.count == 4)
    #expect(tools.waitingMarker?.id == waiting.id)
    let filtered = [rows[1], rows[4], rows[5]]
    for reverse in [false, true] {
      tools.update(reverse ? Array(filtered.reversed()) : filtered, capture: rows, newestFirst: reverse)
      #expect(tools.layout.entries == [
        rows[1].id: .init(index: 0, count: 1),
        rows[4].id: .init(index: 2, count: 2),
      ])
    }
    let next = makeRow(7)
    tools.update([next] + filtered.reversed(), capture: rows + [next], newestFirst: true)
    #expect(tools.waitingMarker == nil)
    #expect(tools.layout.entries[next.id] == .init(index: 3, count: 1))
    tools.update([rows[5], rows[0], rows[4]], capture: rows + [next], newestFirst: true)
    #expect(!tools.layout.isOrdered)
    #expect(tools.layout.entries.isEmpty)
    #expect(!TrafficSort(column: .status, ascending: true).supportsMarkers)
  }

  @Test
  func `only the row that starts a marker's group is higher, and only where the list shows the marker`() {
    let tools = TrafficTools()
    let rows = (1 ... 4).map { makeRow($0) }
    let newestFirst = TrafficSort(column: .time, ascending: false)
    tools.update(rows.reversed(), capture: rows, newestFirst: true)
    tools.addMarker(startingAt: rows[1])
    #expect(rows.map { tools.markerLineHeight(at: $0.id, in: newestFirst) } == [0, TrafficMarkerLine.height, 0, 0])
    #expect(tools.markerLineHeight(at: rows[1].id, in: TrafficSort(column: .status, ascending: true)) == 0)
    tools.focus(tools.markers.first?.id)
    #expect(tools.markerLineHeight(at: rows[1].id, in: newestFirst) == 0)
  }

  @Test
  func `inline edit cancellation and moves preserve requests and refuse occupied boundaries`() throws {
    let tools = TrafficTools()
    let rows = (1 ... 4).map { makeRow($0) }
    tools.update(rows, capture: rows)
    tools.addMarker(startingAt: rows[0], editName: true)
    tools.finishEditing(cancel: true)
    #expect(tools.markers.isEmpty)
    tools.addMarker(startingAt: rows[0])
    tools.addMarker(startingAt: rows[2])
    let id = try #require(tools.markers.first?.id)
    tools.addMarker(startingAt: rows[0], editName: true)
    tools.finishEditing(cancel: true)
    #expect(tools.markers.count == 2)
    let otherColor = try #require(tools.markers.last?.color)
    #expect(tools.markers.first?.color != otherColor)
    tools.setColor(otherColor, for: id)
    tools.rename(id, to: "First ", whileTyping: true)
    #expect(tools.markers.first?.name == "First ")
    tools.rename(id, to: "  First try  ")
    tools.rename(id, to: "  ")
    #expect(!tools.moveMarker(id, startingAt: rows[2]))
    #expect(!tools.moveMarker(id, startingAt: makeRow(2)))
    #expect(tools.moveMarker(id, startingAt: rows[3]))
    #expect(tools.markers.map(\.after) == [2, 3])
    #expect(tools.markers.last?.name == "First try")
    #expect(tools.markers.last?.color == otherColor)
    #expect(tools.markers.last?.time == rows[3].startTime)
    #expect(tools.segment(id).map(\.id) == [rows[3].id])
    tools.removeMarker(id)
    #expect(tools.rows.map(\.id) == rows.map(\.id))
    #expect(tools.layout.entries[rows[2].id]?.count == 2)
  }

  @Test
  func `isolating a segment preserves list order and survives navigation but not a new capture`() throws {
    let tools = TrafficTools()
    let rows = (1 ... 4).map { makeRow($0) }
    tools.update(Array(rows.reversed()), capture: rows, newestFirst: true)
    tools.addMarker(startingAt: rows[1])
    tools.addMarker(startingAt: rows[3])
    let id = try #require(tools.markers.first?.id)
    tools.focus(id)
    #expect(tools.listedRows.map(\.sequenceNumber) == [3, 2])
    tools.suspend()
    #expect(tools.listedRows.isEmpty)
    tools.update([rows[0]], capture: rows)
    #expect(tools.listedRows.isEmpty)
    tools.update(rows, capture: rows)
    #expect(tools.listedRows.map(\.sequenceNumber) == [2, 3])
    tools.removeMarker(id)
    #expect(tools.focusedMarkerID == nil && tools.listedRows.count == 4)
    tools.focus(tools.markers.first?.id)
    tools.update([], capture: [])
    #expect(tools.focusedMarkerID == nil && tools.layout.entries.isEmpty)
  }

  @Test
  func `watch uses completion order and exact route`() throws {
    let tools = TrafficTools()
    let a = makeRow(1)
    let b = makeRow(2, "/order?id=3")
    let c = makeRow(3)
    let other = makeRow(4, "/order", method: "GET")
    a.completionTime = Date()
    let field = TrafficField(row: a, location: .init([.key("points")]))
    tools.add(field, asColumn: false)
    tools.add(.init(row: b, location: field.location), asColumn: true)
    #expect(tools.fields.count == 1)
    tools.update([other, b, a, c], capture: [a, b, c, other])
    #expect(tools.recent[field.id]?.map(\.id) == [a.id, c.id])
    #expect(!field.matches(makeRow(5, "/orders")))
    other.method = "POST"
    other.url = try #require(URL(string: "https://api.example.test:9000/order"))
    #expect(!field.matches(other))
    tools.reset()
    #expect(tools.fields.isEmpty && tools.recent.isEmpty)
  }

  @Test
  func `fields distinguish missing null and boolean`() {
    let row = makeRow(1)
    let fields = ["x", "y", "z"].map { TrafficField(row: row, location: .init([.key("a.b"), .index(0), .key($0)])) }
    let json = TrafficJSON(Data(#"{"a.b":[{"x":true,"y":null}]}"#.utf8), headers: [("Content-Type", "application/json")])
    let values = json.readings(fields)
    #expect(values[fields[0].id] == "true")
    #expect(values[fields[1].id] == "null")
    #expect(values[fields[2].id] == nil)
  }

  @Test
  func `report has no headers credentials or raw fallback`() async throws {
    let row = makeRow(1, "/orders/123?secret=queryValue")
    row.requestHeaders = [("Authorization", "Bearer headerValue")]
    row.requestBody = Data("name=privateValue".utf8)
    row.responseBody = Data(#"{"code":"INVALID_CART","user":{"password":"privateValue"},"token":{"code":"SECRET"}}"#.utf8)
    row.responseHeaders = [("Content-Type", "application/json"), ("Set-Cookie", "sid=cookieValue")]
    let text = await TrafficReport.draft(row)
    #expect(text.contains("INVALID_CART"))
    #expect(text.contains("POST /orders/:id"))
    row.url = try #require(URL(string: "https://api.example.test/reset/privateValue/user%40example.test"))
    let path = await TrafficReport.draft(row)
    #expect(path.contains("POST /reset/:id/:id"))
    for value in ["privateValue", "headerValue", "queryValue", "cookieValue", "SECRET"] {
      #expect(!text.contains(value))
    }
  }

  @Test
  func `why rule is read only and preserves first answer`() {
    let first = MapLocalRule(name: "First", responseSource: .inlineBody, responseBody: "{}", matchLimit: 1)
    var snapshot = RulesSnapshot(mapLocal: [
      first,
      .init(name: "Second", responseSource: .inlineBody, responseBody: "{}"),
      .init(name: "Third", matchPattern: "api.example.test/login", responseSource: .inlineBody, responseBody: "{}"),
      .init(name: "Fourth", matchMethod: "GET", responseSource: .inlineBody, responseBody: "{}"),
    ])
    let checks = TrafficRuleCheck.evaluate(snapshot, url: "api.example.test/order", method: "POST", sentBy: .thisMac)
    #expect(checks.map(\.result) == [.matches, .preceded, .url, .method])
    snapshot.mapLocalMatchCounts[first.id] = MapLocalMatchCount(used: 1, limit: 1)
    let retry = TrafficRuleCheck.evaluate(snapshot, url: "api.example.test/order", method: "POST", sentBy: .thisMac)
    #expect(retry.map(\.result) == [.spent, .matches, .url, .method])
    #expect(snapshot.matchesLeft(for: first) == 0)
    snapshot.inactiveRuleIDs.insert(first.id)
    let folder = TrafficRuleCheck.evaluate(snapshot, url: "api.example.test/order", method: "POST", sentBy: .thisMac)
    #expect(folder.first?.result == .folder)
  }

  @Test
  func `why rule says when a rule is for another device`() {
    let pro = TrafficClientID.simulator("5E6B7D2A-0C7E-4C39-9B3E-0A5D3C1F2B4A")
    let rules = ["Pro", "Phone", "Chosen on another Mac", "Everyone"].map {
      MapLocalRule(name: $0, responseSource: .inlineBody, responseBody: "{}")
    }
    let devices: [[RuleDevice]?] = [
      [RuleDevice(simulator: TrafficSimulator(udid: "5E6B7D2A-0C7E-4C39-9B3E-0A5D3C1F2B4A", name: "iPhone 17 Pro"))],
      [RuleDevice(address: "192.168.0.12")],
      [],
      nil,
    ]
    let snapshot = RulesSnapshot(mapLocal: rules, tree: RuleTree(
      folders: [],
      rules: zip(rules, devices).enumerated().map { index, rule in
        .init(id: rule.0.id, kind: .mapLocal, sortOrder: index, devices: rule.1)
      },
    ))

    func results(sentBy sender: TrafficClientID) -> [TrafficRuleCheck.Result] {
      TrafficRuleCheck.evaluate(snapshot, url: "api.example.test/order", method: "POST", sentBy: sender).map(\.result)
    }

    #expect(results(sentBy: pro) == [.matches, .device, .chooseDevice, .preceded])
    #expect(results(sentBy: .thisMac) == [.device, .device, .chooseDevice, .matches])
  }

  @Test
  func `empty marker survives filtering and resets between captures`() throws {
    let tools = TrafficTools()
    tools.addMarker()
    let first = try #require(tools.markers.first)
    tools.update([], capture: [])
    let a = makeRow(1)
    let b = makeRow(2)
    tools.update([b, a], capture: [a, b])
    tools.addMarker(startingAt: b)
    #expect(tools.segment(first.id).map(\.id) == [a.id])
    tools.update([a], capture: [a])
    #expect(tools.markers.count == 2)
    let next = makeRow(1)
    tools.update([next], capture: [next])
    #expect(tools.markers.isEmpty)
    #expect(tools.highWater == 1)
  }

  @Test
  func `arrivals do not count old revealed or updated rows`() {
    let a = makeRow(1)
    let b = makeRow(2)
    let c = makeRow(3)
    a.statusCode = 500
    b.completionTime = nil
    let rows = [c, b, a]
    let first = TrafficArrivalSummary(rows: rows, after: 1)
    #expect(first.count == 2)
    #expect(first.errors == 0)
    b.statusCode = 403
    b.completionTime = Date()
    let second = TrafficArrivalSummary(rows: rows, after: 1)
    #expect(second.count == 2)
    #expect(second.errors == 1)
    #expect(second.firstError == b.id)
    #expect(TrafficArrivalSummary(rows: [a], after: 1).count == 0)
  }

  @Test
  func `incremental watch replaces evicted rows and includes late completions`() {
    let a = makeRow(1)
    let b = makeRow(2)
    let c = makeRow(3)
    let field = TrafficField(row: a, location: .init([.key("x")]))
    let tools = TrafficTools()
    tools.update([a], capture: [a])
    tools.add(field, asColumn: false)
    b.completionTime = nil
    tools.update([a, b, c], capture: [a, b, c], changedIDs: [b.id, c.id])
    #expect(tools.recent[field.id]?.map(\.id) == [c.id, a.id])
    b.completionTime = Date()
    tools.update([a, b, c], capture: [a, b, c], changedIDs: [b.id])
    #expect(tools.recent[field.id]?.map(\.id) == [b.id, c.id])
    tools.update([a, c], capture: [a, c], changedIDs: [b.id])
    #expect(tools.recent[field.id]?.map(\.id) == [c.id, a.id])
  }

  @Test
  func `readings ignore unfinished and oversized bodies`() async {
    let row = makeRow(1)
    let reading = TrafficReadings()
    let field = TrafficField(row: row, location: .init([.key("result")]))
    row.responseBody = Data(#"{"result":42}"#.utf8)
    row.responseHeaders = [("Content-Type", "application/json")]
    row.completionTime = nil
    #expect(await reading.fetch(row: row, fields: [field], loader: .none).isEmpty)
    row.completionTime = .now
    row.responseSize = TrafficJSON.limit + 1
    #expect(await reading.fetch(row: row, fields: [field], loader: .none).isEmpty)
    row.responseSize = row.responseBody?.count
    let values = await reading.fetch(row: row, fields: [field], loader: .none)
    #expect(values[field.id] == "42")
  }

  @Test
  func `values read from a request go with it once it is gone for good`() async {
    let row = makeRow(1)
    let other = makeRow(2)
    let tools = TrafficTools()
    let field = TrafficField(row: row, location: .init([.key("points")]))
    for row in [row, other] {
      row.responseBody = Data(#"{"points":42}"#.utf8)
      row.responseHeaders = [("Content-Type", "application/json")]
      let values = await tools.readings.fetch(row: row, fields: [field], loader: .none)
      #expect(values[field.id] == "42")
    }

    tools.forget([row.id])

    for row in [row, other] {
      row.responseBody = nil
    }
    #expect(await tools.readings.fetch(row: row, fields: [field], loader: .none).isEmpty)
    #expect(await tools.readings.fetch(row: other, fields: [field], loader: .none) == [field.id: "42"])
  }

  @Test
  func `common time axis includes running requests`() {
    let a = makeRow(1)
    let b = makeRow(2)
    b.completionTime = nil
    let scale = TrafficInterval(rows: [b, a], now: Date(timeIntervalSince1970: 5))
    #expect(scale.fraction(a.startTime) == 0)
    #expect(scale.fraction(b.startTime) == 0.25)
    #expect(scale.duration == 4)
  }
}
