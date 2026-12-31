import Foundation
import ProxyEngine
import SwiftUI

@MainActor
protocol BodyReader: AnyObject {
  func reading(of subject: BodySubject) -> BodyReading?
}

@MainActor
public final class BodyReadingPlaces {
  static let limit: Int = TrafficStore.mirrorBodyLimit

  private struct Left {
    var anchor: BodyAnchor
    var length: Int
    var wanted: BodyReadingPlace?
    var movement: Int
  }

  private struct Shown {
    var subject: BodySubject
    var endpoint: BodyEndpoint
    var left: (reading: BodyReading, movement: Int)?
  }

  private struct WeakReader {
    weak var reader: (any BodyReader)?
  }

  public var textGaveWay: (() -> Void)?

  private var left: [BodySubject: Left] = [:]
  private var modes: [BodySubject: ResponseBodyMode] = [:]
  private var shown: [BodyFindState.Half: Shown] = [:]
  private var readers: [BodySubject: WeakReader] = [:]
  private var rows: [UUID] = []
  private var movements: [BodyFindState.Half: Int] = [:]

  public init() {
  }

  func mode(for subject: BodySubject, of endpoint: BodyEndpoint) -> ResponseBodyMode {
    if
      let shown = shown[subject.part.half], shown.endpoint == endpoint,
      let mode = modes[shown.subject] {
      return mode
    }
    return modes[subject] ?? .pretty
  }

  func starts(for subject: BodySubject, of endpoint: BodyEndpoint) -> [(start: BodyOpeningPlan.Start, movement: Int)] {
    var own = [(start: BodyOpeningPlan.Start, movement: Int)]()
    if let reading = liveReading(of: subject) {
      let movement = movement(of: reading, in: subject.part.half)
      own.append((.left(reading.anchor, length: reading.text.length, wanted: reading.wantedNow), movement))
      own.append((.changed(reading), movement))
    } else if let left = left[subject] {
      own.append((.left(left.anchor, length: left.length, wanted: left.wanted), left.movement))
    }
    guard
      let shown = shown[subject.part.half], shown.subject != subject, shown.endpoint == endpoint,
      let before = liveReading(of: shown.subject).map({ ($0, movement(of: $0, in: subject.part.half)) }) ?? shown.left
    else { return own }
    let followed = (start: BodyOpeningPlan.Start.following(before.0), movement: before.1)
    if let first = own.first, first.movement >= followed.movement {
      return own + [followed]
    }
    return [followed] + own
  }

  private func liveReading(of subject: BodySubject) -> BodyReading? {
    readers[subject]?.reader?.reading(of: subject)
  }

  private func movement(of reading: BodyReading, in half: BodyFindState.Half) -> Int {
    reading.hasMoved ? movements[half, default: 0] + 1 : reading.movement
  }

  func didShow(_ subject: BodySubject, of endpoint: BodyEndpoint, in mode: ResponseBodyMode) {
    modes[subject] = mode == .raw ? .pretty : mode
    if shown[subject.part.half]?.subject != subject {
      shown[subject.part.half] = Shown(subject: subject, endpoint: endpoint)
    }
    rows.removeAll { $0 == subject.transactionID }
    rows.append(subject.transactionID)
    while rows.count > Self.limit {
      let row = rows.removeFirst()
      for part in [BodySubject.Part.request, .response, .modified] {
        let subject = BodySubject(transactionID: row, part: part)
        left[subject] = nil
        modes[subject] = nil
        readers[subject] = nil
      }
    }
  }

  func opened(_ subject: BodySubject, by reader: any BodyReader) {
    readers[subject] = WeakReader(reader: reader)
  }

  func leave(_ subject: BodySubject, _ reading: BodyReading, by reader: any BodyReader) {
    if readers[subject]?.reader === reader {
      readers[subject] = nil
    }
    let movement = movement(of: reading, in: subject.part.half)
    movements[subject.part.half] = max(movements[subject.part.half, default: 0], movement)
    if shown[subject.part.half]?.subject == subject {
      shown[subject.part.half]?.left = (reading, movement)
    }
    guard rows.contains(subject.transactionID) else { return }
    left[subject] = Left(
      anchor: reading.anchor,
      length: reading.text.length,
      wanted: reading.wantedNow,
      movement: movement,
    )
  }

  func letGoOfText(of subject: BodySubject) {
    if shown[subject.part.half]?.subject == subject {
      shown[subject.part.half] = nil
    }
  }

  public func forget(_ rows: Set<UUID>) {
    self.rows.removeAll(where: rows.contains)
    left = left.filter { !rows.contains($0.key.transactionID) }
    modes = modes.filter { !rows.contains($0.key.transactionID) }
    readers = readers.filter { !rows.contains($0.key.transactionID) }
    shown = shown.filter { !rows.contains($0.value.subject.transactionID) }
  }
}

extension BodyReading {
  fileprivate nonisolated var wantedNow: BodyReadingPlace? {
    hasMoved ? nil : wanted
  }
}

extension EnvironmentValues {
  @Entry public var bodyReadingPlaces: BodyReadingPlaces?
  @Entry public var isBodyInView: Bool = true
}
