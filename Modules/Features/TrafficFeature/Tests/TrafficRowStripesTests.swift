import Testing
@testable import TrafficFeature

struct TrafficRowStripesTests {
  private static func shades(_ stripes: TrafficRowStripes) -> [Bool] {
    (0 ..< stripes.rowCount).map(stripes.isShaded(at:))
  }

  @Test
  func `newest first counts from the bottom, so the oldest row is plain`() {
    let stripes = TrafficRowStripes(rowCount: 5, sort: .newestFirst)

    #expect(stripes.countsFromBottom)
    #expect(Self.shades(stripes) == [false, true, false, true, false])
  }

  @Test
  func `a request arriving on top leaves every row's shade as it was`() {
    let before = Self.shades(TrafficRowStripes(rowCount: 4, sort: .newestFirst))
    let after = Self.shades(TrafficRowStripes(rowCount: 5, sort: .newestFirst))

    #expect(Array(after.dropFirst()) == before)
  }

  @Test
  func `capture order newest first counts from the bottom too`() {
    let sort = TrafficSort(column: .sequenceNumber, ascending: false)

    #expect(TrafficRowStripes(rowCount: 3, sort: sort).countsFromBottom)
  }

  @Test
  func `oldest first counts from the top, where nothing arrives`() {
    let stripes = TrafficRowStripes(rowCount: 4, sort: TrafficSort(column: .time, ascending: true))

    #expect(!stripes.countsFromBottom)
    #expect(Self.shades(stripes) == [false, true, false, true])

    let longer = TrafficRowStripes(rowCount: 5, sort: TrafficSort(column: .time, ascending: true))
    #expect(Array(Self.shades(longer).prefix(4)) == Self.shades(stripes))
  }

  @Test
  func `other orders count from the top`() {
    for column in [TrafficTableColumnID.duration, .status, .path, .size] {
      #expect(!TrafficRowStripes(rowCount: 2, sort: TrafficSort(column: column, ascending: false)).countsFromBottom)
    }
  }

  @Test
  func `an empty or one-row list has no shaded row`() {
    #expect(Self.shades(TrafficRowStripes(rowCount: 0, sort: .newestFirst)).isEmpty)
    #expect(Self.shades(TrafficRowStripes(rowCount: 1, sort: .newestFirst)) == [false])
  }
}
