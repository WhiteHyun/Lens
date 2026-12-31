import Foundation
import LensFoundation
import ProxyEngine
import TransactionDetailUI

nonisolated struct ChatExcerpt: Equatable, Sendable {
  struct Segment: Equatable, Sendable {
    let text: String
    let isMatch: Bool
  }

  let segments: [Segment]

  var text: String {
    segments.map(\.text).joined()
  }
}

nonisolated struct ChatBodyMatches: Equatable, Sendable {
  struct Occurrence: Equatable, Sendable {
    let label: String
    let count: Int
    let isTruncated: Bool
  }

  private(set) var occurrences: [Occurrence] = []
  private(set) var excerpts: [ChatExcerpt] = []

  static let context = 36

  init() {
  }

  @concurrent
  static func read(_ terms: [ChatSearch.Term], in bodies: TrafficBodies) async -> Self {
    let row = bodies.row
    let sides: [(Data?, [(String, String)])] = [
      (bodies.responseBody, row.responseHeaders ?? []),
      (bodies.modifiedResponseBody, row.modifiedResponse?.headers ?? []),
      (bodies.requestBody, row.requestHeaders),
    ]
    var best: (text: String, matches: [BodySearchMatches], found: Int)?
    for (body, headers) in sides {
      for text in SearchableBody(body, headers: headers)?.texts ?? [] {
        guard !Task.isCancelled else { return Self() }
        let matches = terms.map { BodySearchMatcher.matches(of: [$0.bodyTerm], in: text) }
        let found = matches.count { !$0.ranges.isEmpty }
        if found > best?.found ?? 0 {
          best = (text, matches, found)
        }
      }
    }
    return best.map { Self(terms, matches: $0.matches, in: $0.text as NSString) } ?? Self()
  }

  private init(_ terms: [ChatSearch.Term], matches: [BodySearchMatches], in text: NSString) {
    occurrences = zip(terms, matches).filter { !$1.ranges.isEmpty }.map {
      Occurrence(label: $0.label, count: $1.ranges.count, isTruncated: $1.isTruncated)
    }
    excerpts = Self.excerpts(of: Self.closest(matches.map(\.ranges).filter { !$0.isEmpty }), in: text)
  }

  private static func closest(_ ranges: [[NSRange]]) -> [NSRange] {
    guard let rarest = ranges.min(by: { $0.count < $1.count }) else { return [] }
    let choices = rarest.map { anchor in
      ranges.map { candidates in
        let next = candidates.partitioningIndex { $0.location >= anchor.location }
        return candidates[max(next - 1, 0) ... min(next, candidates.count - 1)]
          .min { abs($0.location - anchor.location) < abs($1.location - anchor.location) }!
      }
    }
    func spread(_ choice: [NSRange]) -> Int {
      choice.map(NSMaxRange).max()! - choice.map(\.location).min()!
    }
    return choices.min { spread($0) < spread($1) } ?? []
  }

  private static func excerpts(of matches: [NSRange], in text: NSString) -> [ChatExcerpt] {
    var pieces = [(range: NSRange, matches: [NSRange])]()
    for match in matches.sorted(by: { ($0.location, $1.length) < ($1.location, $0.length) }) {
      let start = max(0, match.location - context)
      let end = min(text.length, NSMaxRange(match) + context)
      let around = text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
      guard let last = pieces.last, around.location <= NSMaxRange(last.range) else {
        pieces.append((around, [match]))
        continue
      }
      pieces[pieces.count - 1].range = NSUnionRange(last.range, around)
      if match.location >= NSMaxRange(last.matches.last!) {
        pieces[pieces.count - 1].matches.append(match)
      }
    }
    return pieces.map { piece in
      var segments = [ChatExcerpt.Segment]()
      func add(_ range: NSRange, isMatch: Bool) {
        let piece = text.substring(with: range).replacing(/[\p{Cc}\s]+/, with: " ")
        if !piece.isEmpty {
          segments.append(ChatExcerpt.Segment(text: piece, isMatch: isMatch))
        }
      }
      if piece.range.location > 0 {
        segments.append(ChatExcerpt.Segment(text: "…", isMatch: false))
      }
      var position = piece.range.location
      for match in piece.matches {
        add(NSRange(location: position, length: match.location - position), isMatch: false)
        add(match, isMatch: true)
        position = NSMaxRange(match)
      }
      add(NSRange(location: position, length: NSMaxRange(piece.range) - position), isMatch: false)
      if NSMaxRange(piece.range) < text.length {
        segments.append(ChatExcerpt.Segment(text: "…", isMatch: false))
      }
      return ChatExcerpt(segments: segments)
    }
  }
}

