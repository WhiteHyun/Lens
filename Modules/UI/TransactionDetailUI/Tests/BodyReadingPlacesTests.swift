import Foundation
import ProxyEngine
import Testing
@testable import TransactionDetailUI

@MainActor
struct BodyReadingPlacesTests {
  private let places: BodyReadingPlaces = .init()
  private let users: BodyEndpoint = .init(part: .response, host: "api.example.com", route: "GET /users/:id")
  private let orders: BodyEndpoint = .init(part: .response, host: "api.example.com", route: "GET /orders/:id")

  @Test
  func `a call to the same endpoint follows the body on show`() {
    let reader = open(1, of: users)
    reader.scroll(to: 6)
    #expect(starts(2, of: users) == [.following(row: 1, offset: 6)])
    let elsewhere = BodyEndpoint(part: .response, host: "other.example.com", route: users.route)
    #expect(starts(2, of: elsewhere).isEmpty)
    #expect(starts(2, of: orders).isEmpty)
    #expect(starts(2, of: BodyEndpoint(part: .request, host: users.host, route: users.route), part: .request).isEmpty)
  }

  @Test
  func `a row whose own body has changed starts from what is on show`() {
    let reader = open(1, of: users)
    reader.scroll(to: 6)
    #expect(starts(1, of: users) == [.left(offset: 6), .changed(offset: 6)])
  }

  @Test
  func `a row without a body in between changes nothing`() {
    let reader = open(1, of: users)
    reader.scroll(to: 6)
    reader.leave()
    #expect(starts(2, of: users) == [.following(row: 1, offset: 6)])
  }

  @Test
  func `a row read before opens where it was left`() {
    let first = open(1, of: users)
    first.scroll(to: 6)
    first.leave()
    open(2, of: orders).leave()
    #expect(starts(1, of: users) == [.left(offset: 6)])
  }

  @Test
  func `the newer movement of the reader's wins`() {
    let first = open(1, of: users)
    first.scroll(to: 6)
    let movement = starts(2, of: users, movements: true).first?.movement ?? -1
    first.leave()
    let second = open(2, of: users, at: 6, movement: movement)
    #expect(starts(1, of: users) == [.left(offset: 6), .following(row: 2, offset: 6)])
    second.scroll(to: 9)
    #expect(starts(1, of: users) == [.following(row: 2, offset: 9), .left(offset: 6)])
  }

  @Test
  func `the places of the last 20 rows are kept`() {
    for row in 1 ... BodyReadingPlaces.limit + 1 {
      let reader = open(row, of: orders)
      reader.scroll(to: row)
      reader.leave()
    }
    #expect(BodyReadingPlaces.limit == 20)
    #expect(starts(1, of: users).isEmpty)
    #expect(starts(2, of: users) == [.left(offset: 2)])
    #expect(starts(21, of: users) == [.left(offset: 21)])
  }

  @Test
  func `nothing is left of a row that is gone for good, nor of its text`() {
    let kept = open(1, of: users)
    kept.scroll(to: 3)
    kept.leave()
    let secret = open(2, of: users)
    secret.scroll(to: 6)
    secret.leave()
    #expect(starts(4, of: users) == [.following(row: 2, offset: 6)])

    places.forget([subject(2).transactionID, subject(3).transactionID])
    #expect(starts(4, of: users).isEmpty)
    #expect(starts(2, of: users).isEmpty)
    #expect(starts(1, of: users) == [.left(offset: 3)])
    #expect(places.mode(for: subject(2), of: users) == .pretty)
  }

  @Test
  func `Preview is the endpoint's and Raw is one row's`() {
    places.didShow(subject(1), of: users, in: .preview)
    #expect(places.mode(for: subject(2), of: users) == .preview)
    #expect(places.mode(for: subject(2), of: orders) == .pretty)

    places.didShow(subject(2), of: users, in: .raw)
    #expect(places.mode(for: subject(3), of: users) == .pretty)
    #expect(places.mode(for: subject(2), of: users) == .pretty)
  }

