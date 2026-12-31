import Foundation
import LensDatabase
import ProxyEngine

nonisolated struct TeamTextSequence {
  struct Point: Hashable, Codable {
    let run: UUID
    let offset: Int
  }

  struct Run: Hashable, Codable {
    let id: UUID
    let after: Point?
    let clock: Int
    let length: Int
  }

  struct Cut: Hashable, Codable {
    let start: Point
    let count: Int
  }

  struct Layout: Codable, Equatable {
    let epoch: Int
    var runs: Set<Run>
    var cuts: Set<Cut>

    func order() -> [Point]? {
      guard epoch > 0, runs.count <= 512, cuts.count <= 1024 else { return nil }
      var index = [UUID: Run]()
      var positions = 0
      for run in runs {
        guard
          (1 ... 32768).contains(run.length), (0 ... 1_000_000).contains(run.clock),
          index.updateValue(run, forKey: run.id) == nil
        else { return nil }
        positions += run.length
      }
      guard positions <= 32768 else { return nil }
      var children = [Point?: [Run]]()
      for run in runs.sorted(by: { ($0.clock, $0.id.uuidString) > ($1.clock, $1.id.uuidString) }) {
        if let point = run.after {
          guard
            let parent = index[point.run], parent.clock < run.clock,
            (0 ..< parent.length).contains(point.offset)
          else { return nil }
        }
        children[run.after, default: []].append(run)
      }
      var deleted = [UUID: IndexSet]()
      for cut in cuts {
        guard
          let run = index[cut.start.run], (0 ..< run.length).contains(cut.start.offset),
          (1 ... run.length).contains(cut.count), cut.start.offset + cut.count <= run.length
        else { return nil }
        deleted[run.id, default: []].insert(integersIn: cut.start.offset ..< (cut.start.offset + cut.count))
      }
      var visible = [Point]()
      var stack = (children[nil] ?? []).reversed().map { ($0, 0) }
      while let (run, offset) = stack.popLast() {
        let point = Point(run: run.id, offset: offset)
        if deleted[run.id]?.contains(offset) != true {
          visible.append(point)
        }
        if offset + 1 < run.length {
          stack.append((run, offset + 1))
        }
        if let following = children[point] {
          for child in following.reversed() {
            stack.append((child, 0))
          }
        }
      }
      return visible
    }
  }

  let layout: Layout
  let text: String
  private let points: [Point]

  init?(text: String, layout: Layout) {
    guard let order = layout.order(), order.count == text.unicodeScalars.count else { return nil }
    self.layout = layout
    self.text = text
    points = order
  }

  init?(text: String, rule: UUID, revision: Int) {
    let initial = Run(id: rule, after: nil, clock: 0, length: text.unicodeScalars.count)
    self.init(text: text, layout: Layout(epoch: revision, runs: text.isEmpty ? [] : [initial], cuts: []))
  }

  func editing(_ next: String) -> Self? {
    guard next.utf8.count <= 131_072 else { return nil }
    if next.utf8.elementsEqual(text.utf8) {
      return self
    }
    let before = Array(text.unicodeScalars)
    let after = Array(next.unicodeScalars)
    let prefix = zip(before, after).prefix { $0 == $1 }.count
    let suffix = zip(before.dropFirst(prefix).reversed(), after.dropFirst(prefix).reversed()).prefix { $0 == $1 }.count
    var updated = layout
    var offset = prefix
    while offset < before.count - suffix {
      let point = points[offset]
      var count = 1
      while
        offset + count < before.count - suffix,
        points[offset + count] == Point(run: point.run, offset: point.offset + count) {
        count += 1
      }
      updated.cuts.insert(Cut(start: point, count: count))
      offset += count
    }
    let inserted = after.count - prefix - suffix
    if inserted > 0 {
      let clock = (layout.runs.map(\.clock).max() ?? 0) + 1
      updated.runs.insert(Run(id: UUID(), after: prefix == 0 ? nil : points[prefix - 1], clock: clock, length: inserted))
    }
    return Self(text: next, layout: updated)
  }

  func joined(with other: Self) -> Self? {
    guard layout.epoch == other.layout.epoch else { return nil }
    let combined = Layout(
      epoch: layout.epoch,
      runs: layout.runs.union(other.layout.runs),
      cuts: layout.cuts.union(other.layout.cuts),
    )
    guard let order = combined.order() else { return nil }
    var values = Dictionary(uniqueKeysWithValues: zip(points, text.unicodeScalars))
    for (point, scalar) in zip(other.points, other.text.unicodeScalars) {
      if let existing = values[point], existing != scalar {
        return nil
      }
      values[point] = scalar
    }
    var result = String.UnicodeScalarView()
    for point in order {
      guard let scalar = values[point] else { return nil }
      result.append(scalar)
    }
    return Self(text: String(result), layout: combined)
  }
}

