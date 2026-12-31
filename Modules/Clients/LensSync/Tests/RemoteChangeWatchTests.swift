import Foundation
import LensSync
import Testing

@MainActor
struct RemoteChangeWatchTests {
  @Test(.timeLimit(.minutes(1)))
  func `the timer asks how long to wait and fetches on the main thread`() async {
    let calls = Calls()
    var watch: RemoteChangeWatch?
    await withCheckedContinuation { continuation in
      watch = RemoteChangeWatch(
        interval: {
          calls.intervals.append(isMainThread())
          return .milliseconds(1)
        },
        fetch: {
          calls.fetches.append(isMainThread())
          if calls.fetches.count == 3 {
            continuation.resume()
          }
        },
      )
      watch?.restart(fetchingNow: true)
    }
    watch?.stop()

    #expect(calls.fetches == [true, true, true])
    #expect(calls.intervals.count >= 4)
    #expect(!calls.intervals.contains(false))
  }
}

@MainActor
private final class Calls {
  var intervals: [Bool] = []
  var fetches: [Bool] = []
}

private nonisolated func isMainThread() -> Bool {
  Thread.isMainThread
}
