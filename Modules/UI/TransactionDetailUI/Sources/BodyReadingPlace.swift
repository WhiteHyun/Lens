import CoreGraphics
import Foundation
import LensFoundation

nonisolated struct BodyAnchor: Equatable, Sendable {
  var offset = 0
  var distance: CGFloat = 0
  var foldedLines: Set<Int> = []

  static let top: BodyAnchor = .init()

  var isAtStart: Bool {
    offset == 0 && distance >= 0
  }

  func isSamePlace(as other: BodyAnchor) -> Bool {
    offset == other.offset && foldedLines == other.foldedLines && abs(distance - other.distance) < 1
  }
}

nonisolated struct BodyText: Sendable {
  enum Kind: Sendable {
    case json(JSONLines)
    case plain
  }

  let kind: Kind
  let string: String
  let length: Int

  init(_ lines: JSONLines) {
    kind = .json(lines)
    string = lines.source
    length = (lines.lineStartLocations.last ?? 0) + (lines.rawLines.last?.utf16.count ?? 0)
  }

  init(_ text: String) {
    kind = .plain
    string = text
    length = text.utf16.count
  }

  func line(at offset: Int) -> (number: Int, column: Int) {
    switch kind {
    case let .json(lines):
      let number = lines.line(at: offset)
      return (number, offset - (lines.lineStartLocations.indices.contains(number) ? lines.lineStartLocations[number] : 0))

    case .plain:
      var number = 0
      var start = 0
      enumerateLineStarts { line, unit in
        guard unit <= offset else { return false }
        (number, start) = (line, unit)
        return true
      }
      return (number, offset - start)
    }
  }

  func offset(ofLine number: Int, column: Int) -> Int {
    switch kind {
    case let .json(lines):
      let starts = lines.lineStartLocations
      guard !starts.isEmpty else { return 0 }
      let line = min(max(number, 0), starts.count - 1)
      return starts[line] + min(column, lines.rawLines[line].utf16.count)

    case .plain:
      var start = 0
      var end = length
      enumerateLineStarts { line, unit in
        if line <= number {
          start = unit
          return true
        }
        end = unit - 1
        return false
      }
      return min(start + column, max(start, end))
    }
  }

  private func enumerateLineStarts(_ body: (_ line: Int, _ unit: Int) -> Bool) {
    guard body(0, 0) else { return }
    var text = string
    text.withUTF8 { bytes in
      var line = 0
      var unit = 0
      for byte in bytes {
        if byte & 0xC0 != 0x80 {
          unit += byte >= 0xF0 ? 2 : 1
        }
        if byte == UInt8(ascii: "\n") {
          line += 1
          guard body(line, unit) else { return }
        }
      }
    }
  }
}

