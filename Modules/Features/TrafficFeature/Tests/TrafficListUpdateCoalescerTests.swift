import Testing
@testable import TrafficFeature

@MainActor
struct TrafficListUpdateCoalescerTests {
  @Test
  func `rapid changes share one bounded flush`() async throws {
    let coalescer = TrafficListUpdateCoalescer()
    var flushCount = 0

    for _ in 0 ..< 20 {
      coalescer.schedule(delay: .milliseconds(30)) {
        flushCount += 1
      }
    }

    try await Task.sleep(for: .milliseconds(80))
    #expect(flushCount == 1)
  }

  @Test
  func `continuous changes cannot postpone every flush`() async throws {
    let coalescer = TrafficListUpdateCoalescer()
    var flushCount = 0

    for _ in 0 ..< 12 {
      coalescer.schedule(delay: .milliseconds(30)) {
        flushCount += 1
      }
      try await Task.sleep(for: .milliseconds(10))
    }

    #expect(flushCount >= 2)
    coalescer.cancel()
  }
}
