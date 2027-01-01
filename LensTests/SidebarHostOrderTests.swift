import ComposableArchitecture
import CustomDump
import Foundation
import Testing
@testable import Lens

@MainActor
struct SidebarHostOrderTests {
  private static func entries(_ hosts: String) -> [SidebarCapture.Host] {
    hosts.enumerated().map { SidebarCapture.Host(host: String($0.element), count: 100 - $0.offset) }
  }

  private static func arranged(_ hosts: String, by order: SidebarHostOrder) -> String {
    order.arranged(entries(hosts)).map(\.host).joined()
  }

  private static func order(_ hosts: String) -> SidebarHostOrder {
    SidebarHostOrder(hosts: hosts.map(String.init))
  }

  @Test
  func `hosts go by request count until one is placed`() {
    #expect(Self.arranged("cab", by: .init()) == "cab")
  }

  @Test
  func `placed hosts keep their places, and new ones follow busiest first`() {
    #expect(Self.arranged("zcyab", by: Self.order("abc")) == "abczy")
  }

  @Test(arguments: [
    (order: "", listed: "abcd", moved: "dabc", result: "dabc"),
    (order: "abcd", listed: "abcd", moved: "ca", result: "cbad"),
    (order: "abcd", listed: "ad", moved: "da", result: "dbca"),
    (order: "", listed: "acn", moved: "bac", result: "banc"),
    (order: "xabc", listed: "abc", moved: "cba", result: "xcba"),
  ])
  func `placing some leaves the others where they were`(order: String, listed: String, moved: String, result: String) {
    var placed = Self.order(order)
    placed.place(moved.map(String.init), in: listed.map(String.init))
    #expect(placed.hosts.joined() == result)
  }

  @Test
  func `each Space keeps an order of its own across launches`() throws {
    let suite = "SidebarHostOrderTests.\(UUID().uuidString)"
    nonisolated(unsafe) let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    withDependencies { $0.defaultAppStorage = defaults } operation: {
      let orders = SidebarHostOrders()
      orders[UUID(1)] = Self.order("ab")
      orders[UUID(2)] = Self.order("ba")
      orders[UUID(2)] = .init()

      let next = SidebarHostOrders()
      expectNoDifference(next[UUID(1)], Self.order("ab"))
      #expect(next[UUID(2)].isByRequestCount)
    }
  }
}
