import SwiftUI
import WebKit

struct HTMLPreviewView: NSViewRepresentable {
  let html: String
  let baseURL: URL?
  var isHeld = false
  var didAppear: (() -> Void)?

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context: Context) -> WKWebView {
    let configuration = WKWebViewConfiguration()
    let preferences = WKWebpagePreferences()
    preferences.allowsContentJavaScript = false
    configuration.defaultWebpagePreferences = preferences

    let webView = PreviewWebView(frame: .zero, configuration: configuration)
    webView.navigationDelegate = context.coordinator
    webView.allowsBackForwardNavigationGestures = false
    return webView
  }

  func updateNSView(_ nsView: WKWebView, context: Context) {
    (nsView as? PreviewWebView)?.isHeld = isHeld
    context.coordinator.didAppear = didAppear
    context.coordinator.load(html: html, baseURL: baseURL, into: nsView)
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    nsView _: WKWebView,
    context _: Context,
  ) -> CGSize? {
    NSViewRepresentableLayout.size(
      from: proposal,
      defaultWidth: 300,
      fallbackHeight: 420,
    )
  }

  final class Coordinator: NSObject, WKNavigationDelegate {
    private static let blockNetworkLoadsRules = """
      [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]
      """

    var didAppear: (() -> Void)?

    private var lastHTML: String?
    private var lastBaseURL: URL?
    private var navigation: WKNavigation?
    private var address: URL?
    private var isLoading = false

    private var blockerInstalled: Bool?
    private var blockerCompilationStarted = false
    private var pendingLoad: (html: String, baseURL: URL?, webView: WKWebView)?

    func load(html: String, baseURL: URL?, into webView: WKWebView) {
      guard lastHTML != html || lastBaseURL != baseURL else {
        if !isLoading {
          reportAppearance()
        }
        return
      }

      lastHTML = html
      lastBaseURL = baseURL
      isLoading = true

      pendingLoad = (html, baseURL, webView)
      if blockerInstalled == nil {
        startBlockerCompilation(for: webView)
      } else {
        startPendingLoad()
      }
    }

    private func startPendingLoad() {
      guard let load = pendingLoad else { return }
      pendingLoad = nil
      navigation = load.webView.loadHTMLString(load.html, baseURL: blockerInstalled == true ? load.baseURL : nil)
      address = load.webView.url
    }

    private func reportAppearance() {
      guard didAppear != nil else { return }
      Task { [weak self] in
        guard let self, !isLoading else { return }
        didAppear?()
      }
    }

    private func startBlockerCompilation(for webView: WKWebView) {
      guard !blockerCompilationStarted else { return }
      blockerCompilationStarted = true

      Task {
        do {
          if
            let ruleList = try await WKContentRuleListStore.default().compileContentRuleList(
              forIdentifier: "LensHTMLPreviewNetworkBlocker",
              encodedContentRuleList: Self.blockNetworkLoadsRules,
            ) {
            webView.configuration.userContentController.add(ruleList)
            blockerInstalled = true
          } else {
            blockerInstalled = false
          }
        } catch {
          blockerInstalled = false
        }
        startPendingLoad()
      }
    }

    func webView(
      _: WKWebView,
      decidePolicyFor navigationAction: WKNavigationAction,
      decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void,
    ) {
      guard navigationAction.navigationType == .other else {
        decisionHandler(.cancel)
        return
      }

      guard navigationAction.targetFrame?.isMainFrame == true else {
        decisionHandler(.allow)
        return
      }
      guard let address, navigationAction.request.url == address else {
        decisionHandler(.cancel)
        return
      }
      decisionHandler(.allow)
    }

    func webView(_: WKWebView, didCommit navigation: WKNavigation?) {
      guard isLoading, navigation === self.navigation else { return }
      self.navigation = nil
      address = nil
      isLoading = false
      didAppear?()
    }

    func webViewWebContentProcessDidTerminate(_: WKWebView) {
      navigation = nil
      address = nil
      guard pendingLoad == nil else { return }
      lastHTML = nil
      guard isLoading else { return }
      isLoading = false
      didAppear?()
    }
  }
}

final class PreviewWebView: WKWebView {
  var isHeld = false {
    didSet {
      guard isHeld, !oldValue, let window, let responder = window.firstResponder as? NSView else { return }
      if responder.isDescendant(of: self) {
        window.makeFirstResponder(nil)
      }
    }
  }

  override var acceptsFirstResponder: Bool {
    !isHeld && super.acceptsFirstResponder
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    isHeld ? nil : super.hitTest(point)
  }
}