nonisolated struct BodyReadingPlace: Equatable, Sendable {
  enum Line: Equatable, Sendable {
    case start
    case json(JSONLocation)
    case plain(Int)
  }

  var line: Line = .start
  var column = 0
  var distance: CGFloat = 0
  var folded: Set<JSONLocation> = []

  init(line: Line = .start, column: Int = 0, distance: CGFloat = 0, folded: Set<JSONLocation> = []) {
    self.line = line
    self.column = column
    self.distance = distance
    self.folded = folded
  }

  init(_ anchor: BodyAnchor, in text: BodyText) {
    if case let .json(lines) = text.kind {
      folded = Set(anchor.foldedLines.compactMap { Self.location(ofFoldedLine: $0, in: lines) })
    }
    guard !anchor.isAtStart else { return }
    let (number, column) = text.line(at: anchor.offset)
    switch text.kind {
    case let .json(lines):
      guard let location = JSONLocation(ofLine: number, inPrettyJSON: lines.rawLines) else { return }
      line = .json(location)

    case .plain:
      line = .plain(number)
    }
    self.column = column
    distance = anchor.distance
  }

  init(_ anchor: BodyAnchor, inJSON text: String) {
    guard !anchor.isAtStart, let location = JSONLocation(atOffset: anchor.offset, inJSON: text) else { return }
    line = .json(location)
    distance = anchor.distance
  }

  func anchor(in text: BodyText, isLate: () -> Bool = { false }) -> BodyAnchor? {
    var anchor = BodyAnchor()
    if case let .json(lines) = text.kind {
      for place in folded {
        guard let found = place.nearestLine(inPrettyJSON: lines.rawLines, isCancelled: isLate) else { return nil }
        if found.depth == place.components.count, lines.foldRegions[found.line] != nil {
          anchor.foldedLines.insert(found.line)
        }
      }
    }
    switch (line, text.kind) {
    case let (.json(location), .json(lines)):
      guard let found = location.nearestLine(inPrettyJSON: lines.rawLines, isCancelled: isLate) else { return nil }
      guard found.depth > 0 else { return anchor }
      let isExact = found.depth == location.components.count
      anchor.offset = text.offset(ofLine: found.line, column: isExact ? column : 0)

    case let (.plain(number), .plain):
      guard !isLate() else { return nil }
      anchor.offset = text.offset(ofLine: number, column: column)

    case (.start, _), (.json, .plain), (.plain, .json):
      return anchor
    }
    anchor.distance = distance
    return anchor
  }

  func branches(missingIn text: BodyText) -> Set<JSONLocation> {
    guard case let .json(lines) = text.kind else { return folded }
    return folded.filter { place in
      guard let found = place.nearestLine(inPrettyJSON: lines.rawLines) else { return true }
      return found.depth != place.components.count || lines.foldRegions[found.line] == nil
    }
  }

  private static func location(ofFoldedLine line: Int, in lines: JSONLines) -> JSONLocation? {
    line == 0 ? JSONLocation([]) : JSONLocation(ofLine: line, inPrettyJSON: lines.rawLines)
  }
}

nonisolated struct BodyReading: Sendable {
  var text: BodyText
  var anchor: BodyAnchor
  var opened: BodyAnchor
  var wanted: BodyReadingPlace?
  var movement = 0

  var hasMoved: Bool {
    !anchor.isSamePlace(as: opened)
  }

  var place: BodyReadingPlace {
    place(whereReaderIs: BodyReadingPlace(anchor, in: text))
  }

  func place(inWhole whole: BodyText) -> BodyReadingPlace {
    guard case .plain = text.kind, case .json = whole.kind else { return place }
    return place(whereReaderIs: BodyReadingPlace(anchor, inJSON: text.string))
  }

  private func place(whereReaderIs current: @autoclosure () -> BodyReadingPlace) -> BodyReadingPlace {
    if let wanted, !hasMoved {
      return wanted
    }
    var place = current()
    if let wanted {
      place.folded.formUnion(wanted.branches(missingIn: text))
    }
    return place
  }
}

nonisolated struct BodyOpening: Equatable, Sendable {
  var anchor: BodyAnchor = .top
  var match: NSRange?
  var matches: BodySearchMatches?
  var terms: [BodySearchTerm] = []
  var wanted: BodyReadingPlace?
  var movement = 0

  static let top: BodyOpening = .init()

  var unfolded: BodyOpening {
    var opening = self
    opening.anchor.foldedLines = []
    opening.wanted?.folded = []
    return opening
  }
}

