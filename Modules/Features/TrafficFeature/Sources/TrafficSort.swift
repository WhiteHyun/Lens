import Foundation
import ProxyEngine

public struct TrafficSort: Equatable, Sendable {
  public var column: TrafficTableColumnID
  public var ascending: Bool

  public init(column: TrafficTableColumnID, ascending: Bool) {
    self.column = column
    self.ascending = ascending
  }

  public static let newestFirst: TrafficSort = .init(column: .time, ascending: false)

  public func tapping(_ tapped: TrafficTableColumnID) -> TrafficSort {
    if tapped == column {
      return TrafficSort(column: column, ascending: !ascending)
    }
    return TrafficSort(column: tapped, ascending: Self.startsAscending(tapped))
  }

  static func startsAscending(_ column: TrafficTableColumnID) -> Bool {
    switch column {
    case .method, .path, .host, .origin, .device: true
    case .sequenceNumber, .status, .time, .duration, .size, .requestSize: false
    }
  }

  @MainActor
  public func sorted(_ transactions: [HttpTransaction]) -> [HttpTransaction] {
    TrafficListProjection.sorted(transactions, by: column, ascending: ascending)
  }
}
