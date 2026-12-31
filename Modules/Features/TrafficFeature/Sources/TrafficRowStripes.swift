import SwiftUI

nonisolated struct TrafficRowStripes: Equatable {
  static let shade = Color.primary.opacity(0.04)

  let rowCount: Int
  let countsFromBottom: Bool

  init(rowCount: Int, sort: TrafficSort) {
    self.rowCount = rowCount
    countsFromBottom = sort.placesNewRequestsFirst
  }

  func isShaded(at index: Int) -> Bool {
    let position = countsFromBottom ? rowCount - 1 - index : index
    return !position.isMultiple(of: 2)
  }
}

extension TrafficSort {
  nonisolated var placesNewRequestsFirst: Bool {
    !ascending && (column == .time || column == .sequenceNumber)
  }
}
