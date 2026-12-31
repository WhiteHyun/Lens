import AppKit
import Testing
@testable import CodeEditorUI

struct CodeLineStartsTests {
  @Test
  func `an empty text is one line`() {
    #expect(CodeLineStarts("").starts == [0])
  }

  @Test
  func `a line break at the end starts a last, empty line`() {
    #expect(CodeLineStarts("a\nb").starts == [0, 2])
    #expect(CodeLineStarts("a\n").starts == [0, 2])
  }

  @Test
  func `a carriage return and line feed is one break`() {
    #expect(CodeLineStarts("a\r\nb\rc").starts == [0, 3, 5])
  }

  @Test
  func `a character belongs to the line it is on`() {
    let lines = CodeLineStarts("a\nbb\nc")
    #expect(lines.starts == [0, 2, 5])
    let found = [0, 1, 2, 4, 5, 6].map(lines.lineIndex(at:))
    #expect(found == [0, 0, 1, 1, 2, 2])
  }
}

@MainActor
struct CodeLineNumberRulerTests {
  private static let size: NSSize = .init(width: 300, height: 100)
  private static let thickness: CGFloat = CodeLineNumberRulerView.minimumThickness
  private static let emptyGutterColumn = 4

  @Test
  func `the gutter draws line numbers and leaves the rest of the rect as it was`() throws {
    let ruler = makeEditor("{\"status\":404}").ruler
    #expect(ruler.bounds.width == Self.thickness)

    let background = try render(nil)
    let drawn = try render(ruler)

    var besideGutter = 0
    var behindNumbers = 0
    var numbers = 0
    for y in 0 ..< Int(Self.size.height) {
      for x in 0 ..< Int(Self.size.width) where drawn.colorAt(x: x, y: y) != background.colorAt(x: x, y: y) {
        if x >= Int(Self.thickness) {
          besideGutter += 1
        } else if x == Self.emptyGutterColumn {
          behindNumbers += 1
        } else {
          numbers += 1
        }
      }
    }
    #expect(besideGutter == 0)
    #expect(behindNumbers == 0)
    #expect(numbers > 0)
  }

  @Test
  func `an empty text has line 1`() {
    let numbers = makeEditor("").ruler.visibleLineLabels().map(\.number)
    #expect(numbers == [1])
  }

  @Test
  func `the empty line after a last line break has a number`() throws {
    let labels = makeEditor("{}\n").ruler.visibleLineLabels()
    let numbers = labels.map(\.number)
    #expect(numbers == [1, 2])
    let first = try #require(labels.first)
    let last = try #require(labels.last)
    #expect(last.row.minY >= first.row.maxY)
  }

  @Test
  func `a wrapped line scrolled past its first row has no number`() throws {
    let wrapped = String(repeating: "x", count: 100)
    let rest = Array(repeating: "line", count: 30).joined(separator: "\n")
    let editor = makeEditor(wrapped + "\n" + rest)

    let atTop = editor.ruler.visibleLineLabels()
    let first = try #require(atTop.first)
    let second = try #require(atTop.dropFirst().first)
    #expect(first.number == 1)
    #expect(second.number == 2)
    #expect(second.row.minY >= first.row.maxY + first.row.height)

    scroll(editor, to: first.row.maxY + 1)
    let top = editor.textView.visibleRect.minY
    #expect(top >= first.row.maxY)
    #expect(top < second.row.minY)
    let numbers = editor.ruler.visibleLineLabels().map(\.number)
    #expect(numbers.first == 2)
  }

  @Test
  func `the empty line after a last line break has a number when it alone is in view`() throws {
    let lines = Array(repeating: "line", count: 10).joined(separator: "\n") + "\n"
    let editor = makeEditor(lines, height: 20)
    let last = try #require(makeEditor(lines, height: 400).ruler.visibleLineLabels().last)
    #expect(last.number == 11)

    scroll(editor, to: last.row.minY)
    #expect(editor.textView.visibleRect.minY >= last.row.minY - 0.5)
    let numbers = editor.ruler.visibleLineLabels().map(\.number)
    #expect(numbers == [11])
  }

  @Test
  func `numbers count from the top of the text, far down a long one`() throws {
    let editor = makeEditor(Array(repeating: "line", count: 500).joined(separator: "\n"))
    scroll(editor, to: editor.textView.frame.height - Self.size.height)

    let labels = editor.ruler.visibleLineLabels()
    #expect(labels.last?.number == 500)
    let numbers = labels.map(\.number)
    let first = try #require(numbers.first)
    #expect(numbers == Array(first ... 500))
  }

