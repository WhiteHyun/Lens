import Foundation

extension TrafficStore {
  static let cancelledAheadLimit = 64

  public func recordCancellation(of id: UUID) {
    guard let transaction = transaction(byId: id) else {
      updateRemoved(id) { $0.endAsCancelled() }
      cancelledAhead.removeAll { $0 == id }
      cancelledAhead.append(id)
      if cancelledAhead.count > Self.cancelledAheadLimit {
        cancelledAhead.removeFirst()
      }
      return
    }
    guard transaction.endAsCancelled() else { return }
    recordTrafficListChange(transactionIDs: [id])
    recordingObserver?.trafficStore(self, didFail: transaction)
  }

  func endIfCancelledAhead(_ id: UUID) {
    guard let index = cancelledAhead.firstIndex(of: id) else { return }
    cancelledAhead.remove(at: index)
    recordCancellation(of: id)
  }
}

extension HttpTransaction {
  @discardableResult
  fileprivate func endAsCancelled() -> Bool {
    guard !isCancelled else { return false }
    isCancelled = true
    connectionState = .failed
    failureReason = .unknown
    completionTime = completionTime ?? Date()
    return true
  }
}
