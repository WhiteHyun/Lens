import DesignTokens
import Foundation
import LensFoundation
import ProxyEngine
import SwiftUI
import TransactionDetailUI

@MainActor
@Observable
final class TrafficTools {
  enum Destination: Identifiable {
    case waterfall(UUID?)
    case markers
    case report(HttpTransaction)
    case rules(HttpTransaction)

    var id: String {
      switch self {
      case .waterfall: "waterfall"
      case .markers: "markers"
      case let .report(row): "report-\(row.id)"
      case let .rules(row): "rules-\(row.id)"
      }
    }
  }

  struct Marker: Identifiable, Equatable {
    let id: UUID = .init()
    var after: Int
    var time: Date
    var name: String
    var color: LensIdentityColor
  }

  struct Jump: Equatable {
    let id: UUID
    let token: UUID = .init()
  }

  private(set) var rows: [HttpTransaction] = []
  private(set) var markers: [Marker] = []
  private(set) var layout: TrafficMarkerLayout = .init()
  private(set) var focusedMarkerID: UUID?
  private(set) var focusedRows: [HttpTransaction]?
  var listedRows: [HttpTransaction] {
    focusedRows ?? rows
  }

  var waitingMarker: Marker? {
    guard let last = markers.last, last.after == highWater else { return nil }
    return last
  }

  var editingMarkerID: UUID?
  private(set) var pendingMarkerID: UUID?
  let markerDrag: TrafficMarkerDrag = .init()
  private(set) var watches: [TrafficField] = []
  private(set) var columns: [TrafficField] = []
  private(set) var recent: [UUID: [HttpTransaction]] = [:]
  private(set) var highWater = 0
  private(set) var hasSeenRequests = false
  private(set) var newestFirst = false
  private var firstRequest: (id: UUID, number: Int)?
  @ObservationIgnored private var clearedMarkers: [UUID: [Marker]] = [:]
  @ObservationIgnored var canComeBack: (UUID) -> Bool = { _ in false }
  @ObservationIgnored private var spaceID: UUID?
  @ObservationIgnored var listSelection: TrafficListSelectionModel = .init()
  @ObservationIgnored var returningSelection: RemovedTrafficSelection?
  let readingPlaces: BodyReadingPlaces = .init()
  var destination: Destination?
  var jump: Jump?
  let readings: TrafficReadings = .init()
  let floating: FloatingTrafficController = .init()

  var fields: [TrafficField] {
    watches + columns.filter { !watches.contains($0) }
  }

  @discardableResult
  func update(
    _ visible: [HttpTransaction],
    capture: [HttpTransaction],
    changedIDs: Set<UUID>? = nil,
    newestFirst: Bool = false,
  ) -> Int {
    let directionChanged = self.newestFirst != newestFirst
    if directionChanged {
      self.newestFirst = newestFirst
    }
    let oldMarkers = markers
    let offset = captureChanged(to: capture)
    let rowsChanged = !TrafficListProjection.sameRows(rows, visible)
    if rowsChanged {
      rows = visible
      floating.reconcile(visible)
      switch destination {
      case let .rules(row), let .report(row):
        if !visible.contains(where: { $0 === row }) {
          destination = nil
        }

      default: break
      }
    }
    if !markers.isEmpty, rowsChanged || directionChanged || markers != oldMarkers {
      refreshMarkers()
    }
    if !watches.isEmpty {
      refreshWatch(changedIDs: changedIDs)
    }
    return offset
  }

  private func captureChanged(to capture: [HttpTransaction]) -> Int {
    let old = firstRequest
    let first = capture.first
    var offset = 0
    if let old, old.id != first?.id || old.number != first?.sequenceNumber {
      if let index = capture.firstIndex(where: { $0.id == old.id }) {
        offset = capture[index].sequenceNumber - old.number
        moveNumbers(by: offset)
        bringBackMarkers(of: capture[..<index])
      } else if first.map({ $0.sequenceNumber <= old.number }) ?? true {
        if !markers.isEmpty, canComeBack(old.id) {
          clearedMarkers[old.id, default: []] += markers
        }
        clearCapture()
        bringBackMarkers(of: capture[...])
      }
    } else if old == nil {
      bringBackMarkers(of: capture[...])
    }
    firstRequest = first.map { ($0.id, $0.sequenceNumber) }
    if let latest = capture.last?.sequenceNumber, latest > highWater {
      highWater = latest
    }
    if !hasSeenRequests, !capture.isEmpty {
      hasSeenRequests = true
    }
    return offset
  }

