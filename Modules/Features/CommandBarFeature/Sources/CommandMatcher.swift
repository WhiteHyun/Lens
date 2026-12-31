import Foundation

public enum CommandMatcher {
  public static let recentLimit = 8

  public static func score(_ query: String, in text: String) -> Int? {
    let needle = Array(query.lowercased().filter { !$0.isWhitespace })
    guard let first = needle.first else { return 0 }
    let haystack = Array(text.lowercased())
    let original = Array(text)
    let words = haystack.indices.dropFirst().filter { haystack[$0] == first && isWordStart(original, at: $0) }
    return ([0] + words)
      .compactMap { score(needle, in: haystack, original, from: $0) }
      .max()
      .map { $0 + wordBonus(for: query, in: haystack, words: words) }
  }

  private static func score(
    _ needle: [Character],
    in haystack: [Character],
    _ original: [Character],
    from start: Int,
  ) -> Int? {
    var score = 0
    var position = start
    var previousMatch: Int?
    for character in needle {
      guard let found = haystack[position...].firstIndex(of: character) else { return nil }
      score += 1
      if found == 0 || isWordStart(original, at: found) {
        score += 8
      }
      if let previousMatch, found == previousMatch + 1 {
        score += 5
      }
      if let previousMatch {
        score -= min(found - previousMatch - 1, 3)
      }
      previousMatch = found
      position = found + 1
    }
    return score
  }

  private static func wordBonus(for query: String, in haystack: [Character], words: [Int]) -> Int {
    let query = Array(query.lowercased())
    if haystack.starts(with: query) {
      return 10
    }
    return words.contains { haystack[$0...].starts(with: query) } ? 9 : 0
  }

  public static func score(_ query: String, for command: Command) -> Int? {
    let keywordScores = command.keywords.compactMap { score(query, in: $0).map { $0 - 2 } }
    return ([score(query, in: command.title)].compactMap(\.self) + keywordScores).max()
  }

  public static func sections(for query: String, in commands: [Command], recents: [String]) -> [CommandSection] {
    let byID = Dictionary(commands.map { ($0.id, $0) }) { first, _ in first }
    if query.trimmingCharacters(in: .whitespaces).isEmpty {
      let recent = recents.prefix(recentLimit).compactMap { byID[$0] }
      let recentIDs = Set(recent.map(\.id))
      let suggested = commands.filter { $0.isSuggested && !recentIDs.contains($0.id) }
      return [
        CommandSection(title: String(localized: "Recent"), commands: recent),
        CommandSection(title: String(localized: "Suggestions"), commands: suggested),
      ].filter { !$0.commands.isEmpty }
    }
    var recencyBonus = [String: Int]()
    for (index, id) in recents.prefix(recentLimit).enumerated() where recencyBonus[id] == nil {
      recencyBonus[id] = (recentLimit - index) * 2
    }
    var scored = [(command: Command, score: Int)]()
    for command in commands {
      guard let match = score(query, for: command) else { continue }
      scored.append((command, match + (recencyBonus[command.id] ?? 0)))
    }
    scored.sort { lhs, rhs in
      if lhs.score != rhs.score {
        return lhs.score > rhs.score
      }
      if lhs.command.isSuggested != rhs.command.isSuggested {
        return lhs.command.isSuggested
      }
      return lhs.command.title.localizedStandardCompare(rhs.command.title) == .orderedAscending
    }
    return scored.isEmpty ? [] : [CommandSection(title: nil, commands: scored.map(\.command))]
  }

  public static func recording(_ id: String, in recents: [String]) -> [String] {
    Array(([id] + recents.filter { $0 != id }).prefix(recentLimit))
  }

  private static func isWordStart(_ text: [Character], at index: Int) -> Bool {
    let previous = text[index - 1]
    let current = text[index]
    return !previous.isLetter && !previous.isNumber || previous.isLowercase && current.isUppercase
  }
}
