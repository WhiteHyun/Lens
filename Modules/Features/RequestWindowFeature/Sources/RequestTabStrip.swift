import DesignTokens
import MotionUI
import SwiftUI
import ThemeUI
import TooltipUI

public enum RequestTabCommand: Equatable, Sendable {
  case select
  case keepOpen
  case rename
  case openInNewWindow
  case close
  case closeOthers
  case closeToTheRight
  case move(to: Int)
}

public struct RequestTabStrip<NameField: View>: View {
  private let content: RequestTabLayout.Content
  private let perform: (RequestTabCommand, UUID) -> Void
  private let nameField: (RequestTabItem) -> NameField

  @State private var layout: RequestTabLayout = .init()
  @State private var pointer: CGFloat?
  @State private var scrolled: CGFloat = 0
  @State private var heldMark: UUID?
  @State private var closedByPointer: UUID?
  @State private var drag: RequestTabDragController = .init()

  @Environment(ThemeManager.self) private var theme: ThemeManager?
  @Environment(\.lensThemePalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.isEnabled) private var isEnabled

  public init(
    tabs: [RequestTabItem],
    selection: UUID?,
    renaming: UUID?,
    perform: @escaping (RequestTabCommand, UUID) -> Void,
    @ViewBuilder nameField: @escaping (RequestTabItem) -> NameField,
  ) {
    content = .init(tabs: tabs, selection: selection, renaming: renaming)
    self.perform = perform
    self.nameField = nameField
  }

  public var body: some View {
    ScrollViewReader { list in
      tabs
        .overlay(alignment: .topLeading) { heldTab }
        .overlay {
          RequestTabPress(
            drag: drag,
            spot: { layout.spot(at: distance(to: $0)) },
            pointerMoved: { pointer = $0 },
            markHeld: { heldMark = $0 },
            perform: pressed,
            dragFinished: contentChanged,
          )
          .accessibilityHidden(true)
        }
        .onContinuousHover { pointerMoved($0) }
        .padding(.horizontal, -RequestTabLayout.washOutset)
        .onChange(of: content, initial: true) { contentChanged() }
        .onChange(of: layout.content) { old, new in contentShown(new, after: old, in: list) }
        .onChange(of: drag.held) { heldTabChanged(in: list) }
        .onChange(of: isEnabled) { stripFolded() }
        .task(id: isLeft) { await pointerLeft(list) }
    }
  }

