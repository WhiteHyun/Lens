import AppKit
import DesignTokens
import LensFoundation
import SwiftUI

struct RawTextView: View {
  let text: String
  var isDecompressed = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      LongText(text: text)
      if isDecompressed {
        Text("The body is shown decompressed. Its bytes are unchanged.")
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .padding(8)
      }
    }
  }
}

private struct LongText: NSViewRepresentable {
  let text: String

  private final class TextView: NSTextView {
    override func keyDown(with event: NSEvent) {
      if event.isReturn {
        nextResponder?.keyDown(with: event)
      } else {
        super.keyDown(with: event)
      }
    }
  }

  final class Coordinator {
    var shown = ""
  }

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context _: Context) -> NSScrollView {
    let scrollView = TextView.scrollableTextView()
    scrollView.drawsBackground = false
    if let textView = scrollView.documentView as? NSTextView {
      textView.isEditable = false
      textView.drawsBackground = false
      textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
      textView.textColor = .labelColor
      textView.textContainerInset = NSSize(width: 3, height: 8)
      textView.setAccessibilityLabel(String(localized: "Raw"))
    }
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    guard !context.coordinator.shown.hasSameBytes(as: text) else { return }
    context.coordinator.shown = text
    (scrollView.documentView as? NSTextView)?.string = text
  }
}
