import Foundation
import ProxyEngine
import Testing
@testable import TrafficFeature

@MainActor
struct TrafficColumnsTests {
  @Test
  func `captions reserve only the width the scrollbar takes from the rows`() {
    #expect(TrafficColumns.scrollbarWidth(container: 800, content: 783) == 17)
    #expect(TrafficColumns.scrollbarWidth(container: 800, content: 800) == 0)
    #expect(TrafficColumns.scrollbarWidth(container: 800, content: 0) == 0)
    #expect(TrafficColumns.scrollbarWidth(container: 800, content: 810) == 0)
  }

  @Test
  func `every column but Request Size shows at first, in list order`() {
    let columns = TrafficColumns.default

    #expect(
      columns.visible(showsDevice: true, compact: false)
        == [.number, .host, .device, .status, .rule, .time, .duration, .size]
    )
  }

  @Test
  func `Device needs a mixed capture, and compact folds Host under the path`() {
    let columns = TrafficColumns.default

    #expect(!columns.visible(showsDevice: false, compact: false).contains(.device))
    #expect(!columns.visible(showsDevice: true, compact: true).contains(.host))
    #expect(columns.visible(showsDevice: true, compact: true).contains(.device))
  }

  @Test
  func `the menu shows and hides a column`() {
    var columns = TrafficColumns.default
    columns[shows: .rule] = false
    columns[shows: .requestSize] = true

    #expect(!columns.visible(showsDevice: false, compact: false).contains(.rule))
    #expect(columns.visible(showsDevice: false, compact: false).contains(.requestSize))
  }

  @Test
  func `a width stays between the limits, dragged or stored`() {
    var columns = TrafficColumns.default
    columns.setWidth(5, for: .host)
    #expect(columns.width(.host) == TrafficColumns.minimumWidth)

    columns.setWidth(10000, for: .host)
    #expect(columns.width(.host) == TrafficColumns.maximumWidth)

    columns.setWidth(200.4, for: .host)
    #expect(columns.width(.host) == 200)
    #expect(columns.width(.status) == TrafficColumns.defaultWidths[.status])

    let stored = TrafficColumns(hidden: [], widths: [.size: 5000])
    #expect(stored.width(.size) == TrafficColumns.maximumWidth)
  }

  @Test
  func `the choice survives a relaunch, and a later version's columns are dropped`() throws {
    var columns = TrafficColumns.default
    columns[shows: .number] = false
    columns.setWidth(180, for: .host)

    #expect(TrafficColumns(rawValue: columns.rawValue) == columns)

    let later = #"{"hidden":["number","threads"],"widths":{"host":150,"threads":40}}"#
    let decoded = try #require(TrafficColumns(rawValue: later))
    #expect(decoded.hidden == [.number])
    #expect(decoded.widths == [.host: 150])
    #expect(TrafficColumns(rawValue: "not json") == nil)
  }

  @Test
  func `the path's room counts every shown column and the gaps`() {
    let columns = TrafficColumns(hidden: Set(TrafficColumns.Column.allCases), widths: [:])
    #expect(columns.fixedWidth(showsDevice: false) == TrafficColumns.methodWidth + TrafficColumns.spacing)

    var withHost = columns
    withHost[shows: .host] = true
    #expect(
      withHost.fixedWidth(showsDevice: false)
        == TrafficColumns.methodWidth + withHost.width(.host) + 2 * TrafficColumns.spacing
    )
  }

  @Test
  func `the rows fold once the columns leave the path too little room`() {
    let columns = TrafficColumns(hidden: Set(TrafficColumns.Column.allCases), widths: [:])
    let alone = columns.compactBelow(showsDevice: false)
    #expect(alone > TrafficColumns.methodWidth + TrafficColumns.minimumPathWidth)
    #expect(columns.compactBelow(showsDevice: false, extra: 100) == alone + 100)

    var wide = columns
    wide[shows: .host] = true
    wide.setWidth(400, for: .host)
    #expect(wide.compactBelow(showsDevice: false) == alone + 400 + TrafficColumns.spacing)
  }

  @Test
  func `Request Size sorts largest first`() {
    #expect(TrafficSort.newestFirst.tapping(.requestSize) == TrafficSort(column: .requestSize, ascending: false))

    let small = Self.transaction(0, requestSize: 10)
    let large = Self.transaction(1, requestSize: 2000)
    #expect(
      TrafficSort(column: .requestSize, ascending: false).sorted([small, large]).map(\.sequenceNumber) == [1, 0]
    )
  }

  @Test
  func `sizes carry their unit`() {
    #expect(TrafficTransactionRow.byteLabel(256) == "256 B")
    #expect(TrafficTransactionRow.byteLabel(8704) == "8.5 KB")
    #expect(TrafficTransactionRow.byteLabel(1_258_291) == "1.2 MB")
  }

  @Test
  func `the host drops the scheme's own port and keeps any other`() {
    #expect(TrafficTransactionRow.hostLabel(Self.transaction(0, host: "api.example.com:443")) == "api.example.com")
    #expect(TrafficTransactionRow.hostLabel(Self.transaction(0, host: "api.example.com:80", https: false)) == "api.example.com")
    #expect(TrafficTransactionRow.hostLabel(Self.transaction(0, host: "api.example.com:80")) == "api.example.com:80")
    #expect(
      TrafficTransactionRow.hostLabel(Self.transaction(0, host: "api.example.com:443", https: false))
        == "api.example.com:443"
    )
    #expect(TrafficTransactionRow.hostLabel("api.example.com:80") == "api.example.com")
    #expect(TrafficTransactionRow.hostLabel(Self.transaction(0, host: "api.example.com:8443")) == "api.example.com:8443")
    #expect(TrafficTransactionRow.hostLabel(Self.transaction(0, host: "api.example.com")) == "api.example.com")
  }

  @Test
  func `a connection Lens passed through leads with its host`() throws {
    let tunnel = try HttpTransaction(
      sequenceNumber: 0,
      method: "CONNECT",
      url: #require(URL(string: "https://alive.github.com")),
      host: "alive.github.com:443",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    #expect(tunnel.isUninspectedTunnel)
    #expect(TrafficTransactionRow.titleLabel(tunnel) == "alive.github.com")
    #expect(TrafficTransactionRow.titleTooltip(tunnel).hasPrefix("https://alive.github.com\n"))

    let request = Self.transaction(0)
    #expect(TrafficTransactionRow.titleLabel(request) == "/items")
    #expect(TrafficTransactionRow.titleTooltip(request) == "https://example.com/items")
  }

  @Test
  func `the top bar counts connections beside requests while there are any`() {
    #expect(TrafficListView.subtitle(requests: 12, connections: 0, state: "Capturing") == "12 requests · Capturing")
    #expect(
      TrafficListView.subtitle(requests: 0, connections: 34, state: "Capturing")
        == "0 requests · 34 connections · Capturing"
    )
    #expect(
      TrafficListView.subtitle(requests: 1, connections: 1, state: "Paused") == "1 request · 1 connection · Paused"
    )
  }

  private static func transaction(
    _ sequence: Int,
    host: String = "example.com",
    requestSize: Int = 0,
    https: Bool = true,
  ) -> HttpTransaction {
    HttpTransaction(
      sequenceNumber: sequence,
      startTime: Date(timeIntervalSince1970: 1000),
      method: "GET",
      url: URL(string: "https://example.com/items")!,
      host: host,
      requestHeaders: [],
      requestBody: nil,
      requestSize: requestSize,
      isHTTPS: https,
    )
  }
}
