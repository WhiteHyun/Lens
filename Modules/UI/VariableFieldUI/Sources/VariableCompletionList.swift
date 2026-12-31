import DesignTokens
import LensFoundation
import SwiftUI

@Observable
final class VariableCompletionModel {
  static let visibleRows = 6

  private(set) var items: [VariableCandidate] = []
  private(set) var selection = 0
  private(set) var firstVisible = 0

  var selected: VariableCandidate? {
    items.indices.contains(selection) ? items[selection] : nil
  }

  var visibleItems: ArraySlice<VariableCandidate> {
    items[firstVisible ..< min(items.count, firstVisible + Self.visibleRows)]
  }

  func show(_ items: [VariableCandidate]) {
    guard items != self.items else { return }
    self.items = items
    selection = 0
    firstVisible = 0
  }

  func moveSelection(by step: Int) {
    guard !items.isEmpty else { return }
    selection = min(max(selection + step, 0), items.count - 1)
    if selection < firstVisible {
      firstVisible = selection
    } else if selection >= firstVisible + Self.visibleRows {
      firstVisible = selection - Self.visibleRows + 1
    }
  }

  func scroll(by rows: Int) {
    firstVisible = min(max(firstVisible + rows, 0), max(0, items.count - Self.visibleRows))
  }
}

struct VariableCompletionList: View {
  static let width: CGFloat = 260
  static let rowHeight: CGFloat = 24
  static let inset: CGFloat = 4
  static let cornerRadius: CGFloat = 8

  let model: VariableCompletionModel
  @Environment(\.colorScheme) private var colorScheme

  static func size(forCount count: Int) -> CGSize {
    let rows = CGFloat(min(count, VariableCompletionModel.visibleRows))
    return CGSize(width: width, height: rows * rowHeight + inset * 2)
  }

  static func row(atDistanceFromTop y: CGFloat, firstVisible: Int, count: Int) -> Int? {
    let row = Int(((y - inset) / rowHeight).rounded(.down))
    guard y >= inset, row >= 0, row < VariableCompletionModel.visibleRows, firstVisible + row < count else {
      return nil
    }
    return firstVisible + row
  }

  var body: some View {
    VStack(spacing: 0) {
      ForEach(model.visibleItems) { item in
        row(item, isSelected: item == model.selected)
      }
    }
    .padding(Self.inset)
    .frame(width: Self.width, alignment: .top)
    .overlay {
      RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        .inset(by: 0.5)
        .stroke(LensInk.color(0.1, scheme: colorScheme), lineWidth: 1)
    }
  }

  private func row(_ item: VariableCandidate, isSelected: Bool) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Text(verbatim: item.name)
        .font(.appMono)
        .foregroundStyle(.primary)
        .lineLimit(1)
        .truncationMode(.middle)
      Spacer(minLength: AppLayout.Padding.xs)
      layer(of: item)
        .font(.appCaption)
        .lineLimit(1)
        .layoutPriority(-1)
    }
    .padding(.horizontal, AppLayout.Padding.sm)
    .frame(height: Self.rowHeight)
    .background {
      if isSelected {
        RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md, style: .continuous)
          .fill(.tint.opacity(0.22))
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  @ViewBuilder
  private func layer(of item: VariableCandidate) -> some View {
    switch item.layer {
    case let .environment(name):
      Text(verbatim: name).foregroundStyle(.secondary)
    case .shared:
      Text("All Environments").foregroundStyle(.secondary)
    case nil:
      Text("Not set").foregroundStyle(.tertiary)
    }
  }
}
