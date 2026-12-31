import AppKit
import ButtonsUI
import DesignTokens
import MotionUI
import SwiftUI
import ThemeUI

public nonisolated enum LensTabBadge: Equatable, Sendable {
  case count(Int)
  case dot
  case empty
}

public struct LensTabStrip<Item: Hashable>: View {
  public let items: [Item]
  @Binding public var selection: Item
  public let title: (Item) -> String
  public var identifierPrefix: String?
  public var badge: (Item) -> LensTabBadge?
  private let identifier: ((Item) -> String)?
  private let selectedTitleColor: Color?
  private let keepsCountRoom: Bool

  public init(
    items: [Item],
    selection: Binding<Item>,
    identifier: ((Item) -> String)? = nil,
    title: @escaping (Item) -> String,
    identifierPrefix: String? = nil,
    selectedTitleColor: Color? = nil,
    keepsCountRoom: Bool = false,
    badge: @escaping (Item) -> LensTabBadge? = { _ in nil },
  ) {
    self.items = items
    _selection = selection
    self.title = title
    self.identifierPrefix = identifierPrefix
    self.identifier = identifier
    self.selectedTitleColor = selectedTitleColor
    self.keepsCountRoom = keepsCountRoom
    self.badge = badge
  }

  @State private var choices = 0
  @State private var width: CGFloat = 0
  @State private var cut: CutEdges = .init()
  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.lensThemePalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var accent: Color {
    theme?.palette.fillAccent ?? palette.fillAccent
  }

  public var body: some View {
    ScrollViewReader { strip in
      ScrollView(.horizontal) {
        HStack(spacing: keepsCountRoom ? LensTabMetrics.gapAfterCount : LensTabMetrics.gap) {
          ForEach(items, id: \.self) { item in
            tab(item)
          }
        }
        .overlayPreferenceValue(SelectedTabBounds.self) { underline($0) }
      }
      .scrollIndicators(.hidden)
      .fixedSize(horizontal: false, vertical: true)
      .onScrollGeometryChange(for: CutEdges.self) { CutEdges($0) } action: { cut = $1 }
      .mask { cut.fade }
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
      .onChange(of: sight, initial: true) { old, new in
        keepSelectionInSight(in: strip, isAnimated: new.choices != old.choices)
      }
    }
    .focusable(interactions: .activate)
    .onKeyPress(keys: [.leftArrow, .rightArrow], action: arrowPressed)
  }

  private func tab(_ item: Item) -> some View {
    LensTab(
      title: title(item),
      badge: badge(item),
      keepsCountRoom: keepsCountRoom,
      isSelected: selection == item,
      selectedColor: selectedTitleColor ?? accent,
      choose: { tabPressed(item) },
    )
    .accessibilityIdentifier(identifier?(item) ?? identifierPrefix.map { "\($0)\(title(item))" } ?? "")
    .background {
      Color.clear
        .id(SightID(item: item))
        .padding(.horizontal, -LensTabMetrics.sightMargin)
        .allowsHitTesting(false)
    }
  }

  private func underline(_ bounds: Anchor<CGRect>?) -> some View {
    GeometryReader { strip in
      if let bounds {
        let title = strip[bounds]
        Rectangle()
          .fill(accent)
          .frame(width: title.width, height: 2)
          .offset(x: title.minX, y: strip.size.height - 2)
          .animation(.lensSnappy.unlessReduced(reduceMotion), value: choices)
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func tabPressed(_ item: Item) {
    if let event = NSApplication.shared.currentEvent, event.type == .leftMouseDown, event.clickCount > 1 {
      return
    }
    choose(item)
  }

  private func arrowPressed(_ press: KeyPress) -> KeyPress.Result {
    guard
      press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]),
      let index = items.firstIndex(of: selection)
    else { return .ignored }
    let next = press.key == .leftArrow ? index - 1 : index + 1
    if items.indices.contains(next) {
      choose(items[next])
    }
    return .handled
  }

  private func choose(_ item: Item) {
    guard item != selection else { return }
    choices += 1
    selection = item
  }

  private struct SightID: Hashable {
    let item: Item
  }

  private struct Sight: Equatable {
    var selection: Item
    var items: [Item]
    var width: CGFloat
    var choices: Int
  }

  private var sight: Sight {
    Sight(selection: selection, items: items, width: width, choices: choices)
  }

  private func keepSelectionInSight(in strip: ScrollViewProxy, isAnimated: Bool) {
    withAnimation(isAnimated ? .lensToggle.unlessReduced(reduceMotion) : nil) {
      strip.scrollTo(SightID(item: selection))
    }
  }
}

private enum LensTabMetrics {
  static let gap = AppLayout.Padding.lg
  static let gapAfterCount = AppLayout.Padding.md
  static let fade = AppLayout.Padding.lg
  static let sightMargin: CGFloat = gap + fade + 8
}

public enum LensTabStripWidth {
  public static func fitting(_ titles: [String]) -> CGFloat {
    let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    let widths = titles.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) }
    return widths.reduce(0, +) + LensTabMetrics.gap * CGFloat(max(titles.count - 1, 0))
  }
}

