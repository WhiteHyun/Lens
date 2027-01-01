import AppFeature
import AppKit
import ComposableArchitecture
import CustomDump
import Foundation
import LensCoreKit
import LensFoundation
import ManageSpacesFeature
import ProxyEngine
import SpaceAccessClient
import SpaceManagementClient
import SwiftUI
import Testing
import ToastUI
@testable import Lens

@MainActor
struct SidebarRowMenuTests {
  private static let api = "api.example.com"
  private static let cdn = "cdn.example.com"

  @Test
  func `every row has a menu of its own, and the Space's is only below them`() async throws {
    let sidebar = try await HostedSidebar(makeAppState())
    let menus = try sidebar.menus()

    let last = try #require(menus.last)
    #expect(last.contains("Manage Spaces…"))
    expectNoDifference(Array(menus.dropLast()), [
      ["Clear Traffic for This Mac"],
      ["Clear Traffic for Safari"],
      ["Clear Traffic for Device", "Copy Address"],
      ["Inspect Host", "Clear Traffic for \(Self.api) · Device", "Mute Host"],
      ["Muted Hosts…"],
      ["Inspect Host", "Clear Traffic for \(Self.api)", "Mute Host"],
      ["Stop Inspecting", "Clear Traffic for \(Self.cdn)", "Unmute Host"],
    ])
  }

  @Test
  func `rows keep their height in a window with room to spare`() async throws {
    let appState = try await makeAppState()
    let short = try await HostedSidebar(appState).rowDepths()
    let tall = try await HostedSidebar(appState, height: 1200).rowDepths()
    #expect(short.count > 1)
    expectNoDifference(tall, short)
  }

  @Test
  func `Clear Traffic on a device's host leaves what others sent there, and the page`() async throws {
    let appState = try await makeAppState()
    let sidebar = try await HostedSidebar(appState)

    try sidebar.choose("Clear Traffic for \(Self.api) · Device")
    try await wait { appState.trafficMirror.transactions.count == 2 }
    expectNoDifference(
      appState.trafficMirror.transactions.map { "\($0.host) from \($0.clientID.rawValue)" },
      ["\(Self.api) from this-mac", "\(Self.cdn) from this-mac"],
    )
    #expect(appState.selectedSidebarSection == .allTraffic)
  }

  @Test
  func `a host's menu stops inspecting it, and says so when it mutes it`() async throws {
    let appState = try await makeAppState()
    let sidebar = try await HostedSidebar(appState)

    try sidebar.choose("Stop Inspecting")
    try await wait { appState.proxyConfiguration.inspectedHosts.isEmpty }

    try sidebar.choose("Mute Host")
    try await wait { appState.isHostMuted(Self.api) }
    #expect(ToastCenter.shared.queue.toasts.contains { $0.message == "Muted \(Self.api)" })
  }

  @Test
  func `the Space's menu has the two ways to share side by side, then the teams`() async throws {
    let session = withDependencies {
      $0.authAPIClient = .unavailable
      $0.authCredentialStore = .init(load: { nil }, save: { _ in }, delete: {
      })
      $0.authAccountCache = .noop
      $0.uuid = .incrementing
    } operation: { AuthSessionStore() }
    let work = Space(name: "Work", sortOrder: 1)
    let appState = AppState(spaces: [.makeDefault(), work], activeSpaceId: work.id)
    appState.authSessionStore = session
    let personal = SpaceSharingStatus(access: .personal, participantCount: 0)
    appState.appStore.send(.spaceMenu(.sharingChanged(SpaceSharingSnapshot(statuses: [work.id: personal]))))

    let ofWork = try await HostedSidebar(appState).spaceMenu()
    expectNoDifference(ofWork, [
      "Rename Space…",
      "Edit Theme Color…",
      "—",
      "Manage Spaces…",
      "—",
      "Share with Team…",
      "Share with iCloud…",
      "—",
      "Team Spaces…",
      "—",
      "Delete Space…",
    ])

    let inDefault = AppState(spaces: [.makeDefault(), work])
    inDefault.authSessionStore = session
    let ofDefault = try await HostedSidebar(inDefault).spaceMenu()
    expectNoDifference(ofDefault, [
      "Rename Space…",
      "Edit Theme Color…",
      "—",
      "Manage Spaces…",
      "—",
      "Share with Team…",
      "—",
      "Team Spaces…",
    ])
  }

