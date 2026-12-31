import AccountSettingsFeature
import AppFeature
import AppKit
import CaptureSettingsFeature
import ComposableArchitecture
import CustomDump
import HTTPSSettingsFeature
import LensAccountClient
import LensDatabase
import LensPersistence
import MCPSettingsFeature
import ProxyApplyFeature
import ProxyEngine
import SettingsFeature
import SettingsUI
import SetupClient
import SwiftUI
import SyncClient
import Testing
import WorkspaceChromeUI
@testable import Lens

@MainActor
struct SettingsRootTests {
  @Test
  func `a page has what Lens knows with its first frame`() throws {
    let appState = try makeAppState()
    appState.proxyConfiguration.port = 9191
    appState.proxyConfiguration.mitmEnabled = false
    appState.proxyConfiguration.inspectedHosts = ["api.example.com"]

    appState.settingsPageAppeared(.capture)
    let capture = appState.appStore.captureSettings
    expectNoDifference(capture.configuration, appState.proxyConfiguration)
    #expect(capture.portText == "9191")
    expectNoDifference(capture.helper, appState.helperState)
    #expect(capture.routesMacTraffic == appState.routesMacTraffic)

    appState.settingsPageAppeared(.https)
    let https = appState.appStore.httpsSettings
    #expect(!https.mitmEnabled)
    expectNoDifference(https.certificate, appState.certificateTrust)
    #expect(https.simulator.isXcodeAvailable)

    #expect(https.endpoint == nil)
    appState.settingsPageAppeared(.devices)
    #expect(appState.appStore.httpsSettings.endpoint?.port == 9191)

    appState.settingsPageAppeared(.account)
    let account = appState.appStore.accountSettings
    #expect(account.account.status == .signedOut)
    #expect(!account.sync.isConfigured)
  }

  @Test
  func `Find… leaves the search field alone while a dialog waits over Settings`() throws {
    let appState = try makeAppState()
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 100),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.orderFrontRegardless()
    appState.settingsKeyboard.window = window
    #expect(!appState.settingsKeyboard.isCovered())

    let sheet = NSWindow(contentRect: window.frame, styleMask: [.titled], backing: .buffered, defer: false)
    sheet.isReleasedWhenClosed = false
    window.beginSheet(sheet)
    #expect(appState.settingsKeyboard.isCovered())
    window.endSheet(sheet)
    #expect(!appState.settingsKeyboard.isCovered())
  }

  @Test
  func `a list of thousands of hosts comes back as it was left`() async throws {
    let appState = try makeAppState()
    appState.proxyConfiguration.inspectedHosts = (1 ... 5000).map { "host-\($0).example.com" }
    let settings = appState.appStore.scope(state: \.settings, action: \.settings)
    settings.send(.pageChosen(.capture))
    appState.settingsPageAppeared(.capture)
    let window = settingsWindow(appState)
    defer { window.close() }

    let page = try await page(in: window)
    page.contentView.scroll(to: NSPoint(x: 0, y: 60000))
    page.reflectScrolledClipView(page.contentView)
    let left = try await stillPicture(of: page)
    let place = page.contentView.bounds.minY
    #expect(place > 50000)

    settings.send(.pageChosen(.shortcuts))
    let shortcuts = try await self.page(in: window, after: page)
    settings.send(.pageChosen(.capture))
    let back = try await self.page(in: window, after: shortcuts)
    #expect(back.contentView.bounds.minY == place)
    let picture = try await stillPicture(of: back)
    #expect(back.contentView.bounds.minY == place)
    #expect(picture == left)
  }

  @Test
  func `a closed part opens each time Settings is opened for a setting in it, and only then`() async throws {
    let appState = try makeAppState()
    let store = appState.appStore
    let settings = store.scope(state: \.settings, action: \.settings)
    settings.send(.pageChosen(.capture))
    let window = settingsWindow(appState)
    defer { window.close() }
    _ = try await page(in: window)

    let parts: [(setting: SettingsDestination, close: AppFeature.Action, isOpen: () -> Bool)] = [
      (.bindAddress, .captureSettings(.binding(.set(\.showsAdvanced, false))), { store.captureSettings.showsAdvanced }),
      (
        .exportCertificate,
        .httpsSettings(.binding(.set(\.showsAdvanced, false))),
        { store.httpsSettings.showsAdvanced },
      ),
      (.deviceGuides, .httpsSettings(.binding(.set(\.showsGuides, false))), { store.httpsSettings.showsGuides }),
      (
        .diagnostics,
        .accountSettings(.binding(.set(\.showsDiagnostics, false))),
        { store.accountSettings.showsDiagnostics },
      ),
      (.mcpRedaction, .mcpSettings(.binding(.set(\.showsAdvanced, false))), { store.mcpSettings.showsAdvanced }),
    ]
    for part in parts {
      for _ in 1 ... 2 {
        try await Task.sleep(for: .milliseconds(100))
        settings.send(.reveal(part.setting))
        try await wait { part.isOpen() }
        try await Task.sleep(for: .milliseconds(100))
        store.send(part.close)
      }
    }

    window.close()
    let next = settingsWindow(appState)
    defer { next.close() }
    _ = try await page(in: next)
    try await Task.sleep(for: .milliseconds(200))
    #expect(!store.accountSettings.showsDiagnostics)
  }

  private func makeAppState() throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return AppState(persistence: persistence)
  }

  private func settingsWindow(_ appState: AppState) -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 840, height: 640),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentViewController = NSHostingController(
      rootView: SettingsRootView().environment(appState).frame(width: 840, height: 640)
    )
    window.orderFrontRegardless()
    return window
  }

  private func wait(sourceLocation: SourceLocation = #_sourceLocation, until isDone: () -> Bool) async throws {
    for _ in 0 ..< 250 where !isDone() {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(isDone(), sourceLocation: sourceLocation)
  }

  private func page(in window: NSWindow, after last: NSScrollView? = nil) async throws -> NSScrollView {
    for _ in 0 ..< 2500 {
      let pages = scrollViews(in: window.contentView).filter { !($0.documentView is NSTableView) && $0.frame.width > 400 }
      if let page = pages.first, page !== last, page.documentView?.frame.height ?? 0 > 0 {
        return page
      }
      try await Task.sleep(for: .milliseconds(2))
    }
    throw NoPage()
  }

  private struct NoPage: Error {
  }

  private func scrollViews(in view: NSView?) -> [NSScrollView] {
    guard let view else { return [] }
    return [view as? NSScrollView].compactMap(\.self) + view.subviews.flatMap { scrollViews(in: $0) }
  }

  private func stillPicture(of page: NSScrollView) async throws -> Data {
    var last = Data()
    var still = 0
    for _ in 0 ..< 200 where still < 3 {
      try await Task.sleep(for: .milliseconds(30))
      let bitmap = try #require(page.bitmapImageRepForCachingDisplay(in: page.bounds))
      page.cacheDisplay(in: page.bounds, to: bitmap)
      let picture = try #require(bitmap.tiffRepresentation)
      still = picture == last ? still + 1 : 0
      last = picture
    }
    #expect(still == 3)
    return last
  }
}
