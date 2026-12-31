import Testing
@testable import Lens

@MainActor
struct PageHistoryTests {
  @Test
  func `back and forward lead through the places in order`() {
    var history = PageHistory<String>()
    history.left("Traffic")
    history.left("Rules")

    let first = history.goBack(from: "Sessions")
    #expect(first == "Rules")
    let second = history.goBack(from: "Rules")
    #expect(second == "Traffic")
    let third = history.goBack(from: "Traffic")
    #expect(third == nil)

    let next = history.goForward(from: "Traffic")
    #expect(next == "Rules")
    let last = history.goForward(from: "Rules")
    #expect(last == "Sessions")
    let none = history.goForward(from: "Sessions")
    #expect(none == nil)
    #expect(history.back == ["Traffic", "Rules"])
  }

  @Test
  func `a place comes back as it was left the last time`() {
    var history = PageHistory<String>()
    history.left("Traffic, row 1")
    _ = history.goBack(from: "Rules")
    _ = history.goForward(from: "Traffic, row 2")
    let place = history.goBack(from: "Rules")
    #expect(place == "Traffic, row 2")
  }

  @Test
  func `going somewhere new drops the places ahead`() {
    var history = PageHistory<String>()
    history.left("Traffic")
    history.left("Rules")
    _ = history.goBack(from: "Sessions")
    #expect(history.forward == ["Sessions"])

    history.left("Rules")
    #expect(history.back == ["Traffic", "Rules"])
    #expect(history.forward.isEmpty)
  }

  @Test
  func `one place left twice is one step`() {
    var history = PageHistory<String>()
    history.left("Traffic")
    history.left("Traffic")
    #expect(history.back == ["Traffic"])
  }

  @Test
  func `nothing leads to a place that is gone, nor to where someone is`() {
    var history = PageHistory<String>()
    history.left("A")
    history.left("B")
    history.left("A")
    history.left("C")
    _ = history.goBack(from: "D")
    history.remove("B", from: "C")
    #expect(history.back == ["A"])
    #expect(history.forward == ["D"])

    history.remove("D", from: "A")
    #expect(history.back.isEmpty)
    #expect(history.forward.isEmpty)
  }

  @Test
  func `fifty places are kept, and the oldest go`() {
    var history = PageHistory<Int>()
    for place in 0 ..< 60 {
      history.left(place)
    }
    #expect(history.back == Array(10 ..< 60))

    var here = 60
    while let place = history.goBack(from: here) {
      here = place
    }
    #expect(here == 10)
    #expect(history.forward.count == 50)
  }
}
