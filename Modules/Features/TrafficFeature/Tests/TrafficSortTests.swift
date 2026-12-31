import Foundation
import ProxyEngine
import Testing
@testable import TrafficFeature

@MainActor
struct TrafficSortTests {
  @Test
  func `lists start newest first`() {
    #expect(TrafficSort.newestFirst == TrafficSort(column: .time, ascending: false))
  }

  @Test
  func `clicking the sorting column flips it, another column starts its own way`() {
    let byTime = TrafficSort.newestFirst
    #expect(byTime.tapping(.time) == TrafficSort(column: .time, ascending: true))
    #expect(byTime.tapping(.host) == TrafficSort(column: .host, ascending: true))
    #expect(byTime.tapping(.path) == TrafficSort(column: .path, ascending: true))
    #expect(byTime.tapping(.status) == TrafficSort(column: .status, ascending: false))
    #expect(byTime.tapping(.size) == TrafficSort(column: .size, ascending: false))
    #expect(TrafficSort(column: .host, ascending: true).tapping(.host) == TrafficSort(column: .host, ascending: false))
  }

  @Test
  func `a saved session sorts newest first, then by any column`() {
    let start = Date(timeIntervalSince1970: 1000)
    let first = Self.transaction(0, host: "b.example.com", at: start, status: 404)
    let second = Self.transaction(1, host: "a.example.com", at: start.addingTimeInterval(1), status: 200)
    let third = Self.transaction(2, host: "c.example.com", at: start.addingTimeInterval(2), status: 500)
    let captured = [first, second, third]

    #expect(TrafficSort.newestFirst.sorted(captured).map(\.sequenceNumber) == [2, 1, 0])
    #expect(TrafficSort(column: .host, ascending: true).sorted(captured).map(\.sequenceNumber) == [1, 0, 2])
    #expect(TrafficSort(column: .status, ascending: false).sorted(captured).map(\.sequenceNumber) == [2, 0, 1])
  }

  @Test
  func `DEVICE groups each device's rows together`() {
    let start = Date(timeIntervalSince1970: 1000)
    let rows = [("10.0.0.2", 0), ("10.0.0.3", 1), ("10.0.0.2", 2), ("10.0.0.3", 3)].map { address, sequence in
      Self.transaction(sequence, host: "a.example.com", at: start, status: 200, client: address)
    }
    let sorted = TrafficSort.newestFirst.tapping(.device).sorted(rows)
    #expect(sorted.map(\.clientAddress) == ["10.0.0.2", "10.0.0.2", "10.0.0.3", "10.0.0.3"])
  }

  private static func transaction(
    _ sequence: Int,
    host: String,
    at start: Date,
    status: Int,
    client: String? = nil,
  ) -> HttpTransaction {
    let transaction = HttpTransaction(
      sequenceNumber: sequence,
      startTime: start,
      method: "GET",
      url: URL(string: "https://\(host)/items")!,
      host: host,
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      clientAddress: client,
    )
    transaction.statusCode = status
    return transaction
  }
}
