import AppKit
import ButtonsUI
import DesignTokens
import MotionUI
import SwiftUI
import TooltipUI

public struct BodyEditor<Fields: View>: View {
  @Binding var text: String
  @Binding var format: CodeEditorFormat
  let formats: [CodeEditorFormat]
  let height: CGFloat?
  let minHeight: CGFloat
  let place: BodyEditorPlace?
  let jsonButton: BodyEditorButton?
  let accessibilityLabel: Text?
  let peerCarets: [Int]
  let onCaret: ((Int?, Bool) -> Void)?
  let detectsJSON: Bool
  let document: AnyHashable?
  let fields: Fields?

  @Environment(\.isEnabled) private var isEnabled

  @AppStorage private var savedHeight: Double
  @State private var draggedHeight: CGFloat?
  @State private var dragStartHeight: CGFloat?
  @State private var contentHeight: CGFloat = 0
  @State private var editor: CodeTextEditorController = .init()

  public init(
    text: Binding<String>,
    format: Binding<CodeEditorFormat>,
    formats: [CodeEditorFormat] = CodeEditorFormat.allCases,
    height: CGFloat? = 200,
    minHeight: CGFloat = 120,
    resizableAs place: BodyEditorPlace? = nil,
    jsonButton: BodyEditorButton? = nil,
    accessibilityLabel: Text? = nil,
    peerCarets: [Int] = [],
    onCaret: ((Int?, Bool) -> Void)? = nil,
    detectsJSON: Bool = true,
    document: AnyHashable? = nil,
    fields: Fields?,
  ) {
    _text = text
    _format = format
    self.formats = formats
    self.height = height
    self.minHeight = minHeight
    self.place = place
    self.jsonButton = jsonButton
    self.accessibilityLabel = accessibilityLabel
    self.peerCarets = peerCarets
    self.onCaret = onCaret
    self.detectsJSON = detectsJSON
    self.document = document
    self.fields = fields
    _savedHeight = AppStorage(wrappedValue: 0, place?.storageKey ?? "bodyEditorHeight.none")
  }

