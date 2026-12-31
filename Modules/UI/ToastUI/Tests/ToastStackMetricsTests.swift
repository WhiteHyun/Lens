import SwiftUI
import Testing
@testable import ToastUI

struct ToastStackMetricsTests {
  @Test
  func `closed, each older toast shows 8pt below the one in front`() {
    #expect(ToastStackMetrics.tops(of: [36, 36, 36], isOpen: false) == [0, 8, 16])
  }

  @Test
  func `closed, the stack is the front toast and the edges below it`() {
    let front = CGSize(width: 200, height: 36)
    let size = ToastStackMetrics.size(of: [front, front, front], isOpen: false)
    #expect(size == CGSize(width: 200, height: 52))
  }

  @Test
  func `closed, each layer is 5 percent smaller than the one in front`() {
    #expect(ToastStackMetrics.scale(atDepth: 0, isOpen: false) == 1)
    #expect(abs(ToastStackMetrics.scale(atDepth: 1, isOpen: false) - 0.95) < 0.0001)
    #expect(abs(ToastStackMetrics.scale(atDepth: 2, isOpen: false) - 0.9) < 0.0001)
  }

  @Test
  func `open, the toasts are a list 10pt apart at full size`() {
    #expect(ToastStackMetrics.tops(of: [36, 50, 36], isOpen: true) == [0, 46, 106])
    #expect(ToastStackMetrics.scale(atDepth: 2, isOpen: true) == 1)

    let sizes = [CGSize(width: 200, height: 36), CGSize(width: 260, height: 50), CGSize(width: 120, height: 36)]
    #expect(ToastStackMetrics.size(of: sizes, isOpen: true) == CGSize(width: 260, height: 142))
  }

  @Test
  func `a card has its content's size until a newer toast covers it`() {
    let content = CGSize(width: 260, height: 50)
    let offered = ProposedViewSize(width: 120, height: 36)
    #expect(ToastStackMetrics.cardSize(ofContent: content, offered: offered, isCovered: false) == content)
    #expect(
      ToastStackMetrics.cardSize(ofContent: content, offered: offered, isCovered: true)
        == CGSize(width: 120, height: 36)
    )
    #expect(ToastStackMetrics.cardSize(ofContent: content, offered: .unspecified, isCovered: true) == content)
  }

  @Test
  func `a toast's content gets 420pt at most, less over something narrower`() {
    #expect(ToastStackMetrics.contentWidth(in: 900) == 420)
    #expect(ToastStackMetrics.contentWidth(in: 300) == 300)
  }

  @Test
  func `one toast takes the same room open or closed`() {
    let only = [CGSize(width: 200, height: 36)]
    #expect(ToastStackMetrics.size(of: only, isOpen: false) == ToastStackMetrics.size(of: only, isOpen: true))
    #expect(ToastStackMetrics.size(of: [], isOpen: false) == .zero)
  }
}
