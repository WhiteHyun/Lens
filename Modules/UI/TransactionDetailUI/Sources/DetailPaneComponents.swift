import ButtonsUI
import DesignTokens
import LensFoundation
import ProxyEngine
import SwiftUI
import TooltipUI

nonisolated struct KVRow: Identifiable, Equatable {
  let id: Int
  let key: String
  let value: String
  let isSensitive: Bool
  let lineLimit: Int?

  init(id: Int, key: String, value: String, isSensitive: Bool = false, lineLimit: Int? = 1) {
    self.id = id
    self.key = key
    self.value = value
    self.isSensitive = isSensitive
    self.lineLimit = lineLimit
  }

  static func headerRows(_ headers: [(String, String)]) -> [KVRow] {
    headers.enumerated().map { index, header in
      KVRow(
        id: index,
        key: header.0,
        value: header.1,
        isSensitive: SensitiveHeaderClassifier.isSensitive(headerName: header.0),
      )
    }
  }

  static func plainRows(_ pairs: [(String, String)], wrapValues: Bool = false) -> [KVRow] {
    pairs.enumerated().map { index, pair in
      KVRow(id: index, key: pair.0, value: pair.1, lineLimit: wrapValues ? nil : 1)
    }
  }
}

nonisolated struct HeaderRevealState: Equatable {
  private(set) var transactionID: UUID?
  private(set) var revealedKeys: Set<String> = []

  func isRevealed(_ row: KVRow, in transactionID: UUID) -> Bool {
    self.transactionID == transactionID && revealedKeys.contains(Self.key(for: row))
  }

  mutating func reset(for transactionID: UUID) {
    guard self.transactionID != transactionID else { return }
    self.transactionID = transactionID
    revealedKeys.removeAll()
  }

  mutating func toggle(_ row: KVRow, in transactionID: UUID) {
    reset(for: transactionID)
    guard row.isSensitive else { return }
    let key = Self.key(for: row)
    if !revealedKeys.insert(key).inserted {
      revealedKeys.remove(key)
    }
  }

  private static func key(for row: KVRow) -> String {
    "\(row.id):\(row.key.lowercased())"
  }
}

extension EnvironmentValues {
  @Entry public var detailKeyWidth: CGFloat = 200
}

struct KVTable: View {
  let rows: [KVRow]
  let transactionID: UUID
  var variableKind: TrafficVariableSource.Kind?

  @State private var revealState: HeaderRevealState = .init()

  var body: some View {
    VStack(spacing: 0) {
      ForEach(rows) { row in
        KVRowView(
          row: row,
          transactionID: transactionID,
          isRevealed: revealState.isRevealed(row, in: transactionID),
          variableKind: variableKind,
          toggleReveal: { revealState.toggle(row, in: transactionID) },
        )
      }
    }
    .onChange(of: transactionID, initial: true) { _, id in
      revealState.reset(for: id)
    }
  }
}

struct DetailRail<Segment: Hashable & Identifiable>: View {
  let title: String
  let segments: [Segment]
  @Binding var selection: Segment
  let label: (Segment) -> String
  let count: (Segment) -> Int?

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title.uppercased())
        .font(.appBadge)
        .foregroundStyle(.tertiary)
        .padding(.leading, 8)
        .padding(.bottom, 6)
        .padding(.top, 2)

      ForEach(segments) { segment in
        railRow(segment)
      }

      Spacer(minLength: 0)
    }
    .padding(12)
    .frame(width: 168, alignment: .topLeading)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(Color.lensBackgroundLower)
  }

  private func railRow(_ segment: Segment) -> some View {
    let isSelected = segment == selection
    return Button {
      selection = segment
    } label: {
      HStack(spacing: 8) {
        Text(label(segment))
          .font(.appBody.weight(isSelected ? .semibold : .medium))
          .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))

        Spacer(minLength: 0)

        if let count = count(segment) {
          Text("\(count)")
            .font(.appCaption)
            .foregroundStyle(isSelected ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
            .monospacedDigit()
        }
      }
      .padding(.vertical, 7)
      .padding(.horizontal, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        isSelected ? Color.primary.opacity(0.08) : .clear,
        in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous),
      )
      .hoverHighlight(cornerRadius: AppLayout.CornerRadius.lg, isActive: !isSelected)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(verbatim: label(segment)))
    .accessibilityValue(count(segment).map { Text($0, format: .number) } ?? Text(verbatim: ""))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