  public var body: some View {
    let issue = issue
    VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
      toolbar(canRewrite: issue == nil && !isBlank)
      if let fields {
        fields
      } else {
        textEditor
      }
      if let issue {
        Label(issueText(issue), systemImage: "exclamationmark.triangle.fill")
          .font(.appCaption)
          .foregroundStyle(Color.lensTextWarning)
          .accessibilityIdentifier("bodyEditorInvalidJSON")
      }
    }
    .onChange(of: EditedText(document: document, text: text)) { old, new in
      if
        detectsJSON, fields == nil, old.document == new.document,
        old.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, format != .json,
        formats.contains(.json), JSONBodyText.looksLikeJSON(new.text) {
        format = .json
      }
    }
  }

  private var textEditor: some View {
    CodeTextEditor(
      text: $text,
      format: format,
      document: document,
      peerCarets: peerCarets,
      onCaret: onCaret,
      contentHeightLimit: BodyEditorHeight.maximum,
      onContentHeightChange: sizing == nil ? nil : { contentHeight = $0 },
    )
    .controlled(by: editor)
    .frame(minHeight: shownHeight ?? minHeight, maxHeight: shownHeight ?? .infinity)
    .background(Color.lensBackgroundDefault, in: editorShape)
    .clipShape(editorShape)
    .overlay(editorShape.stroke(Color.lensBorderDefault))
    .accessibilityIdentifier("bodyEditor")
    .modifier(OptionalAccessibilityLabel(label: accessibilityLabel))
    .overlay(alignment: .bottom) {
      if let sizing, let shownHeight {
        BodyEditorResizeHandle(
          height: shownHeight,
          onDrag: { translation in edgeDragged(by: translation, sizing: sizing) },
          onDragEnd: { edgeDragEnded(sizing: sizing) },
          onReset: { savedHeight = 0 },
          onStep: { step in savedHeight = sizing.saved(for: sizing.dragged(from: shownHeight, by: step)) },
        )
      }
    }
  }

  private struct EditedText: Equatable {
    var document: AnyHashable?
    var text: String
  }

  private func toolbar(canRewrite: Bool) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Picker("Body Format", selection: $format) {
        ForEach(formats) { format in
          Text(label(for: format)).tag(format)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .controlSize(.small)
      .fixedSize()

      Spacer(minLength: 0)

      if format == .json {
        Group {
          Button("Format") { formatTapped() }
            .lensTooltip("Indent the JSON, one value per line")
            .accessibilityIdentifier("bodyEditorFormat")
          Button("Minify") { minifyTapped() }
            .lensTooltip("Remove the whitespace between values")
            .accessibilityIdentifier("bodyEditorMinify")
        }
        .buttonStyle(.lensQuiet)
        .disabled(!canRewrite)

        if let jsonButton {
          Button(action: jsonButton.action) {
            Text(jsonButton.title)
              .foregroundStyle(jsonButton.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
          }
          .buttonStyle(.lensQuiet)
          .environment(\.isEnabled, jsonButton.onlyReads || isEnabled)
          .lensTooltip(jsonButton.tooltip)
          .accessibilityAddTraits(jsonButton.isOn ? .isSelected : [])
          .accessibilityIdentifier(jsonButton.identifier)
        }
      }

      if let sizing {
        sizeButton(sizing: sizing)
      }
    }
  }

  private var sizing: BodyEditorHeight? {
    guard fields == nil, place != nil, let height else { return nil }
    return BodyEditorHeight(defaultHeight: height)
  }

  private var shownHeight: CGFloat? {
    guard let sizing else { return height }
    return draggedHeight ?? sizing.height(saved: savedHeight, contentHeight: contentHeight)
  }

  private func sizeButton(sizing: BodyEditorHeight) -> some View {
    let isAtDefault = savedHeight == 0
    return Button {
      savedHeight = sizing.toggled(saved: savedHeight, contentHeight: contentHeight)
    } label: {
      Image(systemName: isAtDefault ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
        .frame(width: 18)
    }
    .buttonStyle(.lensQuiet)
    .disabled(isAtDefault && !sizing.canFit(contentHeight))
    .lensTooltip(isAtDefault ? "Show all lines" : "Back to the default height")
    .accessibilityLabel(isAtDefault ? "Show all lines" : "Back to the default height")
    .accessibilityIdentifier("bodyEditorSize")
  }

  private func edgeDragged(by translation: CGFloat, sizing: BodyEditorHeight) {
    let start = dragStartHeight ?? sizing.height(saved: savedHeight, contentHeight: contentHeight)
    dragStartHeight = start
    draggedHeight = sizing.dragged(from: start, by: translation)
  }

  private func edgeDragEnded(sizing: BodyEditorHeight) {
    if let draggedHeight {
      savedHeight = sizing.saved(for: draggedHeight)
    }
    draggedHeight = nil
    dragStartHeight = nil
  }

  private var issue: JSONBodyText.Issue? {
    guard format == .json, !isBlank else { return nil }
    return JSONBodyText.issue(in: text)
  }

  private var isBlank: Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func formatTapped() {
    if let formatted = JSONBodyText.formatted(text) {
      rewrite(as: formatted, actionName: String(localized: "Format"))
    }
  }

  private func minifyTapped() {
    if let minified = JSONBodyText.minified(text) {
      rewrite(as: minified, actionName: String(localized: "Minify"))
    }
  }

  private func rewrite(as json: String, actionName: String) {
    if !editor.rewrite(as: json, actionName: actionName) {
      text = json
    }
  }

  private func label(for format: CodeEditorFormat) -> String {
    switch format {
    case .json: "JSON"
    case .form: String(localized: "Form")
    case .text: String(localized: "Text")
    }
  }

  private func issueText(_ issue: JSONBodyText.Issue) -> String {
    if let line = issue.line, let column = issue.column {
      return String(localized: "Invalid JSON: line \(line), column \(column)")
    }
    return String(localized: "Invalid JSON")
  }

  private var editorShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous)
  }
}