  private var tabs: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 0) {
        ForEach(layout.content.tabs) { tab in
          tabView(tab)
            .modifier(RequestTabParting(id: tab.id, drag: drag))
            .transition(.narrowing)
        }
      }
      .frame(width: layout.length, height: RequestTabLayout.height, alignment: .leading)
      .overlay(alignment: .bottomLeading) { underline }
      .background { RequestTabScrollProbe(drag: drag) }
    }
    .contentMargins(.horizontal, RequestTabLayout.washOutset, for: .scrollContent)
    .scrollIndicators(.hidden)
    .fixedSize(horizontal: false, vertical: true)
    .onScrollGeometryChange(for: RequestTabDrag.Sight.self) {
      RequestTabDrag.Sight(scrolled: $0.contentOffset.x, width: $0.containerSize.width)
    } action: { _, sight in
      scrolled = sight.scrolled
      drag.sightChanged(sight)
    }
  }

  private func tabView(_ tab: RequestTabItem) -> some View {
    let place = layout.place(of: tab.id)
    let width = place?.titleWidth ?? 0
    return ZStack(alignment: .leading) {
      if tab.id == layout.content.renaming {
        nameField(tab)
          .font(.appBody)
          .frame(width: width)
          .transition(.identity)
      } else {
        RequestTabButton(
          tab: tab,
          titleWidth: width,
          isCut: place?.isCut == true,
          isSelected: tab.id == layout.content.selection,
          pointed: pointed?.id == tab.id ? pointed?.part : nil,
          isMarkHeld: tab.id == heldMark,
          accent: accent,
          select: { perform(.select, tab.id) },
        )
        .contextMenu { menu(for: tab) }
        .accessibilityActions { pointerActions(for: tab) }
        .transition(.identity)
      }
    }
    .frame(width: width + RequestTabLayout.markWidth, alignment: .leading)
    .geometryGroup()
  }

  @ViewBuilder
  private var heldTab: some View {
    if let place = layout.place(of: drag.held), let tab = layout.content.tabs.first(where: { $0.id == drag.held }) {
      HeldRequestTab(
        tab: tab,
        place: place,
        isSelected: tab.id == layout.content.selection,
        accent: accent,
        drag: drag,
      )
      .transition(.identity)
    }
  }

  private var underline: some View {
    ZStack(alignment: .bottomLeading) {
      if let place = layout.place(of: layout.content.selection) {
        Rectangle()
          .fill(accent)
          .frame(width: place.titleWidth, height: 2)
          .offset(x: place.x)
          .modifier(RequestTabParting(id: place.id, drag: drag))
      }
    }
    .animation(.lensSnappy.unlessReduced(reduceMotion), value: layout.content.selection)
  }

  @ViewBuilder
  private func menu(for tab: RequestTabItem) -> some View {
    let others = layout.content.tabs.filter { $0.id != tab.id }
    let following = layout.content.tabs.drop { $0.id != tab.id }.dropFirst()
    if tab.isPreview {
      Button("Keep Open") { menuItemChosen(.keepOpen, tab.id) }
    }
    Button("Rename") { menuItemChosen(.rename, tab.id) }
      .disabled(!tab.canRename)
    Button("Open in New Window") { menuItemChosen(.openInNewWindow, tab.id) }
      .disabled(tab.isBusy)
    Divider()
    Button("Close") { menuItemChosen(.close, tab.id) }
      .disabled(tab.isSaving)
    Button("Close Others") { menuItemChosen(.closeOthers, tab.id) }
      .disabled(others.allSatisfy(\.isSaving))
    Button("Close to the Right") { menuItemChosen(.closeToTheRight, tab.id) }
      .disabled(following.allSatisfy(\.isSaving))
  }

  @ViewBuilder
  private func pointerActions(for tab: RequestTabItem) -> some View {
    if !tab.isSaving {
      Button("Close") { perform(.close, tab.id) }
    }
    if tab.isPreview {
      Button("Keep Open") { perform(.keepOpen, tab.id) }
    }
    if tab.canRename {
      Button("Rename") { perform(.rename, tab.id) }
    }
    if let index = layout.content.tabs.firstIndex(where: { $0.id == tab.id }) {
      if index > 0 {
        Button("Move Left") { perform(.move(to: index - 1), tab.id) }
      }
      if index < layout.content.tabs.count - 1 {
        Button("Move Right") { perform(.move(to: index + 1), tab.id) }
      }
    }
  }

  private var accent: Color {
    theme?.palette.fillAccent ?? palette.fillAccent
  }

  private var pointed: RequestTabLayout.Spot? {
    if let held = drag.held {
      return RequestTabLayout.Spot(id: held, part: .title)
    }
    return pointer.flatMap { layout.spot(at: distance(to: $0)) }
  }

  private var isLeft: Bool {
    pointer == nil && drag.held == nil
  }

  private func distance(to point: CGFloat) -> CGFloat {
    max(0, point + scrolled)
  }

  private func pointerMoved(_ phase: HoverPhase) {
    switch phase {
    case let .active(point): pointer = point.x
    case .ended: pointer = nil
    }
  }

  private func pressed(_ command: RequestTabCommand, _ id: UUID) {
    closedByPointer = command == .close ? id : nil
    perform(command, id)
  }

  private func pointerLeft(_ list: ScrollViewProxy) async {
    guard isLeft, layout.isHeld else { return }
    do { try await Task.sleep(for: .seconds(0.3)) } catch { return }
    guard isLeft, layout.isHeld else { return }
    withAnimation(Self.sliding.unlessReduced(reduceMotion)) { layout.letGo() }
    showSelection(in: list)
  }

  private func menuItemChosen(_ command: RequestTabCommand, _ id: UUID) {
    pointer = nil
    perform(command, id)
  }

  private static var sliding: Animation {
    .easeOut(duration: 0.15)
  }

  private func contentChanged() {
    if drag.isSettling {
      return
    }
    let old = layout
    var new = layout
    new.show(content, pointer: pointer.map(distance(to:)), closedByPointer: closedByPointer)
    let animation: Animation? =
      if new.slides(from: old) {
        Self.sliding
      } else if new.content.renaming != old.content.renaming {
        .lensToggle
      } else {
        nil
      }
    withAnimation(animation?.unlessReduced(reduceMotion)) {
      layout = new
      drag.tabsChanged(new.places)
    }
  }

  private func heldTabChanged(in list: ScrollViewProxy) {
    if drag.held == nil {
      showSelection(in: list)
    }
  }

  private func stripFolded() {
    pointer = nil
    drag.finish()
  }

  private func contentShown(
    _ new: RequestTabLayout.Content,
    after old: RequestTabLayout.Content,
    in list: ScrollViewProxy,
  ) {
    guard new.shown != old.shown, drag.held == nil else { return }
    if layout.isHeld, new.tabs.count < old.tabs.count {
      return
    }
    showSelection(in: list, isAnimated: !old.tabs.isEmpty)
  }

  private func showSelection(in list: ScrollViewProxy, isAnimated: Bool = true) {
    guard let id = layout.content.shown else { return }
    withAnimation(isAnimated ? .lensToggle.unlessReduced(reduceMotion) : nil) { list.scrollTo(id) }
  }
}

