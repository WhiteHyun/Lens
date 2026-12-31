import AppKit
import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RulesClient
import SwiftUI
import Testing
import TransactionDetailUI
@testable import TrafficFeature

@MainActor
struct ActivatingClickTests {
  private static let host = "api.example.test"

  @Test
  func `Inspect Host in the empty list waits, and the connections it folds don't`() async throws {
    let page = try await BackgroundPage(UninspectedHostsGuide(
      hosts: [(host: Self.host, count: 3)],
      connectionCount: 3,
    ) {
    })
    #expect(try !page.takesActivatingClick("inspectHost-\(Self.host)"))
    #expect(try page.takesActivatingClick("showUninspectedConnections"))
  }

  @Test
  func `Inspect Host on a host's page waits, and Show doesn't`() async throws {
    let host = try await BackgroundPage(UninspectedConnectionsBar(summary: .host(Self.host, count: 3)) {
    })
    #expect(try !host.takesActivatingClick("inspectListedHost"))

    let folded = try await BackgroundPage(UninspectedConnectionsBar(summary: .folded(count: 3)) {
    })
    #expect(try folded.takesActivatingClick("showUninspectedConnections"))
  }

  @Test
  func `Inspect Host waits in a connection's detail, in its bar and in its notice`() async throws {
    let page = try await BackgroundPage(detail(of: Self.row(method: "CONNECT")))
    #expect(try !page.takesActivatingClick("transactionInspectHost"))
    #expect(try !page.takesActivatingClick("noticeInspectHost"))
  }

  @Test
  func `Mock once in the detail waits, and Attach request doesn't`() async throws {
    let page = try await BackgroundPage(
      detail(of: Self.row(method: "GET"))
        .environment(\.lensChatActions, ChatRequestActions(canSend: true) { _, _ in
        })
    )
    #expect(try !page.takesActivatingClick("transactionChatMock"))
    #expect(try page.takesActivatingClick("transactionChatAttach"))
  }

  @Test
  func `Inspect Host over a rule waits`() async throws {
    let draft = TransactionRuleDraft(kind: .breakpoint, transaction: Self.row(method: "GET"), spaceId: UUID())
    var rules = RulesClient()
    rules.snapshots = { .finished }
    let page = try await BackgroundPage(
      TransactionRuleEditor(context: draft, isBreakpointArmed: true, rules: rules) {
      }
      .environment(BreakpointEngine())
      .environment(TrafficStore())
    )
    #expect(try !page.takesActivatingClick("rule-inspect-host"))
    #expect(try page.takesActivatingClick("rule-when-toggle"))
  }

  private func detail(of transaction: HttpTransaction) -> some View {
    TransactionDetailContent(
      transaction: transaction,
      store: Store(initialState: TrafficFeature.State()) { TrafficFeature() },
      tab: .constant(DetailTabChoice()),
      sections: .constant(DetailSections()),
      sheets: .constant(DetailSheets()),
    )
    .environment(BreakpointEngine())
    .environment(TrafficStore())
  }

  private static func row(method: String) -> HttpTransaction {
    HttpTransaction(
      sequenceNumber: 0,
      method: method,
      url: URL(string: "https://\(host)/orders")!,
      host: host,
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
      connectionState: .completed,
    )
  }
}

@MainActor
private final class BackgroundPage {
  private let window: NSWindow
  private let host: NSView

  init(_ view: some View) async throws {
    _ = NSApplication.shared
    let size = CGSize(width: 1100, height: 600)
    host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    window = NSWindow(
      contentRect: CGRect(origin: CGPoint(x: -20000, y: -28000), size: size),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    for _ in 0 ..< 5 {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  isolated deinit {
    window.close()
  }

  func takesActivatingClick(_ identifier: String) throws -> Bool {
    let button = try #require(element(identifier), "No \(identifier)")
    let frame = try window.convertFromScreen(#require(button.accessibilityFrame?()))
    let place = CGPoint(x: frame.midX, y: frame.midY)
    let click = try #require(NSEvent.mouseEvent(
      with: .leftMouseDown,
      location: place,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    ))
    let hit = try #require(host.superview?.hitTest(place))
    return hit.acceptsFirstMouse(for: click)
  }

  private func element(_ identifier: String) -> AnyObject? {
    func find(in element: AnyObject) -> AnyObject? {
      if element.accessibilityIdentifier?() == identifier {
        return element
      }
      for child in (element.accessibilityChildren?() ?? nil) ?? [] {
        if let found = find(in: child as AnyObject) {
          return found
        }
      }
      return nil
    }
    return find(in: host)
  }
}
