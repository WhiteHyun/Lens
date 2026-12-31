import Foundation
import Synchronization

final nonisolated class ManualClock: Clock, Sendable {
  struct Instant: InstantProtocol {
    var offset: Duration = .zero

    func advanced(by duration: Duration) -> Instant {
      Instant(offset: offset + duration)
    }

    func duration(to other: Instant) -> Duration {
      other.offset - offset
    }

    static func < (lhs: Instant, rhs: Instant) -> Bool {
      lhs.offset < rhs.offset
    }
  }

  private struct State {
    var now: Instant = .init()
    var sleepers: [UUID: (deadline: Instant, continuation: CheckedContinuation<Void, any Error>)] = [:]
    var cancelled: Set<UUID> = []
  }

  private let state: Mutex<State> = .init(State())

  var now: Instant {
    state.withLock(\.now)
  }

  var minimumResolution: Duration {
    .nanoseconds(1)
  }

  func sleep(until deadline: Instant, tolerance _: Duration?) async throws {
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let result: Result<Void, any Error>? = state.withLock { state in
          if state.cancelled.remove(id) != nil {
            return .failure(CancellationError())
          }
          if deadline <= state.now {
            return .success(())
          }
          state.sleepers[id] = (deadline, continuation)
          return nil
        }
        if let result {
          continuation.resume(with: result)
        }
      }
    } onCancel: {
      let sleeper = state.withLock { state in
        let sleeper = state.sleepers.removeValue(forKey: id)
        if sleeper == nil {
          state.cancelled.insert(id)
        }
        return sleeper
      }
      sleeper?.continuation.resume(throwing: CancellationError())
    }
  }

  func advance(by duration: Duration) async {
    await settle()
    let due = state.withLock { state in
      state.now = state.now.advanced(by: duration)
      let due = state.sleepers.filter { $0.value.deadline <= state.now }
      for id in due.keys {
        state.sleepers[id] = nil
      }
      return due.values.map(\.continuation)
    }
    for continuation in due {
      continuation.resume()
    }
    await settle()
  }

  private func settle() async {
    for _ in 0 ..< 20 {
      await Task.yield()
    }
    try? await Task.sleep(for: .milliseconds(5))
  }
}
