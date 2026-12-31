import AlertUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import MotionUI
import SwiftUI

struct NewRuleDialog: View {
  let store: StoreOf<RulesFeature>
  @Environment(\.colorScheme) private var colorScheme

  private let kinds: [RuleTree.Kind] = [.breakpoint, .mapLocal, .rewrite]

  var body: some View {
    let chosen = store.newRuleKind ?? .breakpoint
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        Text("New Rule")
          .font(.system(size: 18, weight: .semibold))
          .foregroundStyle(ink())
        Text("Choose what the rule does. Next, you set which requests it matches.")
          .font(.system(size: 13))
          .foregroundStyle(ink(0.6))
          .padding(.top, 8)

        HStack(spacing: 10) {
          ForEach(kinds, id: \.self) { kind in
            NewRuleKindCard(
              kind: kind,
              isSelected: kind == chosen,
              onSelect: { store.send(.newRuleKindTapped(kind)) },
              onConfirm: { store.send(.newRuleConfirmed) },
            )
          }
        }
        .padding(.top, 20)

        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text("└")
          Text(chosen.dialogNote)
        }
        .font(.system(size: 12))
        .foregroundStyle(ink(0.55))
        .padding(.top, 14)
        .contentTransition(.opacity)
        .animation(.lensToggle, value: chosen)
      }
      .padding(.top, 26)
      .padding(.horizontal, 24)
      .padding(.bottom, 20)

      Rectangle()
        .fill(ink(0.08))
        .frame(height: 1)

      HStack(spacing: 8) {
        Text("Rules apply from top to bottom; a new rule goes last.")
          .font(.system(size: 12))
          .foregroundStyle(ink(0.5))
          .lineLimit(1)
        Spacer(minLength: 12)
        Button("Cancel") { store.send(.newRuleCancelled) }
          .lensDialogButton(role: .secondary, shortcut: .cancel)
        Button("Create Rule") { store.send(.newRuleConfirmed) }
          .lensDialogButton(role: .primary, shortcut: .return)
          .disabled(!store.canEdit)
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 16)
    }
    .lensDialogPanel(width: 640)
  }

  private func ink(_ opacity: Double = 1) -> Color {
    LensInk.color(opacity, scheme: colorScheme)
  }
}

private struct NewRuleKindCard: View {
  let kind: RuleTree.Kind
  let isSelected: Bool
  let onSelect: () -> Void
  let onConfirm: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @State private var isHovered = false

  var body: some View {
    let tint = kind.appliedKind.tint
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    Button(action: onSelect) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: 6) {
          Text(kind.appliedKind.label)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(ink(isSelected ? 1 : 0.75))
          Spacer(minLength: 4)
          NewRuleRadio(isSelected: isSelected, tint: tint)
        }
        Text(kind.dialogDescription)
          .font(.system(size: 12))
          .foregroundStyle(ink(isSelected ? 0.65 : 0.5))
          .lineLimit(3, reservesSpace: true)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 4)
        Spacer(minLength: 14)
        NewRuleIllustration(kind: kind, isActive: isSelected)
      }
      .padding([.top, .horizontal], 14)
      .frame(maxWidth: .infinity, minHeight: 196, maxHeight: 196, alignment: .topLeading)
      .background(isSelected ? tint.opacity(0.06) : ink(isHovered ? 0.04 : 0.02), in: shape)
      .clipShape(shape)
      .overlay {
        shape.strokeBorder(isSelected ? tint.opacity(0.7) : ink(0.1), lineWidth: isSelected ? 1.5 : 1)
      }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .simultaneousGesture(TapGesture(count: 2).onEnded { onConfirm() })
    .onHover { isHovered = $0 }
    .animation(.lensHover, value: isHovered)
    .animation(.lensToggle, value: isSelected)
    .accessibilityLabel(kind.appliedKind.label)
    .accessibilityHint(kind.dialogDescription)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private func ink(_ opacity: Double = 1) -> Color {
    LensInk.color(opacity, scheme: colorScheme)
  }
}

