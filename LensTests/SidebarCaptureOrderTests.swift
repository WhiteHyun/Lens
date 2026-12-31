import ComposableArchitecture
import Foundation
import Observation
import ProxyEngine
import Testing
@testable import Lens

@MainActor
struct SidebarCaptureOrderTests {
  private struct Traffic {
    var requests: [(device: TrafficClientID, app: TrafficClientApp?, host: String, count: Int)] = []

    var reading: SidebarCapture.Reading {
      var roster = TrafficClientRoster()
      var hosts = [String: Int]()
      for request in requests {
        for _ in 0 ..< request.count {
          roster.add(request.device, host: request.host, headers: [], app: request.app)
        }
        hosts[request.host, default: 0] += request.count
      }
      return SidebarCapture.Reading(
        requestCount: requests.reduce(0) { $0 + $1.count },
        roster: roster,
        hosts: hosts
          .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
          .map { SidebarCapture.Host(host: $0.key, count: $0.value) },
      )
    }
  }

  private static let phone: TrafficClientID = .device("192.0.2.10")
  private static let safari: TrafficClientApp = .init(name: "Safari", path: "/Applications/Safari.app")
  private static let figma: TrafficClientApp = .init(name: "Figma", path: "/Applications/Figma.app")

  @MainActor
  private final class Sidebar {
    let capture: SidebarCapture
    private let clock: TestClock = .init()

    init(_ requests: [(TrafficClientID, TrafficClientApp?, String, Int)]) {
      capture = SidebarCapture(clock: clock, interval: .milliseconds(500))
      read(requests)
    }

    private func read(_ requests: [(TrafficClientID, TrafficClientApp?, String, Int)]) {
      let reading = Traffic(requests: requests.map { (device: $0.0, app: $0.1, host: $0.2, count: $0.3) }).reading
      capture.captureChanged { reading }
    }

    func next(_ requests: [(TrafficClientID, TrafficClientApp?, String, Int)]) async {
      read(requests)
      await clock.advance(by: .milliseconds(500))
    }

    var hosts: [String] {
      capture.hosts.map { "\($0.host) \($0.count)" }
    }
  }

  @Test
  func `without the pointer on them the hosts come busiest first`() async {
    let sidebar = Sidebar([(Self.phone, nil, "a.test", 3), (Self.phone, nil, "b.test", 2)])
    #expect(sidebar.hosts == ["a.test 3", "b.test 2"])

    await sidebar.next([(Self.phone, nil, "a.test", 3), (Self.phone, nil, "b.test", 9), (Self.phone, nil, "c.test", 5)])
    #expect(sidebar.hosts == ["b.test 9", "c.test 5", "a.test 3"])
    sidebar.capture.cancel()
  }

  @Test
  func `under the pointer only the counts change, and a new host comes last`() async {
    let sidebar = Sidebar([(Self.phone, nil, "a.test", 3), (Self.phone, nil, "b.test", 2)])
    sidebar.capture.holdOrder()

    await sidebar.next([(Self.phone, nil, "a.test", 3), (Self.phone, nil, "b.test", 9), (Self.phone, nil, "c.test", 20)])
    #expect(sidebar.hosts == ["a.test 3", "b.test 9", "c.test 20"])
    await sidebar.next([
      (Self.phone, nil, "a.test", 3),
      (Self.phone, nil, "b.test", 9),
      (Self.phone, nil, "c.test", 20),
      (Self.phone, nil, "d.test", 40),
    ])
    #expect(sidebar.hosts == ["a.test 3", "b.test 9", "c.test 20", "d.test 40"])

    sidebar.capture.releaseOrder()
    #expect(sidebar.hosts == ["d.test 40", "c.test 20", "b.test 9", "a.test 3"])
    sidebar.capture.cancel()
  }

