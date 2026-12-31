import AppKit
import SwiftUI
import Testing
@testable import AlertUI

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct AlertButtonsTests {
  @Test
  func `buttons stand in a row at the end, as wide as their titles`() async throws {
    let discard = try await dangerButton("Discard All")
    let panel = AlertStyle.width - 2 * AlertStyle.horizontalPadding
    #expect(discard.width < panel / 2)
    #expect(abs(discard.height - AlertStyle.buttonHeight) <= 1)
  }

  @Test
  func `titles too long for a row put them one under another, as wide as the panel`() async throws {
    let goOn = try await dangerButton("Cancel Requests and Continue")
    let panel = AlertStyle.width - 2 * AlertStyle.horizontalPadding
    #expect(abs(goOn.width - panel) <= 1)
    #expect(abs(goOn.height - AlertStyle.buttonHeight) <= 1)
  }

  private func dangerButton(_ title: String) async throws -> CGRect {
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .aqua)
    window.contentViewController = NSHostingController(
      rootView: Color.white
        .frame(width: 600, height: 400)
        .lensAlert(isPresented: .constant(true)) {
          AlertContent(title: "Requests in Progress", message: "Message", actions: [
            AlertAction(verbatimTitle: "Cancel", role: .secondary, shortcut: .cancel),
            AlertAction(verbatimTitle: title, role: .destructive),
            AlertAction(verbatimTitle: "Review Requests", role: .primary, shortcut: .return),
          ])
        }
    )
    window.orderFrontRegardless()
    defer { window.close() }
    var last: CGRect?
    while !Task.isCancelled {
      try await Task.sleep(for: .milliseconds(100))
      let drawn = red(in: window)
      if let drawn, drawn == last {
        return drawn
      }
      last = drawn
    }
    throw CancellationError()
  }

  private func red(in window: NSWindow) -> CGRect? {
    guard
      let layer = window.contentView?.superview?.subviews.first(where: { "\(type(of: $0))".contains("DialogHostingView") }),
      let bitmap = layer.bitmapImageRepForCachingDisplay(in: layer.bounds)
    else { return nil }
    layer.cacheDisplay(in: layer.bounds, to: bitmap)
    var found: CGRect?
    var pixel = [0, 0, 0, 0]
    for y in 0 ..< bitmap.pixelsHigh {
      for x in 0 ..< bitmap.pixelsWide {
        bitmap.getPixel(&pixel, atX: x, y: y)
        guard pixel[0] > 150, pixel[1] < 90, pixel[2] < 90 else { continue }
        let place = CGRect(x: x, y: y, width: 1, height: 1)
        found = found?.union(place) ?? place
      }
    }
    let scale = CGFloat(bitmap.pixelsWide) / layer.bounds.width
    return found.map { CGRect(
      x: $0.minX / scale,
      y: $0.minY / scale,
      width: $0.width / scale,
      height: $0.height / scale,
    ) }
  }
}
