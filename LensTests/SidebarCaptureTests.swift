import ComposableArchitecture
import Foundation
import Observation
import ProxyEngine
import SwiftUI
import Testing
import ThemeUI
@testable import Lens

@MainActor
struct SidebarCaptureTests {
  private static let interval: Duration = .milliseconds(500)

  @MainActor
  private final class Source {
    var requestCount = 0
    private(set) var reads = 0

    func read() -> SidebarCapture.Reading {
      reads += 1
      return SidebarCapture.Reading(requestCount: requestCount)
    }
  }

  @Test
  func `a change after a quiet spell is read at once`() {
    let source = Source()
    let capture = SidebarCapture(clock: TestClock(), interval: Self.interval)
    source.requestCount = 3

    capture.captureChanged(read: source.read)

    #expect(capture.requestCount == 3)
    capture.cancel()
  }

  @Test
  func `a burst is read once more, when the interval ends`() async {
    let clock = TestClock()
    let source = Source()
    let capture = SidebarCapture(clock: clock, interval: Self.interval)

    for count in 1 ... 40 {
      source.requestCount = count
      capture.captureChanged(read: source.read)
    }
    #expect(source.reads == 1)
    #expect(capture.requestCount == 1)

    await clock.advance(by: Self.interval)
    #expect(source.reads == 2)
    #expect(capture.requestCount == 40)
    capture.cancel()
  }

  @Test
  func `a burst that goes on is read once per interval`() async {
    let clock = TestClock()
    let source = Source()
    let capture = SidebarCapture(clock: clock, interval: Self.interval)

    for round in 1 ... 4 {
      for count in 1 ... 10 {
        source.requestCount = round * 100 + count
        capture.captureChanged(read: source.read)
      }
      await clock.advance(by: Self.interval)
      #expect(capture.requestCount == round * 100 + 10)
    }

    #expect(source.reads == 5)
    capture.cancel()
  }

  @Test
  func `nothing is read while the capture is quiet`() async {
    let clock = TestClock()
    let source = Source()
    let capture = SidebarCapture(clock: clock, interval: Self.interval)
    capture.captureChanged(read: source.read)

    await clock.advance(by: Self.interval * 4)
    #expect(source.reads == 1)

    source.requestCount = 7
    capture.captureChanged(read: source.read)
    #expect(capture.requestCount == 7)
    capture.cancel()
  }

  @Test
  func `a reading that lists the same doesn't draw the sidebar again`() async {
    let clock = TestClock()
    let source = Source()
    let capture = SidebarCapture(clock: clock, interval: Self.interval)
    source.requestCount = 5
    capture.captureChanged(read: source.read)

    let redraws = LockIsolated(0)
    withObservationTracking {
      _ = capture.requestCount
    } onChange: {
      redraws.withValue { $0 += 1 }
    }
    capture.captureChanged(read: source.read)
    await clock.advance(by: Self.interval)

    #expect(source.reads == 2)
    #expect(redraws.value == 0)
    capture.cancel()
  }

  @Test
  func `removed requests are read at once, inside the interval`() async {
    let clock = TestClock()
    let source = Source()
    let capture = SidebarCapture(clock: clock, interval: Self.interval)
    source.requestCount = 40
    capture.captureChanged(read: source.read)

    source.requestCount = 0
    capture.captureChanged(removedRequests: true, read: source.read)
    #expect(capture.requestCount == 0)
    #expect(source.reads == 2)

    source.requestCount = 2
    capture.captureChanged(read: source.read)
    #expect(capture.requestCount == 0)
    await clock.advance(by: Self.interval)
    #expect(capture.requestCount == 2)
    #expect(source.reads == 3)
    capture.cancel()
  }

  @Test
  func `stopping reads a change that was waiting, and nothing after it`() async {
    let clock = TestClock()
    let source = Source()
    let capture = SidebarCapture(clock: clock, interval: Self.interval)
    for count in 1 ... 40 {
      source.requestCount = count
      capture.captureChanged(read: source.read)
    }
    #expect(capture.requestCount == 1)

    capture.cancel()
    #expect(capture.requestCount == 40)
    #expect(source.reads == 2)

    await clock.advance(by: Self.interval * 2)
    #expect(source.reads == 2)

    source.requestCount = 41
    capture.captureChanged(read: source.read)
    #expect(capture.requestCount == 41)
    capture.cancel()
  }