private struct NewRuleRadio: View {
  let isSelected: Bool
  let tint: Color
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    ZStack {
      Circle()
        .fill(isSelected ? tint : LensInk.color(0.08, scheme: colorScheme))
      Circle()
        .fill(LensInk.panel(colorScheme))
        .padding(isSelected ? 5 : 1.5)
    }
    .frame(width: 18, height: 18)
  }
}

private struct NewRuleIllustration: View {
  let kind: RuleTree.Kind
  let isActive: Bool

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var shownRows = 3

  var body: some View {
    let rows = kind.illustrationRows
    ZStack(alignment: .topLeading) {
      Rectangle()
        .fill(color(for: .request).opacity(0.5))
        .frame(width: 1.5, height: CGFloat(rows.count - 1) * 30)
        .padding(.leading, 3.25)
        .padding(.top, 12)
        .opacity(shownRows > 1 ? 1 : 0)
      VStack(alignment: .leading, spacing: 8) {
        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
          HStack(spacing: 8) {
            Circle()
              .fill(color(for: row.role))
              .frame(width: 8, height: 8)
            pill(row)
          }
          .opacity(index < shownRows ? 1 : 0)
          .offset(y: index < shownRows ? 0 : 6)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityHidden(true)
    .task(id: isActive) {
      guard isActive, !reduceMotion else {
        shownRows = rows.count
        return
      }
      shownRows = 0
      for row in 1 ... rows.count {
        try? await Task.sleep(for: .milliseconds(row == 1 ? 60 : 140))
        guard !Task.isCancelled else { return }
        withAnimation(.lensSnappy) { shownRows = row }
      }
    }
  }

  private func pill(_ row: IllustrationRow) -> some View {
    let color = color(for: row.role)
    return HStack(spacing: 4) {
      if let symbol = row.symbol {
        Image(systemName: symbol)
          .font(.system(size: 9, weight: .bold))
      }
      Text(row.text)
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .strikethrough(row.role == .replaced)
        .lineLimit(1)
    }
    .foregroundStyle(color)
    .padding(.horizontal, 8)
    .frame(height: 22)
    .background(row.role == .effect ? color.opacity(0.12) : .clear, in: Capsule())
    .overlay { Capsule().strokeBorder(color.opacity(row.role == .effect ? 0.6 : 0.35), lineWidth: 1) }
  }

  private func color(for role: IllustrationRow.Role) -> Color {
    let ink = LensInk.color(1, scheme: colorScheme)
    guard isActive else { return ink.opacity(role == .effect ? 0.35 : 0.22) }
    return switch role {
    case .request: ink.opacity(0.55)
    case .effect: kind.appliedKind.tint
    case .replaced: ink.opacity(0.3)
    }
  }
}

private struct IllustrationRow {
  enum Role {
    case request
    case effect
    case replaced
  }

  var text: String
  var role: Role
  var symbol: String?
}

extension RuleTree.Kind {
  fileprivate var dialogDescription: String {
    switch self {
    case .breakpoint: String(localized: "Pause a matching request or response so you can change it before it goes on.")
    case .mapLocal: String(localized: "Answer a matching request from a file on this Mac or a body you write.")
    case .rewrite: String(localized: "Change headers, the URL, the status or the body of matching traffic.")
    }
  }

  fileprivate var dialogNote: String {
    switch self {
    case .breakpoint: String(localized: "Traffic pauses only while breakpoints are armed.")
    case .mapLocal: String(localized: "Matching requests never reach the server.")
    case .rewrite: String(localized: "Rewrites run in list order, top to bottom.")
    }
  }

  fileprivate var illustrationRows: [IllustrationRow] {
    switch self {
    case .breakpoint:
      [
        .init(text: "GET /orders", role: .request),
        .init(text: String(localized: "Paused"), role: .effect, symbol: "pause.fill"),
        .init(text: String(localized: "Server"), role: .request),
      ]

    case .mapLocal:
      [
        .init(text: "GET /orders", role: .request),
        .init(text: "orders.json", role: .effect, symbol: "doc.fill"),
        .init(text: String(localized: "Server"), role: .replaced),
      ]

    case .rewrite:
      [
        .init(text: "GET /orders", role: .request),
        .init(text: "X-Env: prod", role: .replaced),
        .init(text: "X-Env: staging", role: .effect, symbol: "pencil"),
      ]
    }
  }
}
