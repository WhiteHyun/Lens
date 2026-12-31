import ButtonsUI
import DesignTokens
import Foundation
import MotionUI
import SwiftUI
import TooltipUI

struct DifferenceSections: View {
  let groups: ResponseDifference.Groups
  var ignore: ((String) -> Void)?

  var body: some View {
    section("Request", groups.requests)
    section("Response", groups.responses)
  }

  @ViewBuilder
  private func section(_ title: LocalizedStringKey, _ items: [ResponseDifference]) -> some View {
    if !items.isEmpty {
      HStack {
        Text(title).font(.appHeadline)
        Text(verbatim: "\(items.count)").font(.appCaption).foregroundStyle(.secondary)
      }
      .padding(.top, AppLayout.Padding.xs)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      ForEach(items, id: \.path) { DifferenceRow(change: $0, ignore: ignore) }
    }
  }
}

private struct DifferenceRow: View {
  private static let glyphSize: CGFloat = 22

  let change: ResponseDifference
  let ignore: ((String) -> Void)?

  @State private var isHovered = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var ignoreField: (() -> Void)? {
    guard let ignore, change.canIgnore else { return nil }
    return {
      SecondClickGuard.shared.start()
      ignore(change.path)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppLayout.Padding.xs) {
      heading
      HStack(alignment: .top, spacing: AppLayout.Padding.md) {
        value(change.old, against: change.new)
        value(change.new, against: change.old)
      }
    }
    .padding(.vertical, AppLayout.Padding.xs)
    .contentShape(Rectangle())
    .overlay(alignment: .topTrailing) { ignoreButton }
    .onHover { isHovered = $0 }
  }

  private var heading: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      name
      if change.isMasked, change.old != nil, change.new != nil {
        Text("The hidden values differ").foregroundStyle(.tertiary)
      }
    }
    .font(.appCaption)
    .foregroundStyle(.secondary)
    .padding(.trailing, ignore == nil ? 0 : Self.glyphSize)
  }

  @ViewBuilder
  private var name: some View {
    let title = Text(verbatim: change.name)
      .fontWeight(.medium)
      .accessibilityIdentifier("difference-\(change.path)")
    if let ignoreField {
      title.accessibilityAction(named: "Ignore Field", ignoreField)
    } else {
      title
    }
  }

  private var ignoreButton: some View {
    ZStack {
      if isHovered, let ignoreField {
        Button(action: ignoreField) {
          Image(systemName: "eye.slash")
            .font(.system(size: AppLayout.IconSize.sm))
            .foregroundStyle(.secondary)
            .frame(width: Self.glyphSize, height: Self.glyphSize)
            .hoverHighlight()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lensTooltip("Ignore Field")
        .accessibilityLabel("Ignore Field")
        .accessibilityIdentifier("requestIgnore-\(change.path)")
        .transition(.opacity)
      }
    }
    .animation(.lensHover.unlessReduced(reduceMotion), value: isHovered)
  }

  private func value(_ value: String?, against other: String?) -> some View {
    text(value, against: other)
      .font(.appMono)
      .foregroundStyle(value == nil ? .secondary : .primary)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func text(_ value: String?, against other: String?) -> Text {
    guard let value else { return Text(verbatim: "—") }
    guard let other, let changed = ResponseDifference.changedPart(of: value, against: other) else {
      return Text(verbatim: value)
    }
    var start = AttributedString(value[..<changed.lowerBound])
    start.foregroundColor = Color.secondary
    var end = AttributedString(value[changed.upperBound...])
    end.foregroundColor = Color.secondary
    return Text(start + AttributedString(value[changed]) + end)
  }
}
