
struct PageHistory<Place: Equatable>: Equatable {
  static var limit: Int {
    50
  }

  private(set) var back: [Place] = []
  private(set) var forward: [Place] = []

  mutating func left(_ place: Place) {
    forward = []
    guard place != back.last else { return }
    back.append(place)
    if back.count > Self.limit {
      back.removeFirst(back.count - Self.limit)
    }
  }

  mutating func goBack(from place: Place) -> Place? {
    guard let next = back.popLast() else { return nil }
    forward.append(place)
    return next
  }

  mutating func goForward(from place: Place) -> Place? {
    guard let next = forward.popLast() else { return nil }
    back.append(place)
    return next
  }

  mutating func remove(_ place: Place, from here: Place) {
    back = Self.steps(back, without: place, to: here)
    forward = Self.steps(forward, without: place, to: here)
  }

  private static func steps(_ places: [Place], without gone: Place, to here: Place) -> [Place] {
    var kept = [Place]()
    for place in places where place != gone && place != kept.last {
      kept.append(place)
    }
    if kept.last == here {
      kept.removeLast()
    }
    return kept
  }
}