  @Test
  func `the two versions of a changed response are read as two calls of its endpoint`() {
    let changed = open(1, of: users, part: .modified)
    changed.scroll(to: 6)
    #expect(starts(1, of: users) == [.following(row: 1, offset: 6)])
    #expect(starts(2, of: users) == [.following(row: 1, offset: 6)])
    places.didShow(changed.subject, of: users, in: .preview)
    #expect(places.mode(for: subject(1), of: users) == .preview)
    #expect(places.mode(for: subject(2), of: users) == .preview)

    changed.leave()
    let original = open(1, of: users, at: 6)
    original.scroll(to: 9)
    #expect(starts(1, of: users, part: .modified).first == .following(row: 1, offset: 9))
  }

  @Test
  func `calls of one endpoint differ only in the ids of their path`() throws {
    let first = try BodyEndpoint(transaction("https://API.example.com/users/12?page=1"), part: .response)
    #expect(try BodyEndpoint(transaction("https://api.example.com/users/94?page=2"), part: .response) == first)
    #expect(try BodyEndpoint(transaction("https://api.example.com/users/12"), part: .request) != first)
    #expect(try BodyEndpoint(transaction("https://api.example.com/users/12/orders"), part: .response) != first)
    #expect(try BodyEndpoint(transaction("https://api.example.com:8443/users/12"), part: .response) != first)
    #expect(try BodyEndpoint(transaction("https://api.example.com/users/12", method: "PUT"), part: .response) != first)
  }

  private final class Reader: BodyReader {
    let subject: BodySubject
    let places: BodyReadingPlaces
    var value: BodyReading

    init(_ subject: BodySubject, _ places: BodyReadingPlaces, _ value: BodyReading) {
      self.subject = subject
      self.places = places
      self.value = value
    }

    func reading(of subject: BodySubject) -> BodyReading? {
      subject == self.subject ? value : nil
    }

    func scroll(to offset: Int) {
      value.anchor.offset = offset
    }

    func leave() {
      places.leave(subject, value, by: self)
    }
  }

  private enum Start: Equatable {
    case left(offset: Int)
    case changed(offset: Int)
    case following(row: Int, offset: Int)
  }

  private func subject(_ row: Int, part: BodySubject.Part = .response) -> BodySubject {
    BodySubject(transactionID: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(row))), part: part)
  }

  private func open(
    _ row: Int,
    of endpoint: BodyEndpoint,
    part: BodySubject.Part = .response,
    at offset: Int = 0,
    movement: Int = 0,
  ) -> Reader {
    let anchor = BodyAnchor(offset: offset)
    let reader = Reader(
      subject(row, part: part),
      places,
      BodyReading(text: BodyText("\(row)"), anchor: anchor, opened: anchor, movement: movement),
    )
    places.didShow(reader.subject, of: endpoint, in: .pretty)
    places.opened(reader.subject, by: reader)
    return reader
  }

  private func starts(_ row: Int, of endpoint: BodyEndpoint, part: BodySubject.Part = .response) -> [Start] {
    places.starts(for: subject(row, part: part), of: endpoint).map { start, _ in
      switch start {
      case let .left(anchor, _, _): .left(offset: anchor.offset)
      case let .changed(reading): .changed(offset: reading.anchor.offset)
      case let .following(reading): .following(row: Int(reading.text.string) ?? 0, offset: reading.anchor.offset)
      }
    }
  }

  private func starts(
    _ row: Int,
    of endpoint: BodyEndpoint,
    movements _: Bool,
  ) -> [(start: BodyOpeningPlan.Start, movement: Int)] {
    places.starts(for: subject(row), of: endpoint)
  }

  private func transaction(_ address: String, method: String = "GET") throws -> HttpTransaction {
    let url = try #require(URL(string: address))
    return HttpTransaction(
      sequenceNumber: 1,
      method: method,
      url: url,
      host: url.host ?? "",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
  }
}
