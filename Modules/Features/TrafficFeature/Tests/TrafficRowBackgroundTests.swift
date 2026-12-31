import AppKit
import ProxyEngine
import SwiftUI
import Testing
@testable import TrafficFeature

@MainActor
struct TrafficRowBackgroundTests {
  private static let size: CGSize = .init(width: 60, height: 24)

  @Test(arguments: [false, true])
  func `the color has a strip at the leading edge, also while the row is selected`(isSelected: Bool) throws {
    let row = try picture(.red, isSelected: isSelected)
    #expect(try opacity(of: row, at: TrafficRowBackground.stripWidth - 0.5) > 0.9)
    let beside = try opacity(of: row, at: TrafficRowBackground.stripWidth + 1.5)
    #expect(beside > 0)
    #expect(beside < 0.5)
  }

  @Test(arguments: [false, true])
  func `without a color there is no strip`(isSelected: Bool) throws {
    let row = try picture(nil, isSelected: isSelected)
    let edge = try opacity(of: row, at: 0.5)
    #expect(try edge == opacity(of: row, at: Self.size.width / 2))
    #expect(edge < 0.5)
  }

  private func picture(_ color: HighlightColor?, isSelected: Bool) throws -> NSBitmapImageRep {
    let request = try HttpTransaction(
      sequenceNumber: 1,
      method: "GET",
      url: #require(URL(string: "https://example.com/1")),
      host: "example.com",
      requestHeaders: [],
      requestBody: nil,
      requestSize: 0,
      isHTTPS: true,
    )
    request.highlightColor = color
    let background = TrafficRowBackground(
      transaction: request,
      isSelected: isSelected,
      isListFocused: true,
      isShaded: true,
    )
    let host = NSHostingView(rootView: background.frame(width: Self.size.width, height: Self.size.height))
    let window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -20000, y: -30000), size: Self.size),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false,
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    defer { window.close() }
    host.layoutSubtreeIfNeeded()
    let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: picture)
    return picture
  }

  private func opacity(of picture: NSBitmapImageRep, at x: CGFloat) throws -> CGFloat {
    let scale = CGFloat(picture.pixelsWide) / Self.size.width
    let pixel = try #require(picture.colorAt(x: Int(x * scale), y: picture.pixelsHigh / 2))
    return pixel.alphaComponent
  }
}
