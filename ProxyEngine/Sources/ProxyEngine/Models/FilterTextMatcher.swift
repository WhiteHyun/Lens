import Foundation
import Synchronization

public enum FilterRegex {
  private static let cache: FilterRegexCache = .init()

  public static func compiled(_ pattern: String) -> FilterPattern? {
    cache.pattern(for: pattern)
  }
}

public final class FilterPattern: Sendable {
  static let runawayLimit = 3

  private struct Run {
    var timeouts = 0
    var windowEnd: ContinuousClock.Instant?
    var isGivenUp = false
  }

  private let regex: NSRegularExpression
  private let window: Duration
  private let run: Mutex<Run> = .init(Run())

  init(_ regex: NSRegularExpression, window: Duration = .seconds(30)) {
    self.regex = regex
    self.window = window
  }

  static func timeLimit(forLength length: Int) -> Duration {
    .milliseconds(20) + .nanoseconds(100 * length)
  }

  static func reportsUntilNextCheck(after interval: Duration, for reports: Int) -> Int {
    interval > .microseconds(reports) ? 1 : 16
  }

  private static func threadTime() -> Duration {
    .nanoseconds(Int64(clamping: clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)))
  }

  public func matches(_ text: String) -> Bool? {
    guard !isGivenUp else { return nil }
    let range = NSRange(text.startIndex..., in: text)
    let limit = Self.timeLimit(forLength: range.length)
    let clock = ContinuousClock()
    let start = clock.now
    let threadStart = Self.threadTime()
    var deadline = start + limit
    var found = false
    var timedOut = false
    var reports = 0
    var step = 1
    var lastCheck = start
    regex.enumerateMatches(in: text, options: [.reportProgress], range: range) { result, _, stop in
      if result != nil {
        found = true
        stop.pointee = true
        return
      }
      reports += 1
      guard reports >= step else { return }
      let now = clock.now
      if now > deadline {
        let ran = Self.threadTime() - threadStart
        if ran >= limit {
          timedOut = true
          stop.pointee = true
          return
        }
        deadline = now + (limit - ran)
      }
      step = Self.reportsUntilNextCheck(after: now - lastCheck, for: reports)
      reports = 0
      lastCheck = now
    }
    if timedOut {
      noteTimeout()
      return nil
    }
    return found
  }

  private var isGivenUp: Bool {
    run.withLock { run in
      guard run.isGivenUp, let end = run.windowEnd else { return false }
      if ContinuousClock.now < end {
        return true
      }
      run = Run()
      return false
    }
  }

  private func noteTimeout() {
    run.withLock { run in
      let now = ContinuousClock.now
      if let end = run.windowEnd, now >= end {
        run = Run()
      }
      if run.windowEnd == nil {
        run.windowEnd = now + window
      }
      run.timeouts += 1
      if run.timeouts >= Self.runawayLimit {
        run.isGivenUp = true
        run.windowEnd = now + window
      }
    }
  }
}

private final class FilterRegexCache: Sendable {
  private static let limit = 64

  private let storage: Mutex<[String: FilterPattern?]> = .init([:])

  func pattern(for text: String) -> FilterPattern? {
    storage.withLock { storage in
      if let cached = storage[text] {
        return cached
      }
      let compiled = (try? NSRegularExpression(pattern: text, options: [.caseInsensitive])).map { FilterPattern($0) }
      if storage.count >= Self.limit {
        storage.removeAll(keepingCapacity: true)
      }
      storage.updateValue(compiled, forKey: text)
      return compiled
    }
  }
}

struct FilterTextMatcher: Sendable {
  enum Kind: Sendable {
    case equals
    case contains
    case prefix
    case suffix
    case regex
    case never
  }

  let kind: Kind
  let isNegated: Bool
  let isValid: Bool
  private let needle: String
  private let needleBytes: [UInt8]
  private let equivalentBytes: [[UInt8]]
  private let pattern: FilterPattern?
  let comparesBytes: Bool

