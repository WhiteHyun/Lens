import ComposableArchitecture
import Foundation
import Observation

nonisolated struct SidebarHostOrder: Equatable {
  private(set) var hosts: [String] = []

  var isByRequestCount: Bool {
    hosts.isEmpty
  }

  func arranged(_ entries: [SidebarCapture.Host]) -> [SidebarCapture.Host] {
    guard !isByRequestCount else { return entries }
    let places = Dictionary(zip(hosts, 0...)) { first, _ in first }
    return entries.enumerated()
      .map { (place: places[$0.element.host] ?? hosts.count + $0.offset, entry: $0.element) }
      .sorted { $0.place < $1.place }
      .map(\.entry)
  }

  mutating func place(_ moved: [String], in listed: [String]) {
    let members = Set(moved)
    var known = Set(hosts)
    var next = moved.makeIterator()
    hosts += (listed + moved).filter { known.insert($0).inserted }
    hosts = hosts.map { members.contains($0) ? next.next() ?? $0 : $0 }
  }
}

@MainActor
@Observable
final class SidebarHostOrders {
  private static let key = "sidebarHostOrders"

  @ObservationIgnored @Dependency(\.defaultAppStorage) private var defaults
  private var orders: [String: [String]] = [:]

  init() {
    orders = defaults.dictionary(forKey: Self.key) as? [String: [String]] ?? [:]
  }

  subscript(space: UUID) -> SidebarHostOrder {
    get { SidebarHostOrder(hosts: orders[space.uuidString] ?? []) }
    set {
      orders[space.uuidString] = newValue.isByRequestCount ? nil : newValue.hosts
      defaults.set(orders, forKey: Self.key)
    }
  }
}