struct ChatFindings {
  struct Match: Identifiable {
    let request: ChatAttachment
    let missing: [String]
    var body: ChatBodyMatches = .init()

    var id: UUID {
      request.id
    }
  }

  let search: ChatSearch
  let count: Int
  var matches: [Match]
  let unchecked: Int
  var isAttached = false

  static let shownMatches = 5

  var headline: String {
    switch count {
    case 0 where isAttached: String(localized: "The attached request doesn’t meet every condition.")
    case 0 where matches.isEmpty: String(localized: "No captured request meets the conditions.")
    case 0: String(localized: "No request meets every condition. These come closest.")
    case 1: String(localized: "Found 1 request.")
    default: String(localized: "Found \(count) requests.")
    }
  }
}

enum ChatSearchOutcome {
  case searched(ChatFindings)
  case attachmentMissing
  case unanswered
}

extension ChatSearch {
  private static let batchSize = 500

  func findings(in rows: [HttpTransaction], core: any CoreClient) async -> ChatFindings? {
    let candidates = rows.reversed().filter { row in
      !row.isUninspectedTunnel && (method == nil || row.method.uppercased() == method)
        && (status == nil || row.statusCode.map { status?.contains($0) == true } == true)
    }
    let conditions = terms.map(\.condition)
    var count = 0
    var unchecked = 0
    var closest = (met: terms.isEmpty ? 0 : 1, matches: [ChatFindings.Match]())
    for start in stride(from: 0, to: candidates.count, by: Self.batchSize) {
      let batch = candidates[start ..< min(start + Self.batchSize, candidates.count)]
      var answers = [UUID: [TrafficSearchAnswer]]()
      if !conditions.isEmpty {
        guard !Task.isCancelled, let matches = await core.searchMatches(conditions, in: batch.map(\.id)) else { return nil }
        answers = Dictionary(matches.map { ($0.id, $0.answers) }) { first, _ in first }
      }
      for row in batch {
        let rowAnswers = answers[row.id] ?? []
        var missing = [String]()
        var isUnfinished = false
        for (index, term) in terms.enumerated() where !term.isIn(row.url) {
          let answer = index < rowAnswers.count ? rowAnswers[index] : .notMet
          if answer != .met {
            missing.append(term.label)
            isUnfinished = isUnfinished || answer == .unfinished
          }
        }
        unchecked += isUnfinished ? 1 : 0
        count += missing.isEmpty ? 1 : 0
        let met = terms.count - missing.count
        guard met >= closest.met else { continue }
        if met > closest.met {
          closest = (met, [])
        }
        if closest.matches.count < ChatFindings.shownMatches {
          closest.matches.append(ChatFindings.Match(request: ChatAttachment(row), missing: missing))
        }
      }
    }
    var findings = ChatFindings(search: self, count: count, matches: closest.matches, unchecked: unchecked)
    guard !terms.isEmpty else { return findings }
    for index in findings.matches.indices {
      guard !Task.isCancelled else { return nil }
      if let bodies = await core.bodies(for: findings.matches[index].id) {
        findings.matches[index].body = await ChatBodyMatches.read(terms, in: bodies)
      }
    }
    return findings
  }
}

extension AppState {
  func chatFindings(_ search: ChatSearch, attachment: ChatAttachment?) async -> ChatSearchOutcome {
    var rows = trafficMirror.transactions
    if let attachment {
      guard let row = trafficMirror.transaction(byId: attachment.id), attachment.matches(row) else {
        return .attachmentMissing
      }
      rows = [row]
    }
    guard var findings = await search.findings(in: rows, core: core) else { return .unanswered }
    findings.isAttached = attachment != nil
    return .searched(findings)
  }
}

extension [NSRange] {
  fileprivate nonisolated func partitioningIndex(where belongs: (NSRange) -> Bool) -> Int {
    var low = 0
    var high = count
    while low < high {
      let middle = (low + high) / 2
      if belongs(self[middle]) {
        high = middle
      } else {
        low = middle + 1
      }
    }
    return low
  }
}