nonisolated struct BodyOpeningPlan: Sendable {
  enum Start: Sendable {
    case left(BodyAnchor, length: Int, wanted: BodyReadingPlace?)
    case changed(BodyReading)
    case following(BodyReading)
  }

  static let reach = 200_000

  static let drawingEffort = 1_000_000

  static let certainEffort = 20_000_000

  var starts: [(start: Start, movement: Int)] = []
  var terms: [BodySearchTerm] = []
  var bodyStart = 0

  func effort(forLength length: Int) -> Int {
    guard !terms.contains(where: { $0.kind == .regex }) else { return .max }
    let effort = terms.count * length * 40
    for (start, _) in starts {
      switch start {
      case let .left(_, leftLength, _):
        if leftLength == length {
          return effort
        }

      case let .changed(reading), let .following(reading):
        let places = 1 + reading.anchor.foldedLines.count + (reading.wanted?.folded.count ?? 0)
        return effort + (reading.text.length + length) * places
      }
    }
    return effort
  }

  var late: BodyOpening {
    BodyOpening(terms: terms)
  }

  func opening(for text: BodyText, isLate: () -> Bool = { false }) -> BodyOpening {
    var first: NSRange?
    var matches: BodySearchMatches?
    if !terms.isEmpty {
      first = find(limit: 1, in: text, isLate: isLate).ranges.first
      guard !isLate() else { return late }
      let all = first == nil ? BodySearchMatches() : find(limit: BodySearchMatches.limit, in: text, isLate: isLate)
      matches = isLate() ? nil : all
    }
    var opening = start(in: text, isLate: isLate) ?? BodyOpening()
    opening.terms = terms
    opening.matches = matches
    if let first {
      show(first, in: text, by: &opening)
    }
    return opening
  }

  @concurrent
  func opening(for text: BodyText, before timeIsUp: (@Sendable () async -> Void)?) async -> BodyOpening? {
    await BodyOpeningSearch(self, in: text).result(before: timeIsUp)
  }

  private func find(limit: Int, in text: BodyText, isLate: () -> Bool) -> BodySearchMatches {
    BodySearchMatcher.matches(of: terms, in: text.string, from: bodyStart, limit: limit, isCancelled: isLate)
  }

  private func start(in text: BodyText, isLate: () -> Bool) -> BodyOpening? {
    for (start, movement) in starts {
      switch start {
      case let .left(anchor, length, wanted):
        guard length == text.length else { continue }
        return BodyOpening(anchor: inReach(anchor, of: text), wanted: wanted, movement: movement)

      case let .changed(reading):
        return open(at: reading.place(inWhole: text), movement, in: text, isLate: isLate)

      case let .following(reading):
        return open(at: reading.place, movement, in: text, isLate: isLate)
      }
    }
    return nil
  }

  private func open(
    at wanted: BodyReadingPlace,
    _ movement: Int,
    in text: BodyText,
    isLate: () -> Bool,
  ) -> BodyOpening? {
    guard !isLate(), let anchor = wanted.anchor(in: text, isLate: isLate) else { return nil }
    return BodyOpening(anchor: inReach(anchor, of: text), wanted: wanted, movement: movement)
  }

  private func show(_ first: NSRange, in text: BodyText, by opening: inout BodyOpening) {
    (opening.anchor.offset, opening.anchor.distance) = (0, 0)
    guard isInReach(first.location, of: text, within: BodyMatchNavigator.revealLength) else { return }
    opening.match = first
    if case let .json(lines) = text.kind {
      let line = lines.line(at: first.location)
      opening.anchor.foldedLines = opening.anchor.foldedLines.filter { folded in
        guard let region = lines.foldRegions[folded] else { return false }
        return line <= region.startLine || line > region.endLine
      }
    }
  }

  private func inReach(_ anchor: BodyAnchor, of text: BodyText) -> BodyAnchor {
    isInReach(anchor.offset, of: text, within: Self.reach) ? anchor : BodyAnchor(foldedLines: anchor.foldedLines)
  }

  // TextKit: TextKit 2 lays out only what it shows.
  private func isInReach(_ offset: Int, of text: BodyText, within reach: Int) -> Bool {
    if case .plain = text.kind {
      return true
    }
    return offset <= reach
  }
}

nonisolated struct BodyOpeningSearch: Sendable {
  private let results: AsyncStream<BodyOpening?>
  private let continuation: AsyncStream<BodyOpening?>.Continuation
  private let search: Task<Void, Never>?

  init(_ plan: BodyOpeningPlan, in text: BodyText) {
    let (results, continuation) = AsyncStream.makeStream(of: BodyOpening?.self, bufferingPolicy: .bufferingOldest(1))
    self.results = results
    self.continuation = continuation
    guard plan.effort(forLength: text.length) > BodyOpeningPlan.certainEffort else {
      continuation.yield(plan.opening(for: text, isLate: { Task.isCancelled }))
      search = nil
      return
    }
    search = Task.detached(priority: .userInitiated) {
      continuation.yield(plan.opening(for: text, isLate: { Task.isCancelled }))
    }
  }

  func result(before timeIsUp: (@Sendable () async -> Void)?) async -> BodyOpening? {
    let timer = timeIsUp.map { timeIsUp in
      Task { [continuation] in
        await timeIsUp()
        continuation.yield(nil)
      }
    }
    defer {
      timer?.cancel()
      stop()
    }
    for await result in results {
      return result
    }
    return nil
  }

  func stop() {
    search?.cancel()
  }
}
