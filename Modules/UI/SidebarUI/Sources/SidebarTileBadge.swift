import DesignTokens
import MotionUI
import SwiftUI

public struct SidebarTileBadge: View {
  static let largestCount = 99
  static let height: CGFloat = 15

  let symbol: String
  let tint: Color
  let count: Int
  let action: () -> Void

  public init(symbol: String, tint: Color, count: Int, action: @escaping () -> Void) {
    self.symbol = symbol
    self.tint = tint
    self.count = count
    self.action = action
  }

  public var body: some View {
    Button(action: action) {
      HStack(spacing: 2) {
        Image(systemName: symbol)
          .font(.system(size: 8, weight: .semibold))
          .foregroundStyle(tint)
        Text(verbatim: Self.label(count))
          .font(.appBadge)
          .monospacedDigit()
          .foregroundStyle(SidebarInk.selected)
      }
      .fixedSize()
      .padding(.horizontal, AppLayout.Padding.xs)
      .frame(height: Self.height)
    }
    .buttonStyle(SidebarTileBadgeStyle())
  }

  static func label(_ count: Int) -> String {
    count > largestCount ? "\(largestCount)+" : "\(count)"
  }
}

extension View {
  public func sidebarTileBadge(lift: CGFloat = 5, @ViewBuilder _ badge: () -> some View) -> some View {
    overlay(alignment: .topTrailing) {
      badge()
        .offset(x: 4, y: -lift)
    }
  }
}

private struct SidebarTileBadgeStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    SidebarTileBadgeBody(configuration: configuration)
  }
}

private struct SidebarTileBadgeBody: View {
  let configuration: ButtonStyleConfiguration
  @State private var isHovering = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm, style: .continuous)
    configuration.label
      .background {
        shape.fill(Color.lensBackgroundFloated)
        shape.fill(SidebarInk.selected.opacity(configuration.isPressed ? 0.14 : isHovering ? 0.07 : 0))
      }
      .overlay { shape.strokeBorder(Color.lensBorderDefault, lineWidth: 0.5) }
      .contentShape(SidebarTileBadgeTarget())
      .onHover { isHovering = $0 }
      .animation(.lensHover, value: isHovering)
      .animation(.lensHover, value: configuration.isPressed)
  }
}

private nonisolated struct SidebarTileBadgeTarget: Shape {
  func path(in rect: CGRect) -> Path {
    Path(CGRect(x: rect.minX - 2, y: rect.minY - 4, width: rect.width + 5, height: rect.height + 6))
  }
}

#Preview("Tile badges") {
  HStack(spacing: SidebarMetrics.groupSpacing) {
    ForEach([1, 23, 140], id: \.self) { count in
      SidebarTile(symbol: "waveform.path.ecg", selected: count == 23) {
      }
      .sidebarTileBadge {
        SidebarTileBadge(symbol: "hand.raised.fill", tint: .orange, count: count) {
        }
      }
      .frame(width: 72)
    }
  }
  .padding()
}
