import Foundation
import LensFoundation
import Testing
@testable import TrafficFeature

struct DetailTabTests {
  @Test
  func `id matches raw value`() {
    for tab in DetailTab.allCases {
      #expect(tab.id == tab.rawValue)
    }
  }

  @Test
  func `raw values are stable identifiers`() {
    #expect(DetailTab.request.rawValue == "request")
    #expect(DetailTab.response.rawValue == "response")
    #expect(DetailTab.timeline.rawValue == "timeline")
  }

  @Test
  func `the strip offers request, response and timeline`() {
    #expect(DetailTab.visible(isWebSocket: false, sideBySide: false) == [.request, .response, .timeline])
  }

  @Test
  func `messages sits before timeline for a WebSocket`() {
    #expect(DetailTab.visible(isWebSocket: true, sideBySide: false) == [.request, .response, .messages, .timeline])
    #expect(DetailTab.visible(isWebSocket: true, sideBySide: true) == [.requestAndResponse, .messages, .timeline])
  }

  @Test
  func `side by side replaces request and response with one tab`() {
    #expect(DetailTab.visible(isWebSocket: false, sideBySide: true) == [.requestAndResponse, .timeline])
  }

  @Test
  func `a resolved tab is always one the strip offers`() {
    for isWebSocket in [false, true] {
      for sideBySide in [false, true] {
        let visible = DetailTab.visible(isWebSocket: isWebSocket, sideBySide: sideBySide)
        for tab in DetailTab.allCases {
          let resolved = tab.resolved(isWebSocket: isWebSocket, sideBySide: sideBySide)
          #expect(visible.contains(resolved))
          #expect(resolved.resolved(isWebSocket: isWebSocket, sideBySide: sideBySide) == resolved)
        }
      }
    }
  }

  @Test
  func `a tab the strip offers stays put`() {
    for isWebSocket in [false, true] {
      for sideBySide in [false, true] {
        for tab in DetailTab.visible(isWebSocket: isWebSocket, sideBySide: sideBySide) {
          #expect(tab.resolved(isWebSocket: isWebSocket, sideBySide: sideBySide) == tab)
        }
      }
    }
  }

  @Test
  func `switching side by side keeps the reader on the request and response`() {
    #expect(DetailTab.request.resolved(isWebSocket: false, sideBySide: true) == .requestAndResponse)
    #expect(DetailTab.response.resolved(isWebSocket: false, sideBySide: true) == .requestAndResponse)
    #expect(DetailTab.requestAndResponse.resolved(isWebSocket: false, sideBySide: false) == .response)
    #expect(DetailTab.timeline.resolved(isWebSocket: false, sideBySide: true) == .timeline)
  }

  @Test
  func `messages falls back to the response when the selection is not a WebSocket`() {
    #expect(DetailTab.messages.resolved(isWebSocket: false, sideBySide: false) == .response)
    #expect(DetailTab.messages.resolved(isWebSocket: false, sideBySide: true) == .requestAndResponse)
  }
}

struct DetailTabChoiceTests {
  @Test(arguments: [false, true])
  func `a WebSocket opens on Messages, and any other row on its response`(sideBySide: Bool) {
    let choice = DetailTabChoice()
    #expect(choice[isWebSocket: true, sideBySide: sideBySide] == .messages)
    #expect(choice[isWebSocket: false, sideBySide: sideBySide] == (sideBySide ? .requestAndResponse : .response))
  }

  @Test
  func `the tab a request was read on says nothing about a WebSocket`() {
    var choice = DetailTabChoice()
    choice[isWebSocket: false, sideBySide: false] = .request
    #expect(choice[isWebSocket: true, sideBySide: false] == .messages)
    #expect(choice[isWebSocket: false, sideBySide: false] == .request)

    choice[isWebSocket: false, sideBySide: true] = .requestAndResponse
    #expect(choice[isWebSocket: true, sideBySide: true] == .messages)
  }

  @Test(arguments: [DetailTab.request, .response])
  func `a tab chosen on a WebSocket is the next one's too`(tab: DetailTab) {
    var choice = DetailTabChoice()
    choice[isWebSocket: true, sideBySide: false] = tab
    #expect(choice[isWebSocket: true, sideBySide: false] == tab)

    choice[isWebSocket: false, sideBySide: false] = tab == .request ? .response : .request
    #expect(choice[isWebSocket: true, sideBySide: false] == tab)
  }

  @Test(arguments: [DetailTab.response, .messages])
  func `a tab chosen on a WebSocket leaves the one requests are read on`(tab: DetailTab) {
    var choice = DetailTabChoice()
    choice[isWebSocket: false, sideBySide: false] = .request
    choice[isWebSocket: true, sideBySide: false] = tab
    #expect(choice[isWebSocket: false, sideBySide: false] == .request)

    choice[isWebSocket: true, sideBySide: false] = .timeline
    choice[isWebSocket: true, sideBySide: false] = tab
    #expect(choice[isWebSocket: false, sideBySide: false] == .request)
  }

  @Test
  func `Messages chosen again is what WebSockets open on again`() {
    var choice = DetailTabChoice()
    choice[isWebSocket: true, sideBySide: false] = .response
    choice[isWebSocket: true, sideBySide: false] = .messages
    choice[isWebSocket: false, sideBySide: false] = .request
    #expect(choice[isWebSocket: true, sideBySide: false] == .messages)
  }

  @Test
  func `side by side chosen on a WebSocket is the next one's, in either layout`() {
    var choice = DetailTabChoice()
    choice[isWebSocket: true, sideBySide: true] = .requestAndResponse
    #expect(choice[isWebSocket: true, sideBySide: true] == .requestAndResponse)
    #expect(choice[isWebSocket: true, sideBySide: false] == .response)
  }

  @Test(arguments: [false, true])
  func `Timeline is kept from a request to a WebSocket and back`(isWebSocket: Bool) {
    var choice = DetailTabChoice()
    choice[isWebSocket: isWebSocket, sideBySide: false] = .timeline
    #expect(choice[isWebSocket: true, sideBySide: false] == .timeline)
    #expect(choice[isWebSocket: false, sideBySide: false] == .timeline)

    choice[isWebSocket: false, sideBySide: false] = .response
    #expect(choice[isWebSocket: true, sideBySide: false] == .messages)
  }

  @Test
  func `a request after a WebSocket's messages shows its response, and the next WebSocket its messages`() {
    var choice = DetailTabChoice()
    choice[isWebSocket: true, sideBySide: false] = .messages
    #expect(choice[isWebSocket: false, sideBySide: false] == .response)
    #expect(choice[isWebSocket: true, sideBySide: false] == .messages)
  }
}

struct InspectedHostsExplanationTests {
  private func text(_ context: InspectedHostsContext, host: String = "api.example.com") -> String {
    String(localized: context.explanation(for: host))
  }

  @Test
  func `inspection off wins over everything else`() {
    let off = InspectedHostsContext(hosts: ["api.example.com"], isInspectionEnabled: false)
    #expect(text(off).contains("Turn on Inspect HTTPS traffic"))
  }

  @Test
  func `an inspected host is told new connections are read`() {
    let inspected = InspectedHostsContext(hosts: ["api.example.com"], isInspectionEnabled: true)
    #expect(text(inspected) == "Lens inspects new connections to this host")
  }

  @Test
  func `any other host is told to add it`() {
    let other = InspectedHostsContext(hosts: ["cdn.example.com"], isInspectionEnabled: true)
    #expect(text(other).contains("Add the host to Inspected Hosts"))
  }
}
