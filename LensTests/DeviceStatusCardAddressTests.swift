import AppKit
import ComposableArchitecture
import DeviceStatusClient
import DeviceStatusFeature
import SetupClient
import SwiftUI
import Testing
@testable import Lens

@MainActor
struct DeviceStatusCardAddressTests {
  private nonisolated static let host = "192.168.0.214"
  private nonisolated static let port = "9090"
  private nonisolated static let expandedKey = "deviceStatusCardExpanded"
  private nonisolated static let textLeading: CGFloat = 28
  private nonisolated static let addressLine: CGFloat = 36
  private nonisolated static let titleLine: CGFloat = 18
  private nonisolated static let hostX: CGFloat = textLeading + 20
  private nonisolated static let portX: CGFloat = textLeading + 14 * 6.6 + 13

  @Test
  func `clicks copy the address and the port where each is drawn`() async throws {
    let mounted = try await Self.mount()
    defer { mounted.close() }

    var hostDepths = [CGFloat]()
    for depth in stride(from: CGFloat(3), through: 57, by: 2)
      where try await mounted.click(x: Self.hostX, fromTop: depth) == Self.host {
      hostDepths.append(depth)
    }
    let top = try #require(hostDepths.first)
    let bottom = try #require(hostDepths.last)
    #expect(top > 24)
    #expect((10 ... 22).contains(bottom - top))

    var hostOffsets = [CGFloat]()
    var portOffsets = [CGFloat]()
    for offset in stride(from: CGFloat(2), through: 234, by: 2) {
      switch try await mounted.click(x: offset, fromTop: (top + bottom) / 2) {
      case Self.host: hostOffsets.append(offset)
      case Self.port: portOffsets.append(offset)
      default: break
      }
    }
    let hostLeading = try #require(hostOffsets.first)
    let hostTrailing = try #require(hostOffsets.last)
    let portLeading = try #require(portOffsets.first)
    let portTrailing = try #require(portOffsets.last)
    #expect(abs(hostLeading - (Self.textLeading - 2)) <= 3)
    #expect((80 ... 100).contains(hostTrailing - hostLeading))
    #expect(portLeading > hostTrailing)
    #expect(portLeading - hostTrailing < 8)
    #expect((22 ... 40).contains(portTrailing - portLeading))
  }

  @Test
  func `clicks on the address and the port leave the card closed, and one beside them opens it`() async throws {
    let mounted = try await Self.mount()
    defer { mounted.close() }

    #expect(try await mounted.click(x: Self.hostX, fromTop: Self.addressLine) == Self.host)
    #expect(try await mounted.click(x: Self.portX, fromTop: Self.addressLine) == Self.port)
    #expect(mounted.defaults.bool(forKey: Self.expandedKey) == false)

    #expect(try await mounted.click(x: Self.hostX, fromTop: Self.titleLine) == nil)
    #expect(mounted.defaults.bool(forKey: Self.expandedKey))
  }

  @MainActor
  private struct Mounted {
    let window: NSWindow
    let pasteboard: NSPasteboard
    let defaults: UserDefaults
    let suite: String

    func click(x: CGFloat, fromTop: CGFloat) async throws -> String? {
      pasteboard.clearContents()
      let point = NSPoint(x: x, y: window.frame.height - fromTop)
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(
          with: type,
          location: point,
          modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: window.windowNumber,
          context: nil,
          eventNumber: 0,
          clickCount: 1,
          pressure: 1,
        ))
        window.sendEvent(event)
      }
      try await Task.sleep(for: .milliseconds(20))
      return pasteboard.string(forType: .string)
    }

    func close() {
      window.orderOut(nil)
      pasteboard.releaseGlobally()
      defaults.removePersistentDomain(forName: suite)
    }
  }

  private struct MountFailure: Error {
  }

  private static func mount() async throws -> Mounted {
    let suite = "com.whitehyun.Lens.DeviceStatusCardAddressTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let pasteboard = NSPasteboard.withUniqueName()

    var state = DeviceStatusFeature.State()
    state.status = DeviceStatus(
      isProxyRunning: true,
      helper: .installed,
      isSystemProxyEnabled: true,
      certificate: CertificateTrust(status: .installed),
      endpointAddress: "\(host):\(port)",
    )
    let store = Store(initialState: state) {
      EmptyReducer<DeviceStatusFeature.State, DeviceStatusFeature.Action>()
    }
    let size = NSSize(width: 236, height: 400)
    let root = NSHostingView(
      rootView: DeviceStatusCard(store: store, forcedState: .healthy, pasteboard: pasteboard) {
      }
      .defaultAppStorage(defaults)
      .frame(width: size.width, height: size.height, alignment: .top)
    )
    let window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = root
    window.orderFrontRegardless()
    root.layoutSubtreeIfNeeded()
    let mounted = Mounted(window: window, pasteboard: pasteboard, defaults: defaults, suite: suite)

    for _ in 0 ..< 60 {
      if try await mounted.click(x: hostX, fromTop: addressLine) == host {
        defaults.set(false, forKey: expandedKey)
        try await Task.sleep(for: .milliseconds(50))
        return mounted
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    mounted.close()
    throw MountFailure()
  }
}
