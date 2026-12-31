import Foundation
import Observation
import ProxyEngine
import SwiftUI

public struct TrafficSelection: Equatable, Sendable {
  public internal(set) var row: UUID?
  public internal(set) var isOpen = false
  var rows: TrafficListSelectionModel?
  var comparison: RequestPair?

  var isEmpty: Bool {
    row == nil && rows == nil
  }

  public var listedIDs: Set<UUID> {
    model.ids
  }

  var ids: Set<UUID> {
    model.ids.union(row.map { [$0] } ?? [])
  }

  var opened: UUID? {
    isOpen ? row : nil
  }

  var model: TrafficListSelectionModel {
    if let rows {
      return rows
    }
    var model = TrafficListSelectionModel()
    model.synchronize(with: row)
    return model
  }

  public func shown(in listed: some Collection<UUID>) -> TrafficSelection {
    var shown = self
    if let row, !listed.contains(row) {
      guard let comparison else { return TrafficSelection() }
      shown.row = comparison.newer
    }
    guard var several = rows else { return shown }
    several.prune(toListed: listed)
    guard several.ids.count > 1 else {
      let left = several.ids.first
      return TrafficSelection(row: left, isOpen: isOpen && left != nil)
    }
    shown.rows = several
    return shown
  }
}

extension TrafficSelection {
  public init(row: UUID?, isOpen: Bool) {
    self.init(row: row, isOpen: isOpen, rows: nil)
  }

  public init(row: UUID?, isOpen: Bool, among ids: Set<UUID>) {
    guard ids.count > 1 else {
      self.init(row: row, isOpen: isOpen)
      return
    }
    let row = isOpen ? row : nil
    self.init(row: row, isOpen: isOpen, rows: TrafficListSelectionModel(ids: ids, anchorID: row, cursorID: row))
  }
}

public struct TrafficPlace: Equatable, Sendable {
  struct Mark: Equatable {
    let id: UUID
    let number: Int
  }

  let latest: Mark
  var following: TrafficFollowing = .init()
  var firstRow: Mark?
  var keepsOpenedRowInSight = false
  public internal(set) var selection: TrafficSelection = .init()
  var selectedAt: UnitPoint?
  var bringsSelected = false
  var followingWithSelected: TrafficFollowing?

  @MainActor
  func offset(in capture: TrafficStore) -> Int? {
    for mark in [latest, firstRow].compactMap(\.self) {
      if let request = capture.transaction(byId: mark.id) {
        return request.sequenceNumber - mark.number
      }
    }
    return selection.ids.contains { capture.transaction(byId: $0) != nil } ? 0 : nil
  }

  func followingOpened(offset: Int) -> TrafficFollowing {
    var following = followingWithSelected ?? following
    following.numbersMoved(by: offset)
    return following
  }

  @MainActor
  func landing(
    in rows: [HttpTransaction],
    showing shown: TrafficSelection,
    offset: Int,
    latest: Int,
    inSight: Int,
  ) -> TrafficListLanding {
    var following = following
    following.numbersMoved(by: offset)
    if bringsSelected, let row = shown.row {
      if shown.isOpen {
        return .opening(row, at: selectedAt, from: followingOpened(offset: offset), latest: latest)
      }
      let isAmongNewest = rows.prefix(inSight).contains { $0.id == row }
      return isAmongNewest ? .init() : .scrolled(to: row, at: selectedAt, latest: latest)
    }
    let opened = shown.opened
    guard !following.isLive, opened != nil || !following.isHeld else { return TrafficListLanding(openedRow: opened) }
    var landing = TrafficListLanding(
      openedRow: opened,
      following: following,
      keepsOpenedRowInSight: keepsOpenedRowInSight && opened != nil,
    )
    if let opened, let selectedAt {
      landing.row = opened
      landing.anchor = selectedAt
    } else if let firstRow {
      let number = firstRow.number + offset
      landing.row = rows.min { abs($0.sequenceNumber - number) < abs($1.sequenceNumber - number) }?.id
    }
    return landing
  }
}

@MainActor
@Observable
public final class TrafficPlaces {
  private(set) var restorations = 0

  @ObservationIgnored private var places: [TrafficPage: TrafficPlace] = [:]
  @ObservationIgnored private var spaceID: UUID?
  @ObservationIgnored private var page: TrafficPage?
  @ObservationIgnored var now: (@MainActor (_ bringing: UUID?) -> TrafficPlace?)?

  public init() {
  }

  public func place(on page: TrafficPage) -> TrafficPlace? {
    self.page == page ? now?(nil) : places[page]
  }

  public func leave() {
    guard let page else { return }
    places[page] = now?(nil)
    self.page = nil
  }

  public func restore(_ place: TrafficPlace?, on page: TrafficPage) {
    leave()
    places[page] = place
    restorations += 1
  }

  public func bring(_ request: UUID, to page: TrafficPage) {
    restore(now?(request), on: page)
  }

  public func activate(spaceID: UUID) {
    guard self.spaceID != spaceID else { return }
    self.spaceID = spaceID
    places = [:]
  }

  func isDue(on page: TrafficPage) -> Bool {
    self.page != page
  }

  func arrive(at page: TrafficPage) -> TrafficPlace? {
    leave()
    self.page = page
    return places.removeValue(forKey: page)
  }
}
