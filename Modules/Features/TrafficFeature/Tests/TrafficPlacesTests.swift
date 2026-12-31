import CustomDump
import Dependencies
import Foundation
import SwiftUI
import Testing
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct TrafficPlacesTests {
  private let places: TrafficPlaces = .init()
  private let all: TrafficPage = .wholeCapture
  private let host: TrafficPage = .init(host: "api.example.test")

  private func stand(at place: TrafficPlace) {
    places.now = { request in
      var place = place
      if let request {
        place.selection = TrafficSelection(row: request, isOpen: true)
      }
      return place
    }
  }

  private func place(_ number: Int) -> TrafficPlace {
    TrafficPlace(latest: TrafficPlace.Mark(id: UUID(number), number: number))
  }

  @Test
  func `each page comes back to the place it was left at`() {
    #expect(places.isDue(on: all))
    #expect(places.arrive(at: all) == nil)
    #expect(!places.isDue(on: all))
    stand(at: place(1))
    #expect(places.place(on: all) == place(1))

    #expect(places.arrive(at: host) == nil)
    stand(at: place(2))
    #expect(places.place(on: all) == place(1))

    #expect(places.arrive(at: all) == place(1))
    #expect(places.place(on: host) == place(2))
  }

  @Test
  func `a page keeps the place it had when it was left`() {
    _ = places.arrive(at: all)
    stand(at: place(1))
    places.leave()
    stand(at: place(2))
    places.leave()

    #expect(places.isDue(on: all))
    #expect(places.arrive(at: all) == place(1))
  }

  @Test
  func `a place can be asked for on the page that is on screen`() {
    _ = places.arrive(at: all)
    stand(at: place(1))

    places.restore(place(2), on: all)
    #expect(places.restorations == 1)
    #expect(places.isDue(on: all))
    #expect(places.arrive(at: all) == place(2))
  }

  @Test
  func `a request is brought to a page wherever that was left`() {
    _ = places.arrive(at: host)
    stand(at: place(1))
    _ = places.arrive(at: all)
    stand(at: place(2))

    places.bring(UUID(7), to: host)

    #expect(places.place(on: all) == place(2))
    var brought = place(2)
    brought.selection = TrafficSelection(row: UUID(7), isOpen: true)
    #expect(places.arrive(at: host) == brought)
  }

  @Test
  func `another Space forgets where someone was in the last one`() {
    places.activate(spaceID: UUID(1))
    _ = places.arrive(at: all)
    stand(at: place(1))
    places.leave()

    places.activate(spaceID: UUID(1))
    #expect(places.place(on: all) == place(1))
    places.activate(spaceID: UUID(2))
    #expect(places.place(on: all) == nil)
  }
}

@MainActor
struct TrafficPlaceTests {
  private let capture: TrafficStore = .init()
  private let away: TrafficFollowing = {
    var following = TrafficFollowing()
    following.scrolled(toNewest: false, latest: 5)
    return following
  }()

  init() {
    record(1 ... 5)
  }

  private func record(_ numbers: ClosedRange<Int>, movedOnBy offset: Int = 0) {
    for number in numbers {
      capture.capture(HttpTransaction(
        id: UUID(number),
        sequenceNumber: number + offset,
        method: "GET",
        url: URL(string: "https://api.example.test/\(number)")!,
        host: "api.example.test",
        requestHeaders: [],
        requestBody: nil,
        requestSize: 0,
        isHTTPS: true,
      ))
    }
  }

  private func mark(_ number: Int) -> TrafficPlace.Mark {
    TrafficPlace.Mark(id: UUID(number), number: number)
  }

  private var rows: [HttpTransaction] {
    capture.transactions.reversed()
  }

  private func landing(
    _ place: TrafficPlace,
    opened: UUID? = nil,
    selected: UUID? = nil,
    offset: Int = 0,
    inSight: Int = 10,
  ) -> TrafficListLanding {
    place.landing(
      in: rows,
      showing: TrafficSelection(row: opened ?? selected, isOpen: opened != nil),
      offset: offset,
      latest: capture.transactions.last?.sequenceNumber ?? 0,
      inSight: inSight,
    )
  }