  @Test
  func `numbers follow the text when it changes`() {
    let editor = makeEditor("a\nb")
    #expect(editor.ruler.visibleLineLabels().map(\.number) == [1, 2])

    editor.textView.textStorage?.replaceCharacters(in: NSRange(location: 3, length: 0), with: "\nc")
    #expect(editor.ruler.visibleLineLabels().map(\.number) == [1, 2, 3])

    editor.textView.string = "only"
    #expect(editor.ruler.visibleLineLabels().map(\.number) == [1])
  }

  @Test
  func `scrolling reuses the line starts and an edit counts them again`() {
    let editor = makeEditor(Array(repeating: "line", count: 100).joined(separator: "\n"))
    _ = editor.ruler.visibleLineLabels()
    #expect(editor.ruler.lineStartsBuildCount == 1)

    for y in stride(from: CGFloat(100), through: 1000, by: 100) {
      scroll(editor, to: y)
      _ = editor.ruler.visibleLineLabels()
    }
    #expect(editor.ruler.lineStartsBuildCount == 1)

    let storage = editor.textView.textStorage
    storage?.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 4))
    _ = editor.ruler.visibleLineLabels()
    #expect(editor.ruler.lineStartsBuildCount == 1)

    storage?.replaceCharacters(in: NSRange(location: 0, length: 0), with: "\n")
    _ = editor.ruler.visibleLineLabels()
    #expect(editor.ruler.lineStartsBuildCount == 2)
  }

  @Test
  func `the gutter is wide enough for the last line's number`() {
    let minimum = CodeLineNumberRulerView.minimumThickness
    #expect(CodeLineNumberRulerView.thickness(forLineCount: 1) == minimum)
    #expect(CodeLineNumberRulerView.thickness(forLineCount: 99999) == minimum)
    let sixDigits = CodeLineNumberRulerView.thickness(forLineCount: 100_000)
    let widest = ("888888" as NSString).size(withAttributes: [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    ])
    #expect(sixDigits > minimum)
    #expect(sixDigits >= widest.width + 8)
  }

  @Test
  func `drawing a six-digit text widens the gutter`() async throws {
    let editor = makeEditor(String(repeating: "\n", count: 100_000), layOut: false)
    _ = try render(editor.ruler)
    try await Task.sleep(for: .milliseconds(50))
    #expect(editor.ruler.ruleThickness == CodeLineNumberRulerView.thickness(forLineCount: 100_001))
  }

  private struct Editor {
    let scrollView: NSScrollView
    let textView: NSTextView
    let ruler: CodeLineNumberRulerView
    let storage: NSTextStorage
  }

  private func makeEditor(_ text: String, height: CGFloat? = nil, layOut: Bool = true) -> Editor {
    let size = NSSize(width: Self.size.width, height: height ?? Self.size.height)
    let textContainer = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    textContainer.widthTracksTextView = true
    textContainer.lineFragmentPadding = 8
    let layoutManager = NSLayoutManager()
    layoutManager.addTextContainer(textContainer)
    let storage = NSTextStorage()
    storage.addLayoutManager(layoutManager)

    let scrollView = NSScrollView(frame: NSRect(origin: .zero, size: size))
    let textView = NSTextView(frame: NSRect(origin: .zero, size: size), textContainer: textContainer)
    textView.font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    textView.textContainerInset = NSSize(width: 0, height: 10)
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.minSize = .zero
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.string = text
    scrollView.documentView = textView
    let ruler = CodeLineNumberRulerView(scrollView: scrollView, orientation: .verticalRuler)
    ruler.clientView = textView
    ruler.textView = textView
    ruler.ruleThickness = Self.thickness
    scrollView.verticalRulerView = ruler
    scrollView.hasVerticalRuler = true
    scrollView.rulersVisible = true
    scrollView.layoutSubtreeIfNeeded()
    if layOut {
      layoutManager.ensureLayout(for: textContainer)
      textView.sizeToFit()
    }
    return Editor(scrollView: scrollView, textView: textView, ruler: ruler, storage: storage)
  }

  private func scroll(_ editor: Editor, to y: CGFloat) {
    let clip = editor.scrollView.contentView
    let target = editor.textView.convert(NSPoint(x: 0, y: y), to: clip)
    clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: target.y))
    editor.scrollView.reflectScrolledClipView(clip)
  }

  private func render(_ ruler: CodeLineNumberRulerView?) throws -> NSBitmapImageRep {
    let bitmap = try #require(
      NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(Self.size.width),
        pixelsHigh: Int(Self.size.height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0,
      )
    )
    let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
      let whole = NSRect(origin: .zero, size: Self.size)
      NSColor.red.setFill()
      whole.fill()
      ruler?.draw(whole)
    }
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap
  }
}