  private func moveNumbers(by offset: Int) {
    guard offset != 0 else { return }
    highWater += offset
    for index in markers.indices {
      markers[index].after += offset
    }
  }

  private func bringBackMarkers(of rows: ArraySlice<HttpTransaction>) {
    guard let first = rows.first, let last = rows.last, let cleared = clearedMarkers.removeValue(forKey: first.id) else {
      return
    }
    let since = markers.map { marker in
      var marker = marker
      marker.after = max(marker.after, last.sequenceNumber)
      return marker
    }
    let all = cleared + since
    markers = zip(all, all.dropFirst().map(\.after) + [Int.max]).filter { $0.after != $1 }.map(\.0)
  }

  func willClearAgain(from first: UUID, upTo last: Int) {
    let cleared = markers.filter { $0.after < last }
    guard firstRequest?.id == first, !cleared.isEmpty else { return }
    clearedMarkers[first] = cleared
    markers.removeAll { $0.after < last }
    if let focusedMarkerID, cleared.contains(where: { $0.id == focusedMarkerID }) {
      self.focusedMarkerID = nil
    }
    finishEditing()
    refreshMarkers()
  }

  func forget(_ requests: [UUID]) {
    if !clearedMarkers.isEmpty {
      for request in requests {
        clearedMarkers[request] = nil
      }
    }
    let rows = Set(requests)
    readingPlaces.forget(rows)
    readings.forget(rows)
  }

  func activate(spaceID: UUID) {
    guard self.spaceID != spaceID else { return }
    reset()
    self.spaceID = spaceID
  }

  func suspend() {
    floating.close()
    destination = nil
    jump = nil
    rows = []
    focusedRows = nil
    layout = TrafficMarkerLayout()
    markerDrag.reset()
    finishEditing()
    recent = [:]
    readings.clear()
  }

  func reset() {
    suspend()
    clearCapture()
    clearedMarkers = [:]
    returningSelection = nil
    watches = []
    columns = []
  }

  private func clearCapture() {
    highWater = 0
    firstRequest = nil
    jump = nil
    markers = []
    focusedMarkerID = nil
    focusedRows = nil
    layout = TrafficMarkerLayout()
    markerDrag.reset()
    finishEditing()
    recent = [:]
    readings.clear()
  }

  func addMarker(startingAt row: HttpTransaction? = nil, editName: Bool = false) {
    finishEditing()
    focus(nil)
    let boundary = row.map { $0.sequenceNumber - 1 } ?? highWater
    if let existing = markers.first(where: { $0.after == boundary }) {
      if editName {
        editingMarkerID = existing.id
      }
      return
    }
    let name = String(localized: "Marker \(markers.count + 1)")
    let palette = LensIdentityColor.palette
    let color = palette.first { candidate in !markers.contains { $0.color == candidate } }
      ?? palette[markers.count % palette.count]
    let marker = Marker(after: boundary, time: row?.startTime ?? Date(), name: name, color: color)
    let index = markers.firstIndex { $0.after > boundary } ?? markers.endIndex
    markers.insert(marker, at: index)
    if editName {
      editingMarkerID = marker.id
      pendingMarkerID = marker.id
    }
    refreshMarkers()
  }

  func showsMarkerLines(in sort: TrafficSort) -> Bool {
    sort.supportsMarkers && focusedMarkerID == nil && layout.isOrdered
  }

  func markerLineHeight(at row: UUID, in sort: TrafficSort) -> CGFloat {
    showsMarkerLines(in: sort) && layout.entries[row] != nil ? TrafficMarkerLine.height : 0
  }

  func finishEditing(cancel: Bool = false) {
    let pending = pendingMarkerID
    editingMarkerID = nil
    pendingMarkerID = nil
    if cancel, let pending {
      removeMarker(pending)
    }
  }

  func rename(_ id: UUID, to name: String, whileTyping: Bool = false) {
    guard let index = markers.firstIndex(where: { $0.id == id }) else { return }
    let title = whileTyping ? name : name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard whileTyping || !title.isEmpty else { return }
    markers[index].name = String(title.prefix(100))
  }

  func setColor(_ color: LensIdentityColor, for id: UUID) {
    guard let index = markers.firstIndex(where: { $0.id == id }) else { return }
    markers[index].color = color
  }