  init(operator: FilterOperator, value: String) {
    switch `operator` {
    case .is: (kind, isNegated) = (.equals, false)
    case .isNot: (kind, isNegated) = (.equals, true)
    case .contains: (kind, isNegated) = (.contains, false)
    case .doesNotContain: (kind, isNegated) = (.contains, true)
    case .startsWith: (kind, isNegated) = (.prefix, false)
    case .endsWith: (kind, isNegated) = (.suffix, false)
    case .matchesRegex: (kind, isNegated) = (.regex, false)
    case .doesNotMatchRegex: (kind, isNegated) = (.regex, true)
    case .equals, .greaterThan, .lessThan, .greaterThanOrEqual, .lessThanOrEqual, .isTrue, .isFalse:
      (kind, isNegated) = (.never, false)
    }
    needle = value.lowercased()
    let bytes = Array(needle.utf8)
    needleBytes = bytes
    equivalentBytes = [needle.precomposedStringWithCanonicalMapping, needle.decomposedStringWithCanonicalMapping]
      .map { Array($0.utf8) }
      .filter { $0 != bytes }
    if case .regex = kind {
      pattern = FilterRegex.compiled(value)
      isValid = pattern != nil
      comparesBytes = false
    } else {
      pattern = nil
      isValid = true
      comparesBytes = !value.unicodeScalars.contains { !$0.isASCII && $0.properties.isCased }
    }
  }

  func matches(_ text: String) -> Bool? {
    if comparesBytes {
      var text = text
      return text.withUTF8 { matches(utf8: UnsafeRawBufferPointer($0)) }
    }
    switch kind {
    case .equals:
      return text.compare(needle, options: [.caseInsensitive]) == .orderedSame
    case .contains:
      return needle.isEmpty || text.range(of: needle, options: [.caseInsensitive]) != nil
    case .prefix:
      return needle.isEmpty || text.range(of: needle, options: [.caseInsensitive, .anchored]) != nil
    case .suffix:
      return needle.isEmpty || text.range(of: needle, options: [.caseInsensitive, .anchored, .backwards]) != nil
    case .regex:
      return pattern?.matches(text)
    case .never:
      return false
    }
  }

  func matches(utf8 text: UnsafeRawBufferPointer) -> Bool {
    switch kind {
    case .equals: text.count == needleBytes.count && Self.hasFolded(needleBytes, in: text, at: 0)
    case .contains:
      Self.containsFolded(needleBytes, in: text) || equivalentBytes.contains { Self.containsFolded($0, in: text) }
    case .prefix: text.count >= needleBytes.count && Self.hasFolded(needleBytes, in: text, at: 0)
    case .suffix:
      text.count >= needleBytes.count && Self.hasFolded(needleBytes, in: text, at: text.count - needleBytes.count)
    case .regex, .never: false
    }
  }

  func matchesHeader(name: String, line: String) -> Bool? {
    if case .equals = kind, matches(name) == true {
      return true
    }
    return matches(line)
  }

  @inline(__always)
  private static func folded(_ byte: UInt8) -> UInt8 {
    byte &- 65 < 26 ? byte | 0x20 : byte
  }

  private static func hasFolded(_ needle: [UInt8], in text: UnsafeRawBufferPointer, at offset: Int) -> Bool {
    for index in needle.indices where folded(text[offset + index]) != needle[index] {
      return false
    }
    return true
  }

  private static func containsFolded(_ needle: [UInt8], in text: UnsafeRawBufferPointer) -> Bool {
    guard let first = needle.first else { return true }
    guard text.count >= needle.count else { return false }
    let last = text.count - needle.count
    var offset = 0
    while offset <= last {
      if folded(text[offset]) == first, hasFolded(needle, in: text, at: offset) {
        return true
      }
      offset += 1
    }
    return false
  }
}
