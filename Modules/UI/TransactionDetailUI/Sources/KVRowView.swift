import AppKit
import ButtonsUI
import DesignTokens
import DockUI
import LensFoundation
import MotionUI
import ProxyEngine
import SwiftUI
import TooltipUI

struct KVRowView: View {
  let row: KVRow
  let transactionID: UUID
  let isRevealed: Bool
  let variableKind: TrafficVariableSource.Kind?
  let toggleReveal: () -> Void

  @State private var isHovered = false
  @State private var isCutOff = false
  @State private var openedID: UUID?
  @State private var feedback: CopyFeedback = .init()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.detailKeyWidth) private var keyWidth
  @Environment(\.isPaneResizing) private var isPaneResizing
  @Environment(\.saveAsVariable) private var saveAsVariable

  private var isMasked: Bool {
    row.isSensitive && !isRevealed
  }

  private var isOpen: Bool {
    openedID == transactionID
  }

  private var opens: Bool {
    !row.isSensitive && (isCutOff || isOpen)
  }

  private var isPointedAt: Bool {
    isHovered && !isPaneResizing
  }

  private var showsGlyph: Bool {
    (isPointedAt || feedback.isShown) && !row.value.isEmpty
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 16) {
      name
      value
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { [row] in Self.isCutOff(row, in: $0.size.width) } action: { isCutOff = $0 }
    }
    .padding(.vertical, 7)
    .padding(.leading, 16)
    .padding(.trailing, KVRowCopyButton.room)
    .background {
      Color.lensFillHover
        .opacity(isPointedAt ? 1 : 0)
        .animation(.lensHover.unlessReduced(reduceMotion), value: isPointedAt)
    }
    .contentShape(Rectangle())
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(Color.lensBorderDefault)
        .frame(height: 0.5)
    }
    .gesture(TapGesture().onEnded { toggleReveal() }, isEnabled: row.isSensitive)
    .overlay(alignment: .topTrailing) {
      ZStack {
        if showsGlyph {
          KVRowCopyButton(row: row, feedback: feedback)
            .transition(.opacity)
        }
      }
      .animation(.lensHover.unlessReduced(reduceMotion), value: showsGlyph)
    }
    .onHover { isHovered = $0 }
    .secondaryClickMenu(menuItems)
    .onChange(of: transactionID) {
      feedback = CopyFeedback()
    }
    .modifier(KVRowAccessibility(row: row, isMasked: isMasked, toggleReveal: toggleReveal, saveAsVariable: saveAction))
  }

  private var name: some View {
    Text(row.key)
      .font(.appMono.weight(.medium))
      .foregroundStyle(isPointedAt && opens ? .primary : .secondary)
      .animation(.lensHover.unlessReduced(reduceMotion), value: isPointedAt)
      .frame(width: keyWidth, alignment: .leading)
      .contentShape(Rectangle())
      .gesture(TapGesture().onEnded { nameClicked() }, isEnabled: opens)
      .allowsWindowActivationEvents(opens)
      .lensTooltip(verbatim: nameTooltip)
  }

  private var nameTooltip: String {
    guard opens else { return "" }
    return isOpen ? String(localized: "Show One Line") : String(localized: "Show Whole Value")
  }

  @ViewBuilder
  private var value: some View {
    if isMasked {
      Text("\(SensitiveHeaderClassifier.maskedValue(row.value))  (truncated)")
        .font(.appMono)
        .foregroundStyle(.tertiary)
        .lineLimit(1)
        .truncationMode(.tail)
    } else {
      Text(row.value.isEmpty ? "—" : row.value)
        .font(.appMono)
        .foregroundStyle(row.value.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
        .textSelection(.enabled)
        .lineLimit(isOpen || row.isSensitive ? nil : row.lineLimit)
        .truncationMode(.tail)
    }
  }

  private func nameClicked() {
    withAnimation(.lensToggle.unlessReduced(reduceMotion)) {
      openedID = isOpen ? nil : transactionID
    }
  }

  private nonisolated static func isCutOff(_ row: KVRow, in width: CGFloat) -> Bool {
    guard row.lineLimit != nil, width > 0 else { return false }
    if row.value.utf16.count > 2000 || row.value.contains(where: \.isNewline) {
      return true
    }
    let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    return (row.value as NSString).size(withAttributes: [.font: font]).width > width + 0.5
  }

  private var saveAction: (@MainActor () -> Void)? {
    guard let saveAsVariable, let variableKind, !row.value.isEmpty else { return nil }
    return { saveAsVariable(TrafficValueSelection(kind: variableKind, name: row.key, value: row.value)) }
  }

  private func menuItems() -> [NSMenuItem] {
    var items = KVRowCopy.offered(for: row).map { copy in
      MenuAction.item(title: copy.title, systemImage: "doc.on.doc") { copy.perform(on: row) }
    }
    if let saveAction {
      items.append(.separator())
      items.append(MenuAction.item(
        title: String(localized: "Save as Variable…"),
        systemImage: "curlybraces",
        perform: saveAction,
      ))
    }
    return items
  }
}

enum KVRowCopy: CaseIterable {
  case value
  case name
  case nameAndValue

  static func offered(for row: KVRow) -> [KVRowCopy] {
    row.value.isEmpty ? [.name] : allCases
  }

  var title: String {
    switch self {
    case .value: String(localized: "Copy Value")
    case .name: String(localized: "Copy Name")
    case .nameAndValue: String(localized: "Copy as “name: value”")
    }
  }

  func perform(on row: KVRow) {
    switch self {
    case .value:
      TransactionCopyService.copyText(row.value, confirmation: String(localized: "Copied the value of “\(row.key)”"))
    case .name:
      TransactionCopyService.copyText(row.key, confirmation: String(localized: "Copied the name “\(row.key)”"))
    case .nameAndValue:
      TransactionCopyService.copyText(
        "\(row.key): \(row.value)",
        confirmation: String(localized: "Copied the name and value of “\(row.key)”"),
      )
    }
  }
}

private struct KVRowCopyButton: View {
  private static let size: CGFloat = 22
  private static let inset: CGFloat = 8

  static var room: CGFloat {
    size + inset + AppLayout.Padding.xs
  }

  let row: KVRow
  let feedback: CopyFeedback

  var body: some View {
    CopyButton(to: TransactionCopyService.pasteboard, feedback: feedback, text: { row.value }) { isCopied in
      CopyGlyph(isCopied: isCopied)
        .font(.system(size: AppLayout.IconSize.sm))
        .foregroundStyle(.secondary)
        .frame(width: Self.size, height: Self.size)
        .hoverHighlight()
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .lensTooltip("Copy Value")
    .accessibilityHidden(true)
    .padding(.trailing, Self.inset)
    .padding(.top, 3.5)
  }
}

private struct KVRowAccessibility: ViewModifier {
  let row: KVRow
  let isMasked: Bool
  let toggleReveal: () -> Void
  let saveAsVariable: (@MainActor () -> Void)?

  func body(content: Content) -> some View {
    content
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: row.key))
      .accessibilityValue(isMasked ? Text("Hidden") : Text(verbatim: row.value))
      .accessibilityActions {
        if row.isSensitive {
          Button(isMasked ? "Show Value" : "Hide Value", action: toggleReveal)
        }
        ForEach(KVRowCopy.offered(for: row), id: \.self) { copy in
          Button(copy.title) { copy.perform(on: row) }
        }
        if let saveAsVariable {
          Button("Save as Variable…", action: saveAsVariable)
        }
      }
  }
}
