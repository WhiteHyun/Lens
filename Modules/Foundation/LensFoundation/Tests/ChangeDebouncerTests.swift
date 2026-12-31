import Foundation
import Testing
@testable import LensFoundation

@MainActor
struct ChangeDebouncerTests {
  @Test
  func `action fires after delay`() async throws {
    let debouncer = ChangeDebouncer()
    var fired = false

    debouncer.schedule(key: "test", delay: .milliseconds(50)) {
      fired = true
    }

    #expect(!fired)
    try await Task.sleep(for: .milliseconds(100))
    #expect(fired)
  }

  @Test
  func `same key cancels previous`() async throws {
    let debouncer = ChangeDebouncer()
    var values = [Int]()

    debouncer.schedule(key: "test", delay: .milliseconds(50)) {
      values.append(1)
    }
    debouncer.schedule(key: "test", delay: .milliseconds(50)) {
      values.append(2)
    }

    try await Task.sleep(for: .milliseconds(100))
    #expect(values == [2])
  }

  @Test
  func `different keys run independently`() async throws {
    let debouncer = ChangeDebouncer()
    var values = Set<String>()

    debouncer.schedule(key: "a", delay: .milliseconds(50)) {
      values.insert("a")
    }
    debouncer.schedule(key: "b", delay: .milliseconds(50)) {
      values.insert("b")
    }

    try await Task.sleep(for: .milliseconds(100))
    #expect(values == ["a", "b"])
  }

  @Test
  func `rapid reschedules only fire once`() async throws {
    let debouncer = ChangeDebouncer()
    var count = 0

    for _ in 0 ..< 10 {
      debouncer.schedule(key: "rapid", delay: .milliseconds(50)) {
        count += 1
      }
    }

    try await Task.sleep(for: .milliseconds(100))
    #expect(count == 1)
  }
}