  private func makeAppState() async throws -> AppState {
    let appState = AppState(
      configuration: ProxyConfiguration(inspectedHosts: [Self.cdn]),
      mutedHosts: [Self.cdn],
    )
    let safari = TrafficClientApp(
      name: "Safari",
      bundleIdentifier: "com.apple.Safari",
      path: "/Applications/Safari.app",
    )
    let requests: [(host: String, address: String, app: TrafficClientApp?)] = [
      (Self.api, "127.0.0.1", safari),
      (Self.cdn, "127.0.0.1", safari),
      (Self.api, "192.0.2.10", nil),
    ]
    for request in requests {
      try appState.coordinator.trafficStore.recordNewRequest(
        id: UUID(),
        method: "GET",
        url: #require(URL(string: "https://\(request.host)/items")),
        host: request.host,
        headers: [],
        body: nil,
        isHTTPS: true,
        requestSentTime: .now,
        clientAddress: request.address,
        clientApp: request.app,
      )
    }
    try await wait { appState.trafficMirror.transactions.count == requests.count }
    return appState
  }

  private func wait(until isDone: () -> Bool) async throws {
    for _ in 0 ..< 250 where !isDone() {
      try await Task.sleep(for: .milliseconds(20))
    }
    try #require(isDone())
  }
}

@MainActor
final class HostedSidebar {
  private struct Page: View {
    @Bindable var appState: AppState
    let capture: SidebarCapture
    let defaults: UserDefaults

    var body: some View {
      SidebarView(selection: $appState.selectedSidebarSection, rendersNavigationOnly: true)
        .environment(capture)
        .environment(appState)
        .environment(\.inspectedHosts, appState.inspectedHostsContext)
        .defaultAppStorage(defaults)
    }
  }

  private let size: CGSize
  private let window: NSWindow
  private let host: NSView
  private let defaults: UserDefaults
  private let suite: String

  init(_ appState: AppState, height: CGFloat = 640) async throws {
    let size = CGSize(width: 256, height: height)
    let suite = "SidebarRowMenuTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.set(true, forKey: "sidebarDomainsExpanded")
    let capture = SidebarCapture()
    capture.captureChanged { SidebarCapture.Reading(appState.trafficMirror) }
    capture.cancel()

    let page = Page(appState: appState, capture: capture, defaults: defaults)
    let host = NSHostingView(rootView: page.frame(width: size.width, height: size.height))
    let window = NSWindow(
      contentRect: CGRect(origin: CGPoint(x: -20000, y: -34000), size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()

    self.size = size
    self.suite = suite
    self.defaults = defaults
    self.host = host
    self.window = window
    for _ in 0 ..< 10 {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  isolated deinit {
    window.close()
    defaults.removePersistentDomain(forName: suite)
  }

  func menus() throws -> [[String]] {
    var found = [[String]]()
    for depth in depths {
      let titles = try menu(at: depth)?.items.filter { !$0.isSeparatorItem }.map(\.title) ?? []
      if !titles.isEmpty, titles != found.last {
        found.append(titles)
      }
    }
    return found
  }

  func rowDepths() throws -> [String: CGFloat] {
    var found = [String: CGFloat]()
    for depth in depths {
      if let title = try menu(at: depth)?.items.first(where: { $0.title.hasPrefix("Clear Traffic") })?.title {
        found[title] = found[title] ?? depth
      }
    }
    return found
  }

  func send(_ type: NSEvent.EventType, depth: CGFloat) async throws {
    let event = try #require(NSEvent.mouseEvent(
      with: type,
      location: NSPoint(x: 80, y: size.height - depth),
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    ))
    window.sendEvent(event)
    try await Task.sleep(for: .milliseconds(20))
  }

  func spaceMenu() throws -> [String] {
    let last = try #require(depths.last)
    let below = try menu(at: last)
    let items = try #require(below?.items)
    return items.map { $0.isSeparatorItem ? "—" : $0.title }
  }

  func choose(_ title: String, inMenuWith other: String? = nil) throws {
    for depth in depths {
      guard let menu = try menu(at: depth) else { continue }
      if let other, menu.indexOfItem(withTitle: other) < 0 {
        continue
      }
      let index = menu.indexOfItem(withTitle: title)
      if index >= 0 {
        menu.performActionForItem(at: index)
        return
      }
    }
    Issue.record("No \(title)")
  }

  private var depths: [CGFloat] {
    Array(stride(from: 4, to: size.height, by: 8))
  }

  private func menu(at depth: CGFloat) throws -> NSMenu? {
    let place = NSPoint(x: 80, y: size.height - depth)
    let click = try #require(NSEvent.mouseEvent(
      with: .rightMouseDown,
      location: place,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: 1,
    ))
    var view = host.hitTest(place)
    while let current = view {
      if let menu = current.menu(for: click) {
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu
      }
      view = current === host ? nil : current.superview
    }
    return nil
  }
}
