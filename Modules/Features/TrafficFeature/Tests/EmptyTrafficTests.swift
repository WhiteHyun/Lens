import Foundation
import ProxyControlClient
import Testing
@testable import ProxyEngine
@testable import TrafficFeature

@MainActor
struct EmptyTrafficTests {
  private func reason(
    _ status: ProxyStatus = .running,
    isPaused: Bool = false,
    routesMacTraffic: Bool = false,
    isWholeCapture: Bool = true,
    hasSeenRequests: Bool = false,
  ) -> EmptyTraffic {
    EmptyTraffic(
      proxyStatus: status,
      isPaused: isPaused,
      routesMacTraffic: routesMacTraffic,
      isWholeCapture: isWholeCapture,
      hasSeenRequests: hasSeenRequests,
    )
  }

  @Test
  func `a stopped proxy comes before everything else`() {
    #expect(reason(.stopped) == .proxyStopped(isStarting: false))
    #expect(reason(.stopped, isPaused: true, routesMacTraffic: true) == .proxyStopped(isStarting: false))
    #expect(reason(.starting) == .proxyStopped(isStarting: true))
  }

  @Test
  func `a paused capture says so whoever sends to Lens`() {
    #expect(reason(isPaused: true) == .paused)
    #expect(reason(isPaused: true, routesMacTraffic: true, hasSeenRequests: true) == .paused)
    #expect(reason(isPaused: true, isWholeCapture: false) == .paused)
  }

  @Test
  func `routing this Mac is offered only on Traffic, before anything has arrived`() {
    #expect(reason() == .thisMacNotRouted)
    #expect(reason(routesMacTraffic: true) == .waiting)
    #expect(reason(isWholeCapture: false) == .waiting)
    #expect(reason(hasSeenRequests: true) == .waiting)
  }

  @Test
  func `a request that was seen stays seen after a clear`() throws {
    let tools = TrafficTools()
    #expect(!tools.hasSeenRequests)

    let request = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://api.example.com/orders")),
      host: "api.example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    tools.update([request], capture: [request])
    #expect(tools.hasSeenRequests)

    tools.update([], capture: [])
    #expect(tools.hasSeenRequests)
  }
}
