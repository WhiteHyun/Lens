import DesignTokens
import MotionUI
import SwiftUI

public nonisolated enum SidebarSelectionPlace: Equatable, Sendable {
  case above
  case visible
  case below

  public init(rowHeight: CGFloat, viewport: ClosedRange<CGFloat>) {
    if rowHeight <= viewport.lowerBound {
      self = .above
    } else if viewport.upperBound <= 0 {
      self = .below
    } else {
      self = .visible
    }
  }
}

public struct SidebarSelectionPlaceKey: PreferenceKey {
  public static let defaultValue: SidebarSelectionPlace = .visible

  public static func reduce(value: inout SidebarSelectionPlace, nextValue: () -> SidebarSelectionPlace) {
    if value == .visible {
      value = nextValue()
    }
  }
}

extension View {
  public func sidebarSelection(_ isSelected: Bool) -> some View {
    background {
      if isSelected {
        SidebarSelectionMarker()
      }
    }
  }
}

private struct SidebarSelectionMarker: View {
  @State private var place: SidebarSelectionPlace = .visible

  var body: some View {
    Color.clear
      .onGeometryChange(for: SidebarSelectionPlace.self) { proxy in
        guard let viewport = proxy.bounds(of: .scrollView(axis: .vertical)) else { return .visible }
        return SidebarSelectionPlace(rowHeight: proxy.size.height, viewport: viewport.minY ... viewport.maxY)
      } action: { place in
        self.place = place
      }
      .preference(key: SidebarSelectionPlaceKey.self, value: place)
  }
}

public struct SidebarOverflowPill<Mark: View>: View {
  let place: SidebarSelectionPlace
  let title: String
  let action: () -> Void
  let mark: Mark
  @State private var isHovering = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(
    place: SidebarSelectionPlace,
    title: String,
    action: @escaping () -> Void,
    @ViewBuilder mark: () -> Mark,
  ) {
    self.place = place
    self.title = title
    self.action = action
    self.mark = mark()
  }

  public var body: some View {
    Button(action: action) {
      HStack(spacing: SidebarMetrics.edgeInset) {
        Image(systemName: place == .above ? "arrow.up" : "arrow.down")
          .font(.system(size: 10, weight: .semibold))
        mark
          .frame(width: SidebarMetrics.markWidth, height: SidebarMetrics.markWidth)
        if isHovering {
          Text(verbatim: title)
            .font(.system(size: 12))
            .lineLimit(1)
        }
      }
      .foregroundStyle(SidebarInk.title)
      .padding(.horizontal, 10)
      .frame(height: 28)
      .background(.regularMaterial, in: Capsule())
      .overlay { Capsule().strokeBorder(SidebarFill.hairline, lineWidth: 0.5) }
      .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .onHover { isHovering = $0 }
    .animation(Animation.lensSnappy.unlessReduced(reduceMotion), value: isHovering)
    .padding(.horizontal, AppLayout.Padding.lg)
    .padding(.vertical, SidebarMetrics.edgeInset)
    .accessibilityLabel(Text(verbatim: title))
  }
}
