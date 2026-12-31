import DesignTokens
import MotionUI
import ProxyEngine
import SwiftUI
import SyntaxHighlightUI

struct JSONTreeView: View {
  let node: JSONNode

  @State private var keyColumnWidth: CGFloat = 300

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      TreeHeader(keyColumnWidth: keyColumnWidth)
      Divider()
      LazyVStack(alignment: .leading, spacing: 0) {
        NodeRow(
          node: node,
          key: "Root",
          depth: 0,
          keyColumnWidth: keyColumnWidth,
        )
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      GeometryReader { proxy in
        Color.clear.preference(key: TreeWidthKey.self, value: proxy.size.width)
      }
    )
    .onPreferenceChange(TreeWidthKey.self) { width in
      guard width > 0 else { return }
      let newWidth = max(width * 0.42, min(200, width / 2))
      if abs(newWidth - keyColumnWidth) > 1 {
        keyColumnWidth = newWidth
      }
    }
  }
}

private struct TreeWidthKey: PreferenceKey {
  static var defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}

private struct TreeHeader: View {
  let keyColumnWidth: CGFloat

  var body: some View {
    HStack(spacing: 0) {
      Text("Key")
        .padding(.leading, AppLayout.Padding.sm)
        .frame(width: keyColumnWidth, alignment: .leading)
      Text("Value")
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .font(.system(.body, design: .monospaced))
    .fontWeight(.medium)
    .foregroundStyle(.secondary)
    .padding(.vertical, AppLayout.Padding.xs)
  }
}

private enum TreeLayout {
  static let indentWidth: CGFloat = 20
  static let chevronWidth: CGFloat = 16
}

private struct NodeRow: View {
  let node: JSONNode
  let key: String?
  let depth: Int
  let keyColumnWidth: CGFloat

  var body: some View {
    switch node {
    case let .object(_, children):
      ContainerRow(
        key: key,
        summary: "Object(\(children.count) items)",
        depth: depth,
        keyColumnWidth: keyColumnWidth,
        defaultExpanded: depth == 0,
      ) {
        ForEach(children, id: \.value.id) { pair in
          NodeRow(
            node: pair.value,
            key: pair.key,
            depth: depth + 1,
            keyColumnWidth: keyColumnWidth,
          )
        }
      }

    case let .array(_, elements):
      ContainerRow(
        key: key,
        summary: "Array(\(elements.count) items)",
        depth: depth,
        keyColumnWidth: keyColumnWidth,
        defaultExpanded: depth == 0,
      ) {
        ForEach(Array(elements.enumerated()), id: \.element.id) { index, element in
          NodeRow(
            node: element,
            key: "Index \(index)",
            depth: depth + 1,
            keyColumnWidth: keyColumnWidth,
          )
        }
      }

    case let .string(_, value):
      LeafRow(key: key, text: "\"\(value)\"", color: SyntaxRole.string.color, depth: depth, keyColumnWidth: keyColumnWidth)

    case let .number(_, value):
      LeafRow(key: key, text: value.stringValue, color: SyntaxRole.number.color, depth: depth, keyColumnWidth: keyColumnWidth)

    case let .bool(_, value):
      LeafRow(
        key: key,
        text: value ? "true" : "false",
        color: SyntaxRole.keyword.color,
        depth: depth,
        keyColumnWidth: keyColumnWidth,
      )

    case .null:
      LeafRow(key: key, text: "null", color: SyntaxRole.null.color, depth: depth, keyColumnWidth: keyColumnWidth)
    }
  }
}

private struct ContainerRow<Content: View>: View {
  let key: String?
  let summary: String
  let depth: Int
  let keyColumnWidth: CGFloat
  let defaultExpanded: Bool
  @ViewBuilder let content: Content

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isExpanded: Bool

  init(
    key: String?,
    summary: String,
    depth: Int,
    keyColumnWidth: CGFloat,
    defaultExpanded: Bool,
    @ViewBuilder content: () -> Content,
  ) {
    self.key = key
    self.summary = summary
    self.depth = depth
    self.keyColumnWidth = keyColumnWidth
    self.defaultExpanded = defaultExpanded
    self.content = content()
    _isExpanded = State(initialValue: defaultExpanded)
  }

  var body: some View {
    HStack(spacing: 0) {
      HStack(spacing: AppLayout.Padding.xs) {
        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
          .font(.system(size: 9, weight: .bold))
          .foregroundStyle(.secondary)
          .frame(width: TreeLayout.chevronWidth, alignment: .center)

        if let key {
          Text(key)
            .font(.system(.body, design: .monospaced))
            .fontWeight(.medium)
            .foregroundStyle(.green)
            .textSelection(.enabled)
        }
      }
      .padding(.leading, CGFloat(depth) * TreeLayout.indentWidth + AppLayout.Padding.sm)
      .frame(width: keyColumnWidth, alignment: .leading)

      Text(summary)
        .font(.system(.body, design: .monospaced))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.vertical, AppLayout.Padding.xs)
    .contentShape(Rectangle())
    .onTapGesture {
      withAnimation(.lensToggle.unlessReduced(reduceMotion)) {
        isExpanded.toggle()
      }
    }
    .allowsWindowActivationEvents()

    if isExpanded {
      content
    }
  }
}

private struct LeafRow: View {
  let key: String?
  let text: String
  let color: Color
  let depth: Int
  let keyColumnWidth: CGFloat

  var body: some View {
    HStack(spacing: 0) {
      HStack(spacing: AppLayout.Padding.xs) {
        Color.clear
          .frame(width: TreeLayout.chevronWidth)

        if let key {
          Text(key)
            .font(.system(.body, design: .monospaced))
            .fontWeight(.medium)
            .foregroundStyle(.green)
            .textSelection(.enabled)
        }
      }
      .padding(.leading, CGFloat(depth) * TreeLayout.indentWidth + AppLayout.Padding.sm)
      .frame(width: keyColumnWidth, alignment: .leading)

      Text(text)
        .font(.system(.body, design: .monospaced))
        .foregroundStyle(color)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.vertical, AppLayout.Padding.xs)
  }
}