struct TeamTextStore {
  typealias Layouts = [String: TeamTextSequence.Layout]
  private var replicas: [UUID: TeamTextSequence] = [:]

  var layouts: Layouts {
    Dictionary(uniqueKeysWithValues: replicas.map { ($0.key.uuidString, $0.value.layout) })
  }

  var serverLayouts: Layouts {
    var budget = 512 * 1024
    for replica in replicas.values {
      budget -= 128 + 192 * replica.layout.runs.count + 112 * replica.layout.cuts.count
      guard budget >= 0 else { return [:] }
    }
    return layouts
  }

  private static func plain(_ rule: MapLocalRule) -> String? {
    guard
      rule.responseContentType?.lowercased().split(separator: ";").first == "text/plain",
      let text = rule.responseBody, text.utf8.count <= 131_072
    else { return nil }
    return text
  }

  mutating func restore(_ document: TeamDocument, layouts: Layouts?) {
    replicas.removeAll()
    guard let layouts else { return }
    for rule in document.mapLocal {
      guard let layout = layouts[rule.id.uuidString], let text = Self.plain(rule) else { continue }
      replicas[rule.id] = TeamTextSequence(text: text, layout: layout)
    }
  }

  mutating func update(_ document: TeamDocument, from state: TeamState) {
    guard state.textRuns != nil, let base = state.document else { return }
    let original = Dictionary(uniqueKeysWithValues: base.mapLocal.map { ($0.id, $0) })
    var result = [UUID: TeamTextSequence]()
    for rule in document.mapLocal {
      guard let text = Self.plain(rule) else { continue }
      if let current = replicas[rule.id] {
        result[rule.id] = current.editing(text)
      } else if let prior = original[rule.id].flatMap(Self.plain), prior != text {
        let sequence = TeamTextSequence(text: prior, rule: rule.id, revision: state.revision)
        result[rule.id] = sequence?.editing(text)
      }
    }
    replicas = result
  }

  mutating func merge(base: TeamDocument, local: TeamDocument, incoming: TeamState) -> TeamDocument? {
    guard var remote = incoming.document else { return nil }
    var mine = local
    var next = Self()
    next.restore(remote, layouts: incoming.textRuns)
    if base.mapLocal.map(\.id) == local.mapLocal.map(\.id), base.mapLocal.map(\.id) == remote.mapLocal.map(\.id) {
      for index in base.mapLocal.indices {
        let rule = base.mapLocal[index]
        guard
          let before = Self.plain(rule), let first = Self.plain(local.mapLocal[index]),
          let second = Self.plain(remote.mapLocal[index])
        else { continue }
        guard let left = replicas[rule.id], first != before || first == second else { continue }
        if
          let right = next.replicas[rule.id], left.layout != right.layout,
          let combined = left.joined(with: right) {
          mine.mapLocal[index].responseBody = combined.text
          remote.mapLocal[index].responseBody = before
          next.replicas[rule.id] = combined
        } else if second == before {
          next.replicas[rule.id] = left
        }
      }
    }
    guard let result = TeamDocument.merge(base: base, local: mine, remote: remote) else { return nil }
    next.update(result, from: incoming)
    self = next
    return result
  }
}
