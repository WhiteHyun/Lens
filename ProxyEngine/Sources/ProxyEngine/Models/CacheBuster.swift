import Foundation

enum CacheBuster {
  static let names: Set<String> = [
    "_",
    "_dc",
    "_t",
    "_ts",
    "bust",
    "cachebust",
    "cachebuster",
    "cb",
    "nocache",
    "nonce",
    "rand",
    "random",
    "rnd",
  ]

  static let timeWindow: TimeInterval = 10 * 60

  static func url(of url: URL, at time: Date) -> String {
    let whole = url.absoluteString
    guard
      let query = url.query(percentEncoded: true), !query.isEmpty,
      let mark = whole.firstIndex(of: "?")
    else { return whole }
    let pairs = query.split(separator: "&", omittingEmptySubsequences: false)
    let kept = pairs.filter { !matches($0, at: time) }
    guard kept.count < pairs.count else { return whole }
    let base = String(whole[..<mark])
    return kept.isEmpty ? base : base + "?" + kept.joined(separator: "&")
  }

  static func matches(_ pair: Substring, at time: Date) -> Bool {
    let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
    let name = String(parts[0]).removingPercentEncoding ?? String(parts[0])
    if names.contains(name.lowercased()) {
      return true
    }
    guard parts.count == 2, !parts[1].isEmpty else { return false }
    let value = parts[1]
    if let seconds = secondsSince1970(value) {
      return !namesWhatIsAskedFor(name) && abs(seconds - time.timeIntervalSince1970) <= timeWindow
    }
    return value.hasPrefix("0.") && value.count >= 12 && isDigits(value.dropFirst(2))
  }

  static func secondsSince1970(_ value: Substring) -> TimeInterval? {
    let parts = value.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
    guard isDigits(parts[0]), parts.count == 1 || isDigits(parts[1]), let number = Double(value) else {
      return nil
    }
    switch parts[0].count {
    case 10: return number
    case 13 where parts.count == 1: return number / 1000
    default: return nil
    }
  }

  private static let askedForWords = [
    "id",
    "ids",
    "since",
    "after",
    "before",
    "until",
    "from",
    "to",
    "start",
    "end",
    "cursor",
    "at",
    "date",
    "day",
    "hour",
  ]

  static func namesWhatIsAskedFor(_ name: String) -> Bool {
    let lowercased = name.lowercased()
    return ["ID", "IDs"].contains { name.hasSuffix($0) } || askedForWords.contains { word in
      lowercased == word || lowercased.hasSuffix("_" + word) || lowercased.hasSuffix("-" + word)
        || name.hasSuffix(word.prefix(1).uppercased() + word.dropFirst())
    }
  }

  private static func isDigits(_ text: Substring) -> Bool {
    !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber }
  }
}