struct RequestTabButton: View {
  let tab: RequestTabItem
  let titleWidth: CGFloat
  let isCut: Bool
  let isSelected: Bool
  let pointed: RequestTabLayout.Spot.Part?
  let isMarkHeld: Bool
  let accent: Color
  let select: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Button(action: select) {
      HStack(spacing: 0) {
        Text(verbatim: tab.title)
          .font(.appBody.weight(isSelected ? .semibold : .regular))
          .italic(tab.isPreview)
          .foregroundStyle(isSelected ? accent : .secondary)
          .lineLimit(1)
          .fixedSize()
          .frame(width: titleWidth, height: RequestTabLayout.height, alignment: .leading)
          .mask { fade }
        mark
          .frame(width: RequestTabLayout.markWidth, alignment: .leading)
      }
      .background { wash }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .lensTooltip(verbatim: tab.title)
    .accessibilityLabel(Text(verbatim: tab.title))
    .accessibilityValue(tab.isEdited ? Text("Unsaved changes") : Text(verbatim: ""))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityIdentifier("openRequest\(tab.title)")
  }

  private var fade: some View {
    HStack(spacing: 0) {
      Rectangle()
      LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
        .frame(width: isCut ? 24 : 0)
    }
    .padding(.trailing, isCut ? 0 : -RequestTabLayout.markWidth)
  }

  private var wash: some View {
    RequestTabCard(color: .lensFillHover)
      .animation(hovering) { $0.opacity(pointed == nil ? 0 : 1) }
  }

  static let markBox: CGFloat = 13

  private var mark: some View {
    ZStack {
      Circle()
        .fill(.tertiary)
        .frame(width: 5, height: 5)
        .animation(hovering) { $0.opacity(tab.isEdited && pointed == nil ? 1 : 0) }
      Image(systemName: "xmark")
        .font(.system(size: 8, weight: .semibold))
        .foregroundStyle(isMarkPointed ? .primary : .secondary)
        .frame(width: Self.markBox, height: Self.markBox)
        .background {
          RoundedRectangle(cornerRadius: AppLayout.CornerRadius.sm, style: .continuous)
            .fill(Color.primary.opacity(isMarkHeld ? 0.14 : 0.08))
            .animation(hovering) { $0.opacity(isMarkPointed ? 1 : 0) }
        }
        .animation(hovering) { $0.opacity(pointed == nil ? 0 : tab.isSaving ? 0.42 : 1) }
    }
    .frame(width: Self.markBox)
    .accessibilityHidden(true)
  }

  private var isMarkPointed: Bool {
    pointed == .mark && !tab.isSaving
  }

  private var hovering: Animation? {
    .lensHover.unlessReduced(reduceMotion)
  }
}

struct RequestTabCard: View {
  let color: Color

  var body: some View {
    RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md, style: .continuous)
      .fill(color)
      .padding(.leading, -RequestTabLayout.washOutset)
      .padding(.trailing, RequestTabLayout.markWidth - RequestTabButton.markBox)
      .padding(.vertical, AppLayout.Padding.xs)
  }
}

private struct Narrowing: ViewModifier, Animatable {
  var fraction: CGFloat

  nonisolated var animatableData: CGFloat {
    get { fraction }
    set { fraction = newValue }
  }

  func body(content: Content) -> some View {
    NarrowingLayout(fraction: fraction) {
      content.clipShape(NarrowingClip(fraction: fraction))
    }
    .opacity(fraction)
  }
}

private nonisolated struct NarrowingLayout: Layout {
  var fraction: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
    let size = subviews.first?.sizeThatFits(proposal) ?? .zero
    return CGSize(width: size.width * fraction, height: size.height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
    subviews.first?.place(at: bounds.origin, proposal: proposal)
  }
}

private nonisolated struct NarrowingClip: Shape {
  private static let ring: CGFloat = 8
  private static let reach = RequestTabLayout.maxTitleWidth + RequestTabLayout.markWidth + ring

  let fraction: CGFloat

  func path(in rect: CGRect) -> Path {
    guard fraction < 1 else { return Path(rect.insetBy(dx: -Self.reach, dy: -Self.ring)) }
    let outset = RequestTabLayout.washOutset
    return Path(CGRect(x: rect.minX - outset, y: rect.minY, width: rect.width * fraction + outset, height: rect.height))
  }
}

extension AnyTransition {
  fileprivate static var narrowing: AnyTransition {
    .modifier(active: Narrowing(fraction: 0), identity: Narrowing(fraction: 1))
  }
}
