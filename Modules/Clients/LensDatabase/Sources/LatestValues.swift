import Combine
import SQLiteData

extension Fetch where Value: Equatable {
  public var latestValues: some AsyncSequence<Value, Never> {
    publisher
      .buffer(size: 1, prefetch: .byRequest, whenFull: .dropOldest)
      .removeDuplicates()
      .values
  }
}