  @Test
  func `devices, apps and the hosts under them hold their places too`() async {
    let sidebar = Sidebar([
      (.thisMac, Self.safari, "a.test", 4),
      (.thisMac, Self.safari, "b.test", 3),
      (.thisMac, Self.figma, "a.test", 2),
      (Self.phone, nil, "a.test", 5),
      (Self.phone, nil, "b.test", 1),
    ])
    let capture = sidebar.capture
    func places() -> [[String]] {
      [
        capture.devices.map(\.id.rawValue),
        capture.apps(of: .thisMac).map(\.app.name),
        capture.hosts(of: .thisMac, app: Self.safari.id).map(\.host),
        capture.hosts(of: Self.phone).map(\.host),
      ]
    }
    let before = places()
    #expect(before == [
      [TrafficClientID.thisMac.rawValue, Self.phone.rawValue],
      ["Safari", "Figma"],
      ["a.test", "b.test"],
      ["a.test", "b.test"],
    ])

    capture.holdOrder()
    await sidebar.next([
      (.thisMac, Self.safari, "a.test", 4),
      (.thisMac, Self.safari, "b.test", 30),
      (.thisMac, Self.figma, "a.test", 50),
      (Self.phone, nil, "a.test", 5),
      (Self.phone, nil, "b.test", 200),
    ])
    #expect(places() == before)
    #expect(capture.hosts(of: Self.phone).map(\.count) == [5, 200])

    capture.releaseOrder()
    #expect(places() == [
      [Self.phone.rawValue, TrafficClientID.thisMac.rawValue],
      ["Figma", "Safari"],
      ["b.test", "a.test"],
      ["b.test", "a.test"],
    ])
    capture.cancel()
  }

  @Test
  func `this Mac's simulators hold their places under it`() async {
    func shop(on udid: String) -> TrafficClientApp {
      TrafficClientApp(name: "Shop", path: "/Shop.app", simulator: TrafficSimulator(udid: udid, name: "iPhone \(udid)"))
    }
    let sidebar = Sidebar([
      (.simulator("A"), shop(on: "A"), "a.test", 3),
      (.simulator("B"), shop(on: "B"), "a.test", 2),
      (.thisMac, Self.safari, "a.test", 1),
    ])
    let capture = sidebar.capture
    #expect(capture.devices.map(\.requestCount) == [6])
    #expect(capture.simulators.map { "\($0.name) \($0.requestCount)" } == ["iPhone A 3", "iPhone B 2"])
    #expect(capture.apps(of: .thisMac).map(\.app.name) == ["Safari"])
    #expect(capture.apps(of: .simulator("B")).map(\.app.name) == ["Shop"])
    #expect(capture.hosts(of: .simulator("B"), app: "/Shop.app").map(\.count) == [2])

    capture.holdOrder()
    await sidebar.next([
      (.simulator("A"), shop(on: "A"), "a.test", 3),
      (.simulator("B"), shop(on: "B"), "a.test", 20),
    ])
    #expect(capture.simulators.map(\.requestCount) == [3, 20])
    capture.releaseOrder()
    #expect(capture.simulators.map(\.requestCount) == [20, 3])
    capture.cancel()
  }

  @Test
  func `the order moves again only when the last pointer hold is gone`() async {
    let sidebar = Sidebar([(Self.phone, nil, "a.test", 3), (Self.phone, nil, "b.test", 2)])
    sidebar.capture.holdOrder()
    sidebar.capture.holdOrder()
    await sidebar.next([(Self.phone, nil, "a.test", 3), (Self.phone, nil, "b.test", 9)])

    sidebar.capture.releaseOrder()
    #expect(sidebar.hosts == ["a.test 3", "b.test 9"])
    sidebar.capture.releaseOrder()
    #expect(sidebar.hosts == ["b.test 9", "a.test 3"])
    sidebar.capture.cancel()
  }

  @Test
  func `a host cleared under the pointer comes back as a new one`() async {
    let sidebar = Sidebar([(Self.phone, nil, "a.test", 3), (Self.phone, nil, "b.test", 2)])
    sidebar.capture.holdOrder()
    await sidebar.next([])
    #expect(sidebar.hosts.isEmpty)

    await sidebar.next([(Self.phone, nil, "c.test", 1)])
    await sidebar.next([(Self.phone, nil, "c.test", 1), (Self.phone, nil, "a.test", 7)])
    #expect(sidebar.hosts == ["c.test 1", "a.test 7"])

    sidebar.capture.releaseOrder()
    #expect(sidebar.hosts == ["a.test 7", "c.test 1"])
    sidebar.capture.cancel()
  }

  @Test
  func `counts that change no place aren't a change of order`() async {
    let sidebar = Sidebar([(Self.phone, nil, "a.test", 3), (Self.phone, nil, "b.test", 2)])
    let moves = LockIsolated(0)
    withObservationTracking {
      _ = sidebar.capture.order
    } onChange: {
      moves.withValue { $0 += 1 }
    }
    await sidebar.next([(Self.phone, nil, "a.test", 30), (Self.phone, nil, "b.test", 20)])
    #expect(sidebar.hosts == ["a.test 30", "b.test 20"])
    #expect(moves.value == 0)
    sidebar.capture.cancel()
  }
}
