import AppKit
import Testing
@testable import TransactionDetailUI

struct TextViewerLineIndexTests {
  @Test
  func `UTF-16 locations resolve to their logical line`() {
    let lineStarts = [0, 4, 10, 18]

    #expect(TextViewerLineIndex.line(containingUTF16Location: 0, lineStarts: lineStarts) == 0)
    #expect(TextViewerLineIndex.line(containingUTF16Location: 3, lineStarts: lineStarts) == 0)
    #expect(TextViewerLineIndex.line(containingUTF16Location: 4, lineStarts: lineStarts) == 1)
    #expect(TextViewerLineIndex.line(containingUTF16Location: 17, lineStarts: lineStarts) == 2)
    #expect(TextViewerLineIndex.line(containingUTF16Location: 18, lineStarts: lineStarts) == 3)
    #expect(TextViewerLineIndex.line(containingUTF16Location: 100, lineStarts: lineStarts) == 3)
  }

  @Test
  func `empty and negative locations are handled safely`() {
    #expect(TextViewerLineIndex.line(containingUTF16Location: 0, lineStarts: []) == nil)
    #expect(TextViewerLineIndex.line(containingUTF16Location: -20, lineStarts: [0, 4]) == 0)
  }
}

@MainActor
struct TextViewerConfigurationTests {
  @Test
  func `read-only viewer enables native incremental find`() {
    let textView = NSTextView()

    TextViewerConfiguration.configure(textView)

    #expect(!textView.isEditable)
    #expect(textView.isSelectable)
    #expect(textView.usesFindBar)
    #expect(textView.isIncrementalSearchingEnabled)
    #expect(!textView.isContinuousSpellCheckingEnabled)
    #expect(!textView.isGrammarCheckingEnabled)
    #expect(!textView.isAutomaticLinkDetectionEnabled)
  }
}
