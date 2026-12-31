import AppKit
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import MotionUI
import SettingsUI
import SwiftUI
import WorkspaceChromeUI

struct SettingsPageList: View {
  static let sidebarWidth: CGFloat = 220

  @Bindable var store: StoreOf<SettingsFeature>
  @FocusState private var isFocused: Bool

  var body: some View {
    let marked = store.markedTab
    return List(selection: $store.markedTab.sending(\.pageChosen)) {
      ForEach(SettingsTab.allCases, id: \.self) { tab in
        SettingsPageRow(tab: tab, isSelected: tab == marked) { store.send(.pageChosen(tab)) }
          .background { TableWithoutHighlight() }
          .listRowInsets(EdgeInsets())
          .listRowSeparator(.hidden)
          .listRowBackground(Color.clear)
      }
    }
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
    .scrollDisabled(true)
    .environment(\.defaultMinListRowHeight, 1)
    .frame(height: SettingsPageRow.height * CGFloat(SettingsTab.allCases.count))
    .padding(.leading, -8)
    .padding(.trailing, -9)
    .focused($isFocused)
    .pageList(nil, focus: $isFocused)
    .onKeyPress(keys: [.upArrow, .downArrow, .home, .end], phases: [.down, .repeat], action: keyPressed)
    .accessibilityLabel("Settings")
  }

  private func keyPressed(_ press: KeyPress) -> KeyPress.Result {
    guard press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else { return .ignored }
    switch press.key {
    case .home: store.send(.pageChosen(SettingsTab.allCases.first))
    case .end: store.send(.pageChosen(SettingsTab.allCases.last))
    case .upArrow: store.send(.pageListMoved(.up))
    default: store.send(.pageListMoved(.down))
    }
    return .handled
  }
}

private struct TableWithoutHighlight: NSViewRepresentable {
  final class Probe: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      var ancestor = superview
      while let view = ancestor {
        if let table = view as? NSTableView {
          table.selectionHighlightStyle = .none
          return
        }
        ancestor = view.superview
      }
    }
  }

  func makeNSView(context _: Context) -> Probe {
    Probe()
  }

  func updateNSView(_: Probe, context _: Context) {
  }
}

private struct SettingsPageRow: View {
  static let height: CGFloat = 34

  let tab: SettingsTab
  let isSelected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: AppLayout.Padding.sm) {
        Image(systemName: tab.systemImage)
          .frame(width: 18)
          .accessibilityHidden(true)
        Text(tab.title)
          .lineLimit(1)
      }
    }
    .buttonStyle(PressButtonStyle(SettingsPageRowStyle(isSelected: isSelected)))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

private struct SettingsPageRowStyle: ButtonStyle {
  let isSelected: Bool

  func makeBody(configuration: Configuration) -> some View {
    SettingsPageRowBody(label: configuration.label, isSelected: isSelected)
  }
}

private struct SettingsPageRowBody<Label: View>: View {
  let label: Label
  let isSelected: Bool
  @State private var isHovering = false

  var body: some View {
    label
      .padding(.horizontal, 10)
      .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30, alignment: .leading)
      .background(fill, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous))
      .frame(height: SettingsPageRow.height, alignment: .top)
      .contentShape(Rectangle())
      .onHover { isHovering = $0 }
      .animation(isSelected ? nil : .lensHover, value: isHovering)
  }

  private var fill: Color {
    if isSelected {
      return .primary.opacity(0.08)
    }
    return isHovering ? .lensFillHover : .clear
  }
}
