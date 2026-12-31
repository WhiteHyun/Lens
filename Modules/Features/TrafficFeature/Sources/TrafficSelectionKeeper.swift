import ComposableArchitecture
import Foundation
import Observation
import ProxyEngine
import SwiftUI

@MainActor
@Observable
final class TrafficListSelection {
  struct DeletedPlace: Equatable {
    let above: UUID?
    let below: UUID?

    func row(by offset: Int, in listed: some Collection<UUID>) -> UUID? {
      let rows = offset < 0 ? [above, below] : [below, above]
      return rows.lazy.compactMap(\.self).first { listed.contains($0) }
    }
  }

  var model: TrafficListSelectionModel = .init() {
    didSet {
      if !model.ids.isEmpty {
        deletedPlace = nil
      }
    }
  }

  @ObservationIgnored var deletedPlace: DeletedPlace?

  func willDelete(_ ids: Set<UUID>, from listed: some RandomAccessCollection<UUID>) {
    guard !model.ids.isEmpty, model.ids.isSubset(of: ids) else { return }
    let topmost = listed.first(where: ids.contains)
    let row = [model.cursorID, topmost].lazy.compactMap(\.self).first(where: ids.contains)
    guard let row, let index = listed.firstIndex(of: row) else { return }
    deletedPlace = DeletedPlace(
      above: listed[..<index].last { !ids.contains($0) },
      below: listed[index...].dropFirst().first { !ids.contains($0) },
    )
  }
}

@MainActor
struct TrafficSelectionKeeper {
  let store: StoreOf<TrafficFeature>
  let capture: TrafficStore
  let placement: TrafficListPlacement
  let list: TrafficListSelection
  let latest: Int

  private var selected: TrafficSelection {
    let rows = list.model.ids.count > 1 ? list.model : nil
    return TrafficSelection(
      row: store.selectedTransactionId,
      isOpen: store.isDockOpen,
      rows: rows,
      comparison: store.comparison.flatMap { $0.ids == rows?.ids ? $0 : nil },
    )
  }

  func place(in rows: [HttpTransaction]) -> TrafficPlace? {
    guard let latest = capture.transactions.last else { return nil }
    var place = TrafficPlace(latest: TrafficPlace.Mark(latest))
    if !rows.isEmpty {
      let standing = placement.standing(in: rows.lazy.map(\.id))
      place.following = standing.following
      place.firstRow = standing.firstRow.flatMap(capture.transaction(byId:)).map(TrafficPlace.Mark.init)
      place.keepsOpenedRowInSight = standing.keepsOpenedRowInSight
      place.selectedAt = standing.openedAt
    }
    place.selection = store.hiddenSelection ?? selected
    if let hidden = place.selection.opened, !store.isDockOpen {
      place.bringsSelected = true
      place.selectedAt = placement.lastAnchor(ofOpenedRow: hidden)
      place.followingWithSelected = placement.lastFollowing(ofOpenedRow: hidden)
    }
    return place
  }

  func place(bringing request: UUID, from rows: [HttpTransaction]) -> TrafficPlace? {
    capture.transactions.last.map { latest in
      TrafficPlace(
        latest: TrafficPlace.Mark(latest),
        selection: TrafficSelection(row: request, isOpen: store.isDockOpen),
        selectedAt: placement.anchor(ofRowInSight: request, in: rows.lazy.map(\.id)),
        bringsSelected: true,
        followingWithSelected: placement.following,
      )
    }
  }

  func pageTurned(to rows: [HttpTransaction], place: TrafficPlace?) {
    let listed = rows.lazy.map(\.id)
    guard let place, let offset = place.offset(in: capture) else {
      let shown = selected.shown(in: listed)
      turnPage(to: rows, at: shown.opened.map(opening) ?? .init(), selecting: shown)
      return
    }
    let shown = place.selection.shown(in: listed)
    if let opened = place.selection.opened {
      placement.remember(opened, at: place.selectedAt, following: place.followingOpened(offset: offset))
    }
    turnPage(
      to: rows,
      at: place.landing(in: rows, showing: shown, offset: offset, latest: latest, inSight: placement.rowsInSight),
      selecting: shown,
      hiding: rest(of: place.selection, beside: shown),
    )
  }

  func pageTurned(to rows: [HttpTransaction], by link: UUID) {
    let isListed = rows.contains { $0.id == link }
    turnPage(to: rows, at: isListed ? .opening(link, at: nil, latest: latest) : .init(), selecting: .init())
  }

  private func turnPage(
    to rows: [HttpTransaction],
    at landing: TrafficListLanding,
    selecting shown: TrafficSelection,
    hiding hidden: TrafficSelection? = nil,
  ) {
    list.model = shown.model
    list.deletedPlace = nil
    if !rows.isEmpty {
      placement.land(at: landing)
    }
    store.send(.pageShown(selected: shown, hidden: hidden))
  }

  func rowsChanged(to rows: [HttpTransaction]) {
    let before = selected
    let whole = store.hiddenSelection ?? before
    guard !whole.isEmpty else { return }
    let shown = whole.shown(in: rows.lazy.map(\.id))
    guard shown != before || store.hiddenSelection != nil else { return }
    let hidden = rest(of: whole, beside: shown)
    guard shown != before || hidden != store.hiddenSelection else { return }
    if !before.isOpen, let row = shown.opened {
      placement.land(at: opening(row))
    }
    list.model = shown.model
    store.send(
      .listChanged(selected: shown, hidden: hidden),
      animation: before.isOpen && !shown.isOpen ? DetailPresentation.dockSpring : nil,
    )
  }

  private func opening(_ row: UUID) -> TrafficListLanding {
    .opening(
      row,
      at: placement.lastAnchor(ofOpenedRow: row),
      from: placement.lastFollowing(ofOpenedRow: row) ?? placement.following,
      latest: latest,
    )
  }

  private func rest(of whole: TrafficSelection, beside shown: TrafficSelection) -> TrafficSelection? {
    var whole = whole
    if whole.comparison != nil, let opened = shown.opened {
      whole.row = opened
    }
    let isWhole = whole.ids.allSatisfy { capture.transaction(byId: $0) != nil }
    let rest = isWhole ? whole : whole.shown(in: capture.transactions.lazy.map(\.id))
    return rest.isEmpty || rest == shown ? nil : rest
  }
}

extension TrafficPlace.Mark {
  @MainActor
  fileprivate init(_ request: HttpTransaction) {
    self.init(id: request.id, number: request.sequenceNumber)
  }
}
