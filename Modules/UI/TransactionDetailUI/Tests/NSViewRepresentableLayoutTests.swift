import CoreGraphics
import SwiftUI
import Testing
@testable import TransactionDetailUI

@MainActor
struct NSViewRepresentableLayoutTests {
  @Test
  func `nil falls back to default`() {
    #expect(NSViewRepresentableLayout.clamp(nil, fallback: 300) == 300)
  }

  @Test
  func `infinity falls back to default`() {
    #expect(NSViewRepresentableLayout.clamp(.infinity, fallback: 300) == 300)
  }

  @Test
  func `negative infinity falls back to default`() {
    #expect(NSViewRepresentableLayout.clamp(-.infinity, fallback: 300) == 300)
  }

  @Test
  func `NaN falls back to default`() {
    #expect(NSViewRepresentableLayout.clamp(.nan, fallback: 300) == 300)
  }

  @Test
  func `zero falls back to default`() {
    #expect(NSViewRepresentableLayout.clamp(0, fallback: 300) == 300)
  }

  @Test
  func `negative falls back to default`() {
    #expect(NSViewRepresentableLayout.clamp(-50, fallback: 300) == 300)
  }

  @Test
  func `greatestFiniteMagnitude falls back to default`() {
    #expect(NSViewRepresentableLayout.clamp(.greatestFiniteMagnitude, fallback: 300) == 300)
  }

  @Test
  func `value above maxDimension falls back`() {
    let oversized = NSViewRepresentableLayout.maxDimension + 1
    #expect(NSViewRepresentableLayout.clamp(oversized, fallback: 300) == 300)
  }

  @Test
  func `value at maxDimension is preserved`() {
    let limit = NSViewRepresentableLayout.maxDimension
    #expect(NSViewRepresentableLayout.clamp(limit, fallback: 300) == limit)
  }

  @Test
  func `reasonable value is preserved`() {
    #expect(NSViewRepresentableLayout.clamp(640, fallback: 300) == 640)
  }

  @Test
  func `infinite width is replaced with default`() {
    let proposal = ProposedViewSize(width: .infinity, height: 200)
    let size = NSViewRepresentableLayout.size(
      from: proposal,
      defaultWidth: 300,
      fallbackHeight: 400,
    )
    #expect(size.width == 300)
    #expect(size.height == 200)
  }

  @Test
  func `infinite height is replaced with fallback`() {
    let proposal = ProposedViewSize(width: 640, height: .infinity)
    let size = NSViewRepresentableLayout.size(
      from: proposal,
      defaultWidth: 300,
      fallbackHeight: 400,
    )
    #expect(size.width == 640)
    #expect(size.height == 400)
  }

  @Test
  func `both infinite returns defaults`() {
    let proposal = ProposedViewSize(width: .infinity, height: .infinity)
    let size = NSViewRepresentableLayout.size(
      from: proposal,
      defaultWidth: 300,
      fallbackHeight: 400,
    )
    #expect(size.width == 300)
    #expect(size.height == 400)
  }

  @Test
  func `unspecified proposal returns defaults`() {
    let size = NSViewRepresentableLayout.size(
      from: .unspecified,
      defaultWidth: 300,
      fallbackHeight: 400,
    )
    #expect(size.width == 300)
    #expect(size.height == 400)
  }

  @Test
  func `bounded proposal is preserved`() {
    let proposal = ProposedViewSize(width: 640, height: 320)
    let size = NSViewRepresentableLayout.size(
      from: proposal,
      defaultWidth: 300,
      fallbackHeight: 400,
    )
    #expect(size.width == 640)
    #expect(size.height == 320)
  }

  @Test
  func `result is always finite`() {
    let pathological = ProposedViewSize(
      width: .infinity,
      height: .greatestFiniteMagnitude,
    )
    let size = NSViewRepresentableLayout.size(
      from: pathological,
      defaultWidth: 300,
      fallbackHeight: 400,
    )
    #expect(size.width.isFinite)
    #expect(size.height.isFinite)
    #expect(size.width <= NSViewRepresentableLayout.maxDimension)
    #expect(size.height <= NSViewRepresentableLayout.maxDimension)
  }
}