  @Test
  func `a reading takes the store's count, devices and hosts`() async throws {
    let store = TrafficStore()
    for (index, host) in ["api.example.com", "api.example.com", "cdn.example.com"].enumerated() {
      try store.recordNewRequest(
        id: UUID(),
        method: "GET",
        url: #require(URL(string: "https://\(host)/items/\(index)")),
        host: host,
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: Date(),
        clientAddress: "127.0.0.1",
      )
    }
    for _ in 0 ..< 200 where store.transactions.count < 3 {
      try await Task.sleep(for: .milliseconds(10))
    }

    let reading = SidebarCapture.Reading(store)

    #expect(reading.requestCount == 3)
    #expect(reading.roster.client(.thisMac)?.requestCount == 3)
    #expect(reading.roster.hosts(of: .thisMac).map(\.host) == ["api.example.com", "cdn.example.com"])
    #expect(reading.hosts == [
      SidebarCapture.Host(host: "api.example.com", count: 2),
      SidebarCapture.Host(host: "cdn.example.com", count: 1),
    ])
  }
}

@MainActor
struct SidebarCaptureInteractionTests {
  @Test
  func `a collapsed group indicates only a filter below it on the selected path`() {
    let mac = SidebarCaptureGroup.device(.thisMac)
    let safari = SidebarCaptureGroup.app(.thisMac, "com.apple.Safari")
    let phone = SidebarCaptureGroup.device(.device("192.0.2.1"))
    let host = "qa.lens.test"
    let appHost = SidebarSection.deviceFilter(.thisMac, app: "com.apple.Safari", host: host)

    #expect(mac.containsDescendant(appHost))
    #expect(safari.containsDescendant(appHost))
    #expect(!phone.containsDescendant(appHost))
    #expect(!SidebarCaptureGroup.app(.thisMac, "com.apple.Maps").containsDescendant(appHost))
    #expect(!SidebarCaptureGroup.domains.containsDescendant(appHost))
    #expect(!mac.containsDescendant(.deviceFilter(.thisMac)))
    #expect(mac.containsDescendant(.deviceFilter(.thisMac, app: "com.apple.Safari")))
    #expect(!safari.containsDescendant(.deviceFilter(.thisMac, app: "com.apple.Safari")))
    #expect(phone.containsDescendant(.deviceFilter(.device("192.0.2.1"), host: host)))
    #expect(SidebarCaptureGroup.domains.containsDescendant(.hostFilter(host)))
    #expect(!mac.containsDescendant(.hostFilter(host)))
    #expect(!SidebarCaptureGroup.domains.containsDescendant(.allTraffic))
  }

  @Test
  func `a simulator is a level under this Mac, and its apps one under it`() {
    let mac = SidebarCaptureGroup.device(.thisMac)
    let simulator = SidebarCaptureGroup.device(.simulator("A"))
    let shop = SidebarCaptureGroup.app(.simulator("A"), "com.example.shop")
    #expect([mac, simulator, shop].map(\.depth) == [0, 1, 2])
    #expect(SidebarCaptureGroup.app(.thisMac, "com.apple.Safari").depth == 1)

    #expect(mac.containsDescendant(.deviceFilter(.simulator("A"))))
    #expect(mac.containsDescendant(.deviceFilter(.simulator("A"), app: "com.example.shop")))
    #expect(!simulator.containsDescendant(.deviceFilter(.simulator("A"))))
    #expect(simulator.containsDescendant(.deviceFilter(.simulator("A"), app: "com.example.shop")))
    #expect(!simulator.containsDescendant(.deviceFilter(.simulator("B"), app: "com.example.shop")))
    #expect(!SidebarCaptureGroup.device(.device("192.0.2.1")).containsDescendant(.deviceFilter(.simulator("A"))))
  }
}

@MainActor
struct WorkspaceNavigationTests {
  @Test
  func `sidebar text follows the translucent canvas in both workspaces`() {
    let theme = ThemeManager()
    for appearance in [ColorScheme.light, .dark] {
      #expect(SidebarCanvasScheme.skin(for: theme.renderState, appearance: appearance) == appearance)
    }
    theme.setAccent(hex: "#E9E7F2")
    #expect(SidebarCanvasScheme.skin(for: theme.renderState, appearance: .dark) == .light)
    theme.setAccent(hex: "#1A2390")
    #expect(SidebarCanvasScheme.skin(for: theme.renderState, appearance: .dark) == .dark)
    #expect(SidebarCanvasScheme.skin(for: theme.renderState, appearance: .light) == .light)
    theme.intensity = 1
    #expect(SidebarCanvasScheme.skin(for: theme.renderState, appearance: .light) == .dark)
  }

  @Test
  func `Traffic owns Rules and restores its last page after visiting Collections`() {
    var navigation = WorkspaceNavigation()
    #expect(navigation.selection == .allTraffic)
    for section in [SidebarSection.hostFilter("qa.lens.test"), .sessions, .allTraffic, .rules] {
      navigation.selection = section
      #expect(navigation.mode == .traffic)
      navigation.selection = .collections
      #expect(navigation.mode == .collections)
      #expect(navigation.trafficSection == section)
      navigation.selection = navigation.trafficSection
      #expect(navigation.mode == .traffic)
      #expect(navigation.selection == section)
    }
  }
}
