import DesignTokens
import FilterToggleUI
import ProxyEngine
import SwiftUI
import ThemeUI
import TooltipUI

public struct TrafficScopeChips: View {
  @Binding var filter: TrafficFilter
  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.lensThemePalette) private var palette

  public init(filter: Binding<TrafficFilter>) {
    _filter = filter
  }

  public var body: some View {
    HStack(spacing: AppLayout.Padding.xs) {
      ForEach(TrafficScope.allCases, id: \.self) { option in
        FilterToggleButton(
          label: option.title,
          identifier: option.rawValue,
          isSelected: filter.scope == option,
          color: theme?.palette.fillAccent ?? palette.fillAccent,
          isMonospaced: false,
        ) {
          filter.scope = option
        }
        .lensTooltip(verbatim: option.explanation)
      }
    }
    .fixedSize()
  }
}