struct DetailViewbar<Trailing: View>: View {
  let title: String
  var count: Int?
  @ViewBuilder var trailing: () -> Trailing

  var body: some View {
    HStack(spacing: 8) {
      Text(title)
        .font(.appBody.weight(.semibold))
        .foregroundStyle(.primary)

      if let count {
        Text("\(count)")
          .font(.system(size: 10, weight: .medium))
          .foregroundStyle(.tertiary)
          .monospacedDigit()
          .padding(.vertical, 1)
          .padding(.horizontal, 6)
          .background(.quaternary, in: Capsule())
      }

      Spacer(minLength: 0)

      trailing()
    }
    .padding(.vertical, AppLayout.Padding.sm)
    .padding(.horizontal, 16)
  }
}

struct ViewbarCopyButton: View {
  let rowID: UUID
  let name: LocalizedStringResource
  let contents: @MainActor () async -> CopyContent?

  init(rowID: UUID, name: LocalizedStringResource, contents: @escaping @MainActor () async -> CopyContent?) {
    self.rowID = rowID
    self.name = name
    self.contents = contents
  }

  init(rowID: UUID, text: @escaping @MainActor () async -> String?) {
    self.init(rowID: rowID, name: "Copy") { await text().map(CopyContent.text) }
  }

  var body: some View {
    CopyButton(to: TransactionCopyService.pasteboard, contents: contents) { isCopied in
      CopyGlyph(isCopied: isCopied)
        .font(.system(size: AppLayout.IconSize.sm))
        .foregroundStyle(isCopied ? .secondary : .tertiary)
        .glyphTarget(in: AppLayout.Padding.sm)
    }
    .buttonStyle(.plain)
    .id(rowID)
    .transition(.identity)
    .lensTooltip(name)
    .accessibilityLabel(Text(name))
  }
}

struct ViewbarFindButton: View {
  var isEnabled = true
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: AppLayout.IconSize.sm))
        .foregroundStyle(.tertiary)
        .glyphTarget(in: AppLayout.Padding.sm)
    }
    .buttonStyle(.plain)
    .disabled(!isEnabled)
    .lensTooltip("Find in body", shortcut: "⌘F")
  }
}

struct ViewbarMatchStepper: View {
  let navigator: BodyMatchNavigator

  var body: some View {
    if navigator.count > 0 {
      HStack(spacing: AppLayout.Padding.xs) {
        position
          .font(.appCaption)
          .foregroundStyle(.secondary)
          .monospacedDigit()
          .accessibilityIdentifier("bodyMatchPosition")
        stepButton("chevron.left", label: "Previous match", shortcut: "⇧⌘G") {
          navigator.showPrevious()
        }
        .accessibilityIdentifier("bodyMatchPrevious")
        stepButton("chevron.right", label: "Next match", shortcut: "⌘G") {
          navigator.showNext()
        }
        .accessibilityIdentifier("bodyMatchNext")
      }
      .fixedSize()
    }
  }

  private var position: Text {
    let current = (navigator.current ?? 0) + 1
    return navigator.isTruncated
      ? Text(String(
        localized: "bodyMatch.positionOfMany",
        defaultValue: "\(current) of \(navigator.count)+",
      ))
      : Text(String(
        localized: "bodyMatch.position",
        defaultValue: "\(current) of \(navigator.count)",
      ))
  }

  private func stepButton(
    _ systemImage: String,
    label: LocalizedStringResource,
    shortcut: String,
    action: @escaping () -> Void,
  ) -> some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(.system(size: AppLayout.IconSize.sm))
        .foregroundStyle(.tertiary)
        .glyphTarget(in: AppLayout.Padding.xs)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(label))
    .lensTooltip(label, shortcut: shortcut)
  }
}

struct PaneEmptyHint: View {
  let text: LocalizedStringResource

  var body: some View {
    Text(text)
      .font(.appBody)
      .foregroundStyle(.tertiary)
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity, alignment: .center)
      .padding(.horizontal, AppLayout.Padding.lg)
      .padding(.vertical, 32)
  }
}
