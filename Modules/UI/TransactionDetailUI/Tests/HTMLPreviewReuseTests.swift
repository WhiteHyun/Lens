import Testing
import WebKit
@testable import TransactionDetailUI

@MainActor
struct HTMLPreviewReuseTests {
  @Test
  func `one web view loads page after page and reports each`() async throws {
    let coordinator = HTMLPreviewView.Coordinator()
    let webView = WKWebView()
    webView.navigationDelegate = coordinator
    var appeared = 0
    coordinator.didAppear = { appeared += 1 }

    coordinator.load(html: "<p>first</p>", baseURL: URL(string: "https://example.com/a"), into: webView)
    try await until { appeared == 1 }
    #expect(try await text(in: webView) == "first")

    coordinator.load(html: "<p>second</p>", baseURL: URL(string: "https://example.com/a"), into: webView)
    try await until { appeared == 2 }
    #expect(try await text(in: webView) == "second")

    coordinator.load(html: "<p>second</p>", baseURL: URL(string: "https://example.com/a"), into: webView)
    try await until { appeared == 3 }
  }

  @Test(arguments: [false, true])
  func `of the pages asked for in one turn the last one appears`(haveAddresses: Bool) async throws {
    let coordinator = HTMLPreviewView.Coordinator()
    let webView = WKWebView()
    webView.navigationDelegate = coordinator
    var appeared = 0
    coordinator.didAppear = { appeared += 1 }
    for round in 1 ... 2 {
      for number in 1 ... 4 {
        let address = haveAddresses ? URL(string: "https://example.com/\(round)/\(number)") : nil
        coordinator.load(html: "<p>\(round).\(number)</p>", baseURL: address, into: webView)
      }
      try await until { appeared == round }
      #expect(try await text(in: webView) == "\(round).4")
    }
  }

  @Test
  func `a page that sends itself elsewhere stays where it is`() async throws {
    let coordinator = HTMLPreviewView.Coordinator()
    let webView = WKWebView()
    webView.navigationDelegate = coordinator
    var appeared = 0
    coordinator.didAppear = { appeared += 1 }
    let html = #"<meta http-equiv="refresh" content="0;url=data:text/html,elsewhere"><p>here</p>"#
    coordinator.load(html: html, baseURL: nil, into: webView)
    try await until { appeared == 1 }
    try await Task.sleep(for: .milliseconds(400))
    #expect(try await text(in: webView) == "here")
  }

  @Test(arguments: ["elsewhere", "second"])
  func `a page on its way elsewhere doesn't keep the next one from appearing`(destination: String) async throws {
    let coordinator = HTMLPreviewView.Coordinator()
    let delegate = FinishingDelegate(coordinator)
    let webView = WKWebView()
    webView.navigationDelegate = delegate
    var appeared = 0
    coordinator.didAppear = { appeared += 1 }
    delegate.didFinish = {
      delegate.didFinish = nil
      coordinator.load(html: "<p>second</p>", baseURL: URL(string: "https://example.com/second"), into: webView)
    }
    let html = #"<meta http-equiv="refresh" content="0;url=https://example.com/\#(destination)"><p>first</p>"#
    coordinator.load(html: html, baseURL: URL(string: "https://example.com/first"), into: webView)
    try await until { appeared == 2 }
    #expect(try await text(in: webView) == "second")
  }

  @Test
  func `a held preview takes no clicks and no focus`() {
    let webView = PreviewWebView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    #expect(webView.hitTest(NSPoint(x: 50, y: 50)) != nil)
    webView.isHeld = true
    #expect(webView.hitTest(NSPoint(x: 50, y: 50)) == nil)
    #expect(!webView.acceptsFirstResponder)
  }

  private func text(in webView: WKWebView) async throws -> String? {
    try await webView.evaluateJavaScript("document.body.innerText") as? String
  }

  private func until(_ condition: () -> Bool) async throws {
    for _ in 0 ..< 1500 where !condition() {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition())
  }
}

@MainActor
private final class FinishingDelegate: NSObject, WKNavigationDelegate {
  var didFinish: (() -> Void)?
  private let coordinator: HTMLPreviewView.Coordinator

  init(_ coordinator: HTMLPreviewView.Coordinator) {
    self.coordinator = coordinator
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void,
  ) {
    coordinator.webView(webView, decidePolicyFor: navigationAction, decisionHandler: decisionHandler)
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
    coordinator.webView(webView, didCommit: navigation)
  }

  func webView(_: WKWebView, didFinish _: WKNavigation?) {
    didFinish?()
  }
}
