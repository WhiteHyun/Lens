import AppKit
import ComposableArchitecture
import Foundation
import SwiftUI
import Testing
@testable import DeviceStatusFeature

@MainActor
struct DeviceStatusCardActionTests {
  @Test
  func `each state has the one thing to do next, and a problem has none`() {
    #expect(DeviceStatusCardState.stopped.headerAction == .startProxy)
    #expect(DeviceStatusCardState.starting.headerAction == nil)
    #expect(DeviceStatusCardState.healthy.headerAction == .pauseCapture)
    #expect(DeviceStatusCardState.paused.headerAction == .resumeCapture)
    #expect(DeviceStatusCardState.recording.headerAction == .stopRecording)
    #expect(DeviceStatusCardState.warning(.vpnDetected).headerAction == nil)
    #expect(DeviceStatusCardState.warning(.persistenceSafeMode).headerAction == nil)
  }

  @Test(arguments: [
    (DeviceStatusCardState.stopped, "Start Proxy", "start"),
    (.healthy, "Pause Capture", "pause"),
    (.paused, "Resume Capture", "resume"),
    (.recording, "Stop Recording", "stop recording"),
  ])
  func `the closed card does it in one press and stays closed`(
    state: DeviceStatusCardState,
    title: String,
    sent: String,
  ) async throws {
    let card = try HostedCard(state)
    let button = try #require(try await card.actionButton())
    #expect(button.accessibilityLabel?() == title)
    #expect(button.accessibilityFrame?().size == CGSize(width: 28, height: 28))

    #expect(button.accessibilityPerformPress?() == true)
    #expect(card.sent.value == [sent])
    #expect(!card.isExpanded)
  }

  @Test(arguments: [DeviceStatusCardState.starting, .warning(.helperNotInstalled)])
  func `a card with no one thing to do has no button`(state: DeviceStatusCardState) async throws {
    let card = try HostedCard(state)
    #expect(try await card.header() != nil)
    #expect(try await card.actionButton() == nil)
  }

  @Test
  func `the rest of the header opens the card and does nothing else`() async throws {
    let card = try HostedCard(.healthy)
    let header = try #require(try await card.header())
    #expect(header.accessibilityPerformPress?() == true)
    #expect(card.isExpanded)
    #expect(card.sent.value.isEmpty)
    #expect(try await card.actionButton() == nil)
  }

  @Test
  func `the open card has it in words, so the button goes`() async throws {
    let card = try HostedCard(.healthy, isExpanded: true)
    #expect(try await card.header() != nil)
    #expect(try await card.actionButton() == nil)
  }
}

@MainActor
private final class HostedCard {
  let sent: LockIsolated<[String]> = .init([])
  private let defaults: UserDefaults
  private let suite: String
  private let host: NSView
  private let window: NSWindow

  init(_ state: DeviceStatusCardState, isExpanded: Bool = false) throws {
    _ = NSApplication.shared
    suite = "com.whitehyun.Lens.DeviceStatusCardActionTests.\(UUID().uuidString)"
    defaults = try #require(UserDefaults(suiteName: suite))
    defaults.set(isExpanded, forKey: "deviceStatusCardExpanded")
    let store = Store(initialState: DeviceStatusFeature.State()) { [sent] in
      Reduce<DeviceStatusFeature.State, DeviceStatusFeature.Action> { _, action in
        switch action {
        case .pauseCaptureButtonTapped: sent.withValue { $0.append("pause") }
        case .resumeCaptureButtonTapped: sent.withValue { $0.append("resume") }
        case .stopRecordingButtonTapped: sent.withValue { $0.append("stop recording") }
        default: break
        }
        return .none
      }
    }
    host = NSHostingView(
      rootView: DeviceStatusCard(store: store, forcedState: state) { [sent] in
        sent.withValue { $0.append("start") }
      }
      .defaultAppStorage(defaults)
      .frame(width: 236, height: 400, alignment: .top)
    )
    window = NSWindow(
      contentRect: CGRect(x: -20000, y: -20000, width: 236, height: 400),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
  }

  isolated deinit {
    window.close()
    defaults.removePersistentDomain(forName: suite)
  }

  var isExpanded: Bool {
    defaults.bool(forKey: "deviceStatusCardExpanded")
  }

  func header() async throws -> AnyObject? {
    try await element("deviceStatusCard")
  }

  func actionButton() async throws -> AnyObject? {
    try await element("deviceStatusCard-action")
  }

  private func element(_ identifier: String) async throws -> AnyObject? {
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    for _ in 0 ..< 5 {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(25))
    }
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
