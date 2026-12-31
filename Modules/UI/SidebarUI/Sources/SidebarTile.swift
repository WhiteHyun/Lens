import ButtonsUI
import DesignTokens
import MotionUI
import SwiftUI

public struct SidebarTile: View {
  let symbol: String
  let selected: Bool
  let action: () -> Void

  public init(symbol: String, selected: Bool, action: @escaping () -> Void) {
    self.symbol = symbol
    self.selected = selected
    self.action = action
  }

  public var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(selected ? SidebarInk.selected : SidebarInk.row)
        .frame(maxWidth: .infinity)
        .frame(height: SidebarMetrics.tileHeight)
    }
    .buttonStyle(PressButtonStyle(SidebarTileStyle(selected: selected)))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct SidebarTileStyle: ButtonStyle {
  let selected: Bool

  func makeBody(configuration: Configuration) -> some View {
    SidebarTileBody(configuration: configuration, selected: selected)
  }
}

private struct SidebarTileBody: View {
  let configuration: ButtonStyleConfiguration
  let selected: Bool
  @State private var isHovering = false
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: SidebarMetrics.tileRadius, style: .continuous)
    configuration.label
      .background {
        ZStack {
          shape.fill(SidebarFill.rest)
          SidebarHighlight(
            state: selected ? .selected : configuration.isPressed ? .pressed : isHovering ? .hovered : nil,
            radius: SidebarMetrics.tileRadius,
          )
        }
      }
      .overlay {
        if selected {
          shape.strokeBorder(.tint, lineWidth: 1.5)
          if colorScheme == .dark {
            shape.strokeBorder(.white.opacity(0.45), lineWidth: 1.5)
          }
        }
      }
      .contentShape(shape)
      .onHover { isHovering = $0 }
      .animation(.lensHover, value: isHovering)
      .animation(selected ? nil : .lensHover, value: configuration.isPressed)
  }
}