  @discardableResult
  func moveMarker(_ id: UUID, startingAt row: HttpTransaction) -> Bool {
    let boundary = row.sequenceNumber - 1
    guard
      let index = markers.firstIndex(where: { $0.id == id }),
      !markers.contains(where: { $0.after == boundary }),
      rows.contains(where: { $0 === row })
    else { return false }
    var marker = markers.remove(at: index)
    marker.after = boundary
    marker.time = row.startTime
    markers.insert(marker, at: markers.firstIndex { $0.after > boundary } ?? markers.endIndex)
    refreshMarkers()
    return true
  }

  func removeMarker(_ id: UUID) {
    if editingMarkerID == id {
      finishEditing()
    }
    if focusedMarkerID == id {
      focusedMarkerID = nil
    }
    markers.removeAll { $0.id == id }
    refreshMarkers()
  }

  func focus(_ id: UUID?) {
    guard focusedMarkerID != id else { return }
    focusedMarkerID = id
    refreshMarkers()
  }

  private func refreshMarkers() {
    focusedRows = focusedMarkerID.map { segmentRows($0) }
    layout = TrafficMarkerLayout(rows: rows, markers: markers, newestFirst: newestFirst)
  }

  private func segmentRows(_ id: UUID) -> [HttpTransaction] {
    guard let i = markers.firstIndex(where: { $0.id == id }) else { return [] }
    let upper = i + 1 < markers.count ? markers[i + 1].after : Int.max
    return rows.filter { $0.sequenceNumber > markers[i].after && $0.sequenceNumber <= upper }
  }

  func segment(_ id: UUID) -> [HttpTransaction] {
    segmentRows(id).sorted { $0.sequenceNumber < $1.sequenceNumber }
  }

  func add(_ field: TrafficField, asColumn: Bool) {
    let existing = fields.first(where: { $0 == field }) ?? field
    if asColumn {
      guard !columns.contains(existing) else { return }
      columns.append(existing)
    } else {
      guard !watches.contains(existing) else { return }
      watches.append(existing)
      refreshWatch()
    }
  }

  func remove(_ field: TrafficField, column: Bool) {
    if column {
      columns.removeAll { $0 == field }
    } else {
      watches.removeAll { $0 == field }
      recent[field.id] = nil
    }
    if fields.isEmpty {
      readings.clear()
    }
  }

  private func refreshWatch(changedIDs: Set<UUID>? = nil) {
    let changes = changedIDs.map { ids in rows.filter { ids.contains($0.id) } }
    for field in watches {
      let previous = recent[field.id] ?? []
      let incremental = changedIDs.map { ids in !previous.contains { ids.contains($0.id) } } ?? false
      var pair: [HttpTransaction] = incremental ? previous : []
      let candidates = incremental ? (changes ?? []) : rows
      for row in candidates where row.completionTime != nil && field.matches(row) {
        if let last = pair.last, pair.count == 2, !Self.newer(row, last) {
          continue
        }
        pair.append(row)
        pair.sort { Self.newer($0, $1) }
        if pair.count > 2 {
          pair.removeLast()
        }
      }
      if !TrafficListProjection.sameRows(recent[field.id] ?? [], pair) {
        recent[field.id] = pair
      }
    }
  }

  private static func newer(_ lhs: HttpTransaction, _ rhs: HttpTransaction) -> Bool {
    if lhs.completionTime == rhs.completionTime {
      return lhs.sequenceNumber > rhs.sequenceNumber
    }
    return (lhs.completionTime ?? .distantPast) > (rhs.completionTime ?? .distantPast)
  }
}

extension HttpTransaction {
  var isTrafficError: Bool {
    connectionState == .failed || (statusCode ?? 0) >= 400
  }
}

struct TrafficArrivalSummary {
  private(set) var count = 0
  private(set) var errors = 0
  private(set) var firstError: UUID?

  init(rows: [HttpTransaction], after: Int) {
    for row in rows where row.sequenceNumber > after {
      count += 1
      if row.isTrafficError {
        errors += 1
        if firstError == nil {
          firstError = row.id
        }
      }
    }
  }
}

struct TrafficInterval {
  let start: Date
  let end: Date

  init(rows: [HttpTransaction], now: Date) {
    start = rows.map(\.startTime).min() ?? now
    end = rows.map { $0.completionTime ?? now }.max() ?? now
  }

  var duration: TimeInterval {
    max(0.001, end.timeIntervalSince(start))
  }

  func fraction(_ time: Date) -> Double {
    min(1, max(0, time.timeIntervalSince(start) / duration))
  }
}