  @Test
  func `a place goes with the capture it was in`() {
    let place = TrafficPlace(latest: mark(5), following: away, firstRow: mark(3))
    #expect(place.offset(in: capture) == 0)

    capture.deleteTransactions(ids: [UUID(5)])
    #expect(place.offset(in: capture) == 0)

    capture.clearAll()
    record(6 ... 9)
    #expect(place.offset(in: capture) == nil)
  }

  @Test
  func `requests that Undo has brought back in front move the place on`() {
    capture.clearAll()
    record(1 ... 5, movedOnBy: 20)
    let place = TrafficPlace(latest: mark(5), following: away, firstRow: mark(3))
    #expect(place.offset(in: capture) == 20)

    let landing = landing(place, offset: 20)
    #expect(landing.row == UUID(3))
    #expect(landing.following.since == 25)
  }

  @Test
  func `a list that followed the newest requests follows them again`() {
    let place = TrafficPlace(latest: mark(5))
    record(6 ... 9)
    expectNoDifference(landing(place), TrafficListLanding())
  }

  @Test
  func `a list that was scrolled away starts with the first row it showed, or the nearest one left`() {
    let place = TrafficPlace(latest: mark(5), following: away, firstRow: mark(3))
    expectNoDifference(landing(place), TrafficListLanding(following: away, row: UUID(3)))

    capture.deleteTransactions(ids: [UUID(3), UUID(4)])
    #expect(landing(place).row == UUID(2))
  }

  @Test
  func `the open request stands where it stood`() {
    let place = TrafficPlace(
      latest: mark(5),
      following: away,
      firstRow: mark(5),
      keepsOpenedRowInSight: true,
      selection: TrafficSelection(row: UUID(2), isOpen: true),
      selectedAt: UnitPoint(x: 0, y: 0.75),
    )
    expectNoDifference(landing(place, opened: UUID(2)), TrafficListLanding(
      openedRow: UUID(2),
      following: away,
      keepsOpenedRowInSight: true,
      row: UUID(2),
      anchor: UnitPoint(x: 0, y: 0.75),
    ))
    expectNoDifference(landing(place), TrafficListLanding(following: away, row: UUID(5)))
  }

  @Test
  func `a list that only its open request held still follows the newest again without it`() {
    var held = TrafficFollowing()
    held.requestOpened(latest: 5)
    let place = TrafficPlace(
      latest: mark(5),
      following: held,
      firstRow: mark(5),
      selection: TrafficSelection(row: UUID(2), isOpen: true),
      selectedAt: .top,
    )
    #expect(landing(place, opened: UUID(2)).row == UUID(2))
    expectNoDifference(landing(place), TrafficListLanding())
  }

  @Test
  func `an open request that something was hiding opens where it stood before`() {
    let place = TrafficPlace(
      latest: mark(5),
      selection: TrafficSelection(row: UUID(2), isOpen: true),
      selectedAt: UnitPoint(x: 0, y: 0.5),
      bringsSelected: true,
    )
    expectNoDifference(
      landing(place, opened: UUID(2)),
      .opening(UUID(2), at: UnitPoint(x: 0, y: 0.5), latest: 5),
    )
    expectNoDifference(landing(place), TrafficListLanding())
  }

  @Test
  func `with that request the list goes on as before it was hidden`() {
    let place = TrafficPlace(
      latest: mark(5),
      selection: TrafficSelection(row: UUID(2), isOpen: true),
      bringsSelected: true,
      followingWithSelected: away,
    )
    #expect(landing(place, opened: UUID(2)).following == away)
    #expect(landing(place, opened: UUID(2), offset: 20).following.since == 25)
    expectNoDifference(landing(place), TrafficListLanding())
  }

  @Test
  func `a request that is brought to a page is in sight there with the dock closed`() {
    let place = TrafficPlace(
      latest: mark(5),
      selection: TrafficSelection(row: UUID(2), isOpen: false),
      selectedAt: UnitPoint(x: 0, y: 0.5),
      bringsSelected: true,
    )
    expectNoDifference(landing(place, selected: UUID(2), inSight: 4), TrafficListLanding())
    expectNoDifference(
      landing(place, selected: UUID(2), inSight: 3),
      TrafficListLanding(following: away, row: UUID(2), anchor: UnitPoint(x: 0, y: 0.5)),
    )
    expectNoDifference(landing(place, inSight: 3), TrafficListLanding())
  }
}