extension BodyEditor where Fields == EmptyView {
  public init(
    text: Binding<String>,
    format: Binding<CodeEditorFormat>,
    formats: [CodeEditorFormat] = CodeEditorFormat.allCases,
    height: CGFloat? = 200,
    minHeight: CGFloat = 120,
    resizableAs place: BodyEditorPlace? = nil,
    jsonButton: BodyEditorButton? = nil,
    accessibilityLabel: Text? = nil,
    peerCarets: [Int] = [],
    onCaret: ((Int?, Bool) -> Void)? = nil,
    detectsJSON: Bool = true,
    document: AnyHashable? = nil,
  ) {
    self.init(
      text: text,
      format: format,
      formats: formats,
      height: height,
      minHeight: minHeight,
      resizableAs: place,
      jsonButton: jsonButton,
      accessibilityLabel: accessibilityLabel,
      peerCarets: peerCarets,
      onCaret: onCaret,
      detectsJSON: detectsJSON,
      document: document,
      fields: nil,
    )
  }
}

public struct BodyEditorButton {
  let title: LocalizedStringResource
  let tooltip: LocalizedStringResource
  let isOn: Bool
  let onlyReads: Bool
  let identifier: String
  let action: () -> Void

  public init(
    title: LocalizedStringResource,
    tooltip: LocalizedStringResource,
    isOn: Bool,
    onlyReads: Bool = false,
    identifier: String,
    action: @escaping () -> Void,
  ) {
    self.title = title
    self.tooltip = tooltip
    self.isOn = isOn
    self.onlyReads = onlyReads
    self.identifier = identifier
    self.action = action
  }
}

private struct OptionalAccessibilityLabel: ViewModifier {
  let label: Text?

  func body(content: Content) -> some View {
    if let label {
      content.accessibilityLabel(label)
    } else {
      content
    }
  }
}

private struct BodyEditorResizeHandle: View {
  let height: CGFloat
  let onDrag: (CGFloat) -> Void
  let onDragEnd: () -> Void
  let onReset: () -> Void
  let onStep: (CGFloat) -> Void

  @State private var isHovered = false
  @GestureState private var isDragging = false

  private static let band: CGFloat = 8
  private static let step: CGFloat = 40
  private static let dragDistance: CGFloat = 3

  var body: some View {
    Capsule()
      .fill(Color.lensFillNeutral.opacity(0.6))
      .frame(width: 24, height: 2)
      .offset(y: -2)
      .opacity(isHovered || isDragging ? 1 : 0)
      .animation(.lensHover, value: isHovered || isDragging)
      .frame(maxWidth: .infinity)
      .frame(height: Self.band)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: Self.dragDistance, coordinateSpace: .global)
          .updating($isDragging) { _, isDragging, _ in isDragging = true }
          .onChanged { value in
            NSCursor.resizeUpDown.set()
            onDrag(value.translation.height)
          }
      )
      .onChange(of: isDragging) { _, isDragging in
        if !isDragging {
          onDragEnd()
        }
      }
      .onTapGesture(count: 2, perform: onReset)
      .onHover { hovering in
        isHovered = hovering
        if hovering {
          NSCursor.resizeUpDown.push()
        } else {
          NSCursor.pop()
        }
      }
      .onDisappear {
        if isHovered {
          NSCursor.pop()
        }
      }
      .accessibilityElement()
      .accessibilityLabel("Body height")
      .accessibilityValue(Text(verbatim: "\(Int(height))"))
      .accessibilityAdjustableAction { direction in
        switch direction {
        case .increment: onStep(Self.step)
        case .decrement: onStep(-Self.step)
        @unknown default: break
        }
      }
      .accessibilityIdentifier("bodyEditorResizeHandle")
      .offset(y: Self.band / 2)
  }
}
