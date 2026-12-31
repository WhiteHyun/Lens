#if DEBUG
import AppKit
import Foundation
import LensFoundation
import ProxyEngine

@MainActor
enum RuleFilterQAFixture {
  static func configureWindowIfRequested(_ window: NSWindow) {
    let environment = ProcessInfo.processInfo.environment
    guard
      Bundle.main.bundleIdentifier == "com.whitehyun.Lens.IntroQA",
      environment["LENS_TEST_ISOLATION"] == "1",
      environment["LENS_UI_TESTING"] == "1",
      environment["LENS_RULE_FILTER_QA_WINDOW"] == "1",
      let screen = NSScreen.screens.min(by: { $0.frame.minX < $1.frame.minX })
    else { return }
    let visible = screen.visibleFrame
    let frame = NSRect(
      x: visible.minX + 20,
      y: visible.minY + 20,
      width: min(1000, visible.width - 40),
      height: min(760, visible.height - 40),
    )
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak window] in
      if environment["LENS_TEAM_TEST_BOARD"] != nil {
        window?.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
      }
      window?.setFrame(frame, display: true)
    }
  }

  static var usesComparisonFixture: Bool {
    let environment = ProcessInfo.processInfo.environment
    return Bundle.main.bundleIdentifier == "com.whitehyun.Lens.IntroQA"
      && environment["LENS_TEST_ISOLATION"] == "1" && environment["LENS_UI_TESTING"] == "1"
      && environment["LENS_COMPARISON_QA"] == "1"
  }

  static func recordComparison(_ request: RepeatableRequest, id: UUID, in store: TrafficStore) async -> String? {
    guard
      let url = URL(string: request.urlString), url.host == "qa.lens.test",
      let quantity = Int(url.lastPathComponent)
    else { return "Invalid fixture URL" }
    store.recordNewRequest(
      id: id,
      method: request.method,
      url: url,
      host: "qa.lens.test",
      headers: [],
      body: nil,
      isHTTPS: true,
      requestSentTime: Date(),
    )
    for _ in 0 ..< 100 {
      if store.transaction(byId: id) != nil {
        break
      }
      try? await Task.sleep(for: .milliseconds(10))
    }
    store.recordResponse(
      transactionId: id,
      statusCode: 200,
      statusMessage: "OK",
      headers: [("Content-Type", "application/json")],
      body: Data(#"{"requestId":\#(quantity),"total":\#(quantity * 100)}"#.utf8),
    )
    for _ in 0 ..< 100 {
      if store.transaction(byId: id)?.statusCode != nil {
        return nil
      }
      try? await Task.sleep(for: .milliseconds(10))
    }
    return "Fixture timed out"
  }

  private static func seedSimulators(_ store: TrafficStore) async {
    func shop(_ udid: String, _ name: String) -> TrafficClientApp {
      TrafficClientApp(
        name: "Shop",
        bundleIdentifier: "com.example.shop",
        path: "/System/Applications/App Store.app",
        simulator: TrafficSimulator(udid: udid, name: name, model: "iPhone", system: "iOS 27.2"),
      )
    }
    let pro = shop("0E7A36D4-B15C-4AC1-8532-8CF36827A3F4", "iPhone 17 Pro")
    let duo = shop("52982D06-0DC2-411D-B73D-DCCC7543D0D2", "iPhone Duo")
    let safari = TrafficClientApp(name: "Safari", bundleIdentifier: "com.apple.Safari", path: "/Applications/Safari.app")
    let requests: [(String, String, String, String, TrafficClientApp?)] = [
      ("GET", "api.example.com", "/v1/home", "127.0.0.1", pro),
      ("GET", "api.example.com", "/v1/home", "127.0.0.1", duo),
      ("POST", "api.example.com", "/v1/orders", "127.0.0.1", pro),
      ("POST", "api.example.com", "/v1/orders", "127.0.0.1", duo),
      ("GET", "cdn.example.com", "/images/cover.png", "127.0.0.1", pro),
      ("GET", "www.example.com", "/", "127.0.0.1", safari),
      ("GET", "api.example.com", "/v1/home", "192.0.2.12", nil),
    ]
    for (method, host, path, address, app) in requests {
      let id = UUID()
      guard let url = URL(string: "https://\(host)\(path)") else { continue }
      store.recordNewRequest(
        id: id,
        method: method,
        url: url,
        host: host,
        headers: [("Host", host), ("User-Agent", "Shop/2.0 (iPhone; iOS 27.2)")],
        body: nil,
        isHTTPS: true,
        requestSentTime: Date(),
        clientAddress: address,
        clientApp: app,
      )
      for _ in 0 ..< 100 where store.transaction(byId: id) == nil {
        try? await Task.sleep(for: .milliseconds(10))
      }
      store.recordResponse(
        transactionId: id,
        statusCode: 200,
        statusMessage: "OK",
        headers: [("Content-Type", "application/json")],
        body: Data(#"{"ok":true}"#.utf8),
      )
    }
  }

  static func seed(_ store: TrafficStore, includesTunnel: Bool = false) async {
    var fixtures = [
      ("GET", "/api/users", 200, "application/json", "{\"users\":[]}"),
      ("POST", "/contact", 201, "text/plain", "Created"),
      ("GET", "/api/missing", 404, "application/json", "{\"error\":\"missing\"}"),
    ]
    let arrivals = ProcessInfo.processInfo.environment["LENS_TRAFFIC_ARRIVALS_QA"] == "1"
    if arrivals {
      for n in 1 ... 60 {
        fixtures.append(("GET", "/orders/\(n)", 200, "application/json", #"{"ok":true}"#))
      }
      for n in 1 ... 16 {
        fixtures.append(("GET", "/updates/\(n)", 503, "application/json", #"{"ok":false}"#))
      }
    }
    let captureGroups = ProcessInfo.processInfo.environment["LENS_CAPTURE_GROUPS_QA"] == "1"
    let safari = TrafficClientApp(name: "Safari", bundleIdentifier: "com.apple.Safari", path: "/Applications/Safari.app")
    for (method, path, status, contentType, body) in fixtures {
      if arrivals, path.hasPrefix("/updates/") {
        try? await Task.sleep(for: .seconds(2))
      }
      let id = UUID()
      guard let url = URL(string: "https://qa.lens.test" + path) else { continue }
      let address = path == "/api/missing" ? "192.0.2.1" : "127.0.0.1"
      store.recordNewRequest(
        id: id,
        method: method,
        url: url,
        host: "qa.lens.test",
        headers: [("Host", "qa.lens.test")],
        body: method == "POST" ? Data("name=sample".utf8) : nil,
        isHTTPS: true,
        requestSentTime: Date(),
        clientAddress: captureGroups ? address : nil,
        clientApp: captureGroups && path == "/api/users" ? safari : nil,
      )
      for _ in 0 ..< 100 {
        if store.transaction(byId: id) != nil {
          break
        }
        try? await Task.sleep(for: .milliseconds(10))
      }
      if method == "POST" {
        store.recordAppliedRule(
          transactionID: id,
          rule: AppliedRule(ruleID: UUID(), ruleName: "QA breakpoint", kind: .breakpoint, phase: .request),
        )
      }
      store.recordResponse(
        transactionId: id,
        statusCode: status,
        statusMessage: status == 404 ? "Not Found" : "OK",
        headers: [("Content-Type", contentType)],
        body: Data(body.utf8),
      )
    }
    if ProcessInfo.processInfo.environment["LENS_SIMULATORS_QA"] == "1" {
      await seedSimulators(store)
    }
    if includesTunnel, let url = URL(string: "https://\(tunnelHost)") {
      let id = UUID()
      store.recordNewRequest(
        id: id,
        method: "CONNECT",
        url: url,
        host: tunnelHost,
        headers: [("Host", "\(tunnelHost):443")],
        body: nil,
        isHTTPS: true,
        requestSentTime: Date(),
      )
      for _ in 0 ..< 100 where store.transaction(byId: id) == nil {
        try? await Task.sleep(for: .milliseconds(10))
      }
      store.recordResponse(
        transactionId: id,
        statusCode: 200,
        statusMessage: "Connection Established",
        headers: [("Content-Length", "0")],
        body: nil,
      )
    }
  }

  static let tunnelHost = "pinned.lens.test"
}
#endif