private nonisolated struct CutEdges: Equatable {
  var leading = false
  var trailing = false

  init() {
  }

  init(_ geometry: ScrollGeometry) {
    leading = geometry.visibleRect.minX > 1
    trailing = geometry.visibleRect.maxX < geometry.contentSize.width - 1
  }

  @MainActor
  var fade: some View {
    HStack(spacing: 0) {
      LinearGradient(colors: [leading ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
        .frame(width: LensTabMetrics.fade)
      Color.black
      LinearGradient(colors: [.black, trailing ? .clear : .black], startPoint: .leading, endPoint: .trailing)
        .frame(width: LensTabMetrics.fade)
    }
  }
}

private nonisolated struct SelectedTabBounds: PreferenceKey {
  static var defaultValue: Anchor<CGRect>? {
    nil
  }

  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = value ?? nextValue()
  }
}

private struct LensTab: View {
  let title: String
  let badge: LensTabBadge?
  let keepsCountRoom: Bool
  let isSelected: Bool
  let selectedColor: Color
  let choose: () -> Void

  @State private var isPointed = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Button(action: choose) {
      ZStack(alignment: .leading) {
        label(weight: .semibold, badge: room).hidden()
        label(weight: isSelected ? .semibold : .regular, badge: badge)
          .foregroundStyle(titleColor)
          .animation(.lensHover.unlessReduced(reduceMotion), value: isPointed)
          .anchorPreference(key: SelectedTabBounds.self, value: .bounds) { isSelected ? $0 : nil }
      }
      .padding(.vertical, AppLayout.Padding.sm)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressButtonStyle(LensTabStyle()))
    .focusable(false)
    .onHover { isPointed = $0 }
    .accessibilityLabel(Text(verbatim: title))
    .accessibilityValue(badgeValue)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private var titleColor: Color {
    let isEmpty = badge == .empty
    return if isSelected {
      selectedColor
    } else if isPointed {
      isEmpty ? .secondary : .primary
    } else {
      isEmpty ? Color(nsColor: .tertiaryLabelColor) : .secondary
    }
  }

  private var room: LensTabBadge? {
    guard keepsCountRoom else { return badge }
    if case let .count(count) = badge {
      return .count(max(count, 88))
    }
    return .count(88)
  }

  private func label(weight: Font.Weight, badge: LensTabBadge?) -> some View {
    HStack(spacing: AppLayout.Padding.xs) {
      Text(verbatim: title)
        .font(.appBody.weight(weight))
      badgeMark(badge)
        .accessibilityHidden(true)
    }
    .lineLimit(1)
    .fixedSize()
  }

  @ViewBuilder
  private func badgeMark(_ badge: LensTabBadge?) -> some View {
    switch badge {
    case .empty, nil:
      EmptyView()

    case let .count(count):
      Text(count, format: .number)
        .font(.appCaption)
        .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
        .monospacedDigit()

    case .dot:
      Circle()
        .fill(Color(nsColor: .tertiaryLabelColor))
        .frame(width: 5, height: 5)
    }
  }

  private var badgeValue: Text {
    switch badge {
    case .empty: Text("Empty")
    case let .count(count): Text(count, format: .number)
    case .dot: Text("Has content")
    case nil: Text(verbatim: "")
    }
  }
}

private struct LensTabStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
  }
}
