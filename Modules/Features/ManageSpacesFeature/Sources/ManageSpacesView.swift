import AlertUI
import AppKit
import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import MotionUI
import SpaceAccessClient
import SpaceManagementClient
import SpacesFeature
import SwiftUI
import ThemeUI
import ToastUI
import TooltipUI

public struct ManageSpacesView<Wash: View>: View {
  let store: StoreOf<ManageSpaces>
  @Bindable var editing: StoreOf<SpaceEditing>
  let spaces: StoreOf<SpaceFeature>
  let canEditTheme: (UUID) -> Bool
  let colorHex: (Space) -> String
  let onDismiss: () -> Void
  let onEditTheme: (UUID) -> Void
  let onNewSpace: () -> Void
  let wash: (ThemeRenderState?) -> Wash

  @Environment(ThemeManager.self) private var themeManager: ThemeManager?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @FocusState private var focusedNameField: UUID?

  @State private var reorderDrag: ReorderDrag?

  public init(
    store: StoreOf<ManageSpaces>,
    spaces: StoreOf<SpaceFeature>,
    canEditTheme: @escaping (UUID) -> Bool,
    colorHex: @escaping (Space) -> String,
    onDismiss: @escaping () -> Void,
    onEditTheme: @escaping (UUID) -> Void,
    onNewSpace: @escaping () -> Void,
    @ViewBuilder wash: @escaping (ThemeRenderState?) -> Wash,
  ) {
    self.store = store
    editing = store.scope(state: \.editing, action: \.editing)
    self.spaces = spaces
    self.canEditTheme = canEditTheme
    self.colorHex = colorHex
    self.onDismiss = onDismiss
    self.onEditTheme = onEditTheme
    self.onNewSpace = onNewSpace
    self.wash = wash
  }

  public var body: some View {
    ZStack(alignment: .topLeading) {
      wash(nil)

      Color.clear
        .contentShape(Rectangle())
        .onTapGesture { onDismiss() }

      VStack(alignment: .leading, spacing: 0) {
        header
          .frame(height: ManageSpacesMetrics.headerHeight)
          .padding(.horizontal, ManageSpacesMetrics.pageMargin)

        panelRow
      }
    }
    .task { await store.send(.task).finish() }
    .onChange(of: editing.renamingSpaceId) { _, spaceId in
      focusedNameField = spaceId
    }
    .deleteSpaceAlert(editing)
  }

  private var chromePrimary: Color {
    ThemeCanvasComposer.toolbarText(isDark: colorScheme == .dark)
  }

  private var chromeSecondary: Color {
    ThemeCanvasComposer.toolbarText(isDark: colorScheme == .dark, opacity: 0.6)
  }

  private var chromeTertiary: Color {
    ThemeCanvasComposer.toolbarText(isDark: colorScheme == .dark, opacity: 0.4)
  }

  private func panelText(_ isDark: Bool, _ opacity: Double = 0.8) -> Color {
    ThemeCanvasComposer.toolbarText(isDark: isDark, opacity: opacity)
  }

  private var header: some View {
    HStack(spacing: AppLayout.Padding.md) {
      Text("Spaces")
        .font(.title2.bold())
        .foregroundStyle(chromePrimary)

      Spacer(minLength: 0)

      Button { onDismiss() } label: {
        Image(systemName: "xmark")
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(chromeSecondary)
          .frame(width: 28, height: 28)
          .contentShape(Rectangle())
          .hoverHighlight()
      }
      .buttonStyle(.plain)
      .lensTooltip("Close (Esc)")
      .accessibilityIdentifier("manageSpaces-close")
    }
  }

  private var panelRow: some View {
    GeometryReader { geo in
      ScrollView(.horizontal) {
        HStack(alignment: .top, spacing: ManageSpacesMetrics.panelGap) {
          ForEach(displaySpaces) { space in
            spacePanel(space)
          }
          newSpacePanel
        }
        .padding(.horizontal, ManageSpacesMetrics.pageMargin)
        .padding(.bottom, ManageSpacesMetrics.indicatorStrip)
        .frame(height: geo.size.height)
      }
    }
    .padding(.bottom, ManageSpacesMetrics.bottomMargin - ManageSpacesMetrics.indicatorStrip)
  }

  private var displaySpaces: [Space] {
    guard let drag = reorderDrag else { return spaces.spaces }
    let byId = Dictionary(uniqueKeysWithValues: spaces.spaces.map { ($0.id, $0) })
    let ordered = drag.order.compactMap { byId[$0] }
    guard ordered.count == spaces.spaces.count else { return spaces.spaces }
    return ordered
  }

  private func spacePanel(_ space: Space) -> some View {
    let renderState = panelRenderState(for: space)
    let isDark = panelPrefersDarkSkin(renderState)
    let isActive = space.id == spaces.activeSpaceId
    let isGrabbed = reorderDrag?.spaceId == space.id
    let sharingStatus = editing.state.sharingStatus(for: space.id)
    let role = SpaceRolePresentation(access: sharingStatus.access)

    return VStack(alignment: .leading, spacing: 0) {
      panelHeader(space, isActive: isActive, isDark: isDark, role: role)

      sharingStatusLine(sharingStatus, role: role, isDark: isDark)

      ruleList(for: space, isDark: isDark)
        .padding(.top, AppLayout.Padding.md)

      Spacer(minLength: AppLayout.Padding.sm)

      Text(store.state.metaLine(for: space.id))
        .font(.appCaption)
        .foregroundStyle(panelText(isDark, 0.6))
        .monospacedDigit()
        .padding(.bottom, AppLayout.Padding.sm)

      sharingActionButton(space, role: role, isDark: isDark)

      panelFooter(space, isDark: isDark, role: role)
    }
    .padding(.horizontal, AppLayout.Padding.lg)
    .padding(.top, AppLayout.Padding.lg)
    .padding(.bottom, AppLayout.Padding.md)
    .frame(width: ManageSpacesMetrics.panelWidth, alignment: .topLeading)
    .frame(maxHeight: .infinity)
    .background {
      ZStack {
        Color.lensCanvas
        wash(renderState)
      }
    }
    .clipShape(ManageSpacesMetrics.panelShape)
    .overlay {
      ManageSpacesMetrics.panelShape
        .strokeBorder(panelText(isDark, 0.08), lineWidth: 1)
    }
    .environment(\.colorScheme, isDark ? .dark : .light)
    .scaleEffect(isGrabbed ? 1.03 : 1)
    .shadow(color: .black.opacity(isGrabbed ? 0.22 : 0), radius: 18, y: 10)
    .offset(x: isGrabbed ? grabbedPanelOffset : 0)
    .zIndex(isGrabbed ? 1 : 0)
    .contentShape(Rectangle())
    .onTapGesture { spacePanelTapped(space) }
    .allowsWindowActivationEvents()
    .lensTooltip("\(space.name), \(role.accessibilityDescription). Switch to this Space.")
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(space.name), \(role.accessibilityDescription)")
    .accessibilityIdentifier("manageSpaces-card-\(space.name)")
  }

  private var grabbedPanelOffset: CGFloat {
    guard let drag = reorderDrag else { return 0 }
    return drag.translation - CGFloat(drag.slotShift) * ManageSpacesMetrics.slotWidth
  }

  private func panelRenderState(for space: Space) -> ThemeRenderState {
    let state: ThemeRenderState =
      if space.id == spaces.activeSpaceId, let themeManager {
        themeManager.renderState
      } else {
        ThemeManager.renderState(from: spaces.spaceThemes[space.id])
      }
    guard state.dots.isEmpty else { return state }
    return ThemeRenderState(
      dots: [ThemeDot(baseHex: colorHex(space), x: 0, y: 0)],
      intensity: ManageSpacesMetrics.fallbackWashIntensity,
      noise: 0,
      usesThemedMesh: true,
    )
  }

  private func panelPrefersDarkSkin(_ state: ThemeRenderState) -> Bool {
    let rgbs = state.dots.map { ThemeCanvasComposer.rgb(ofHex: $0.hex) }
    guard !rgbs.isEmpty else { return colorScheme == .dark }
    let mean = rgbs.reduce(SIMD3<Double>(0, 0, 0), +) / Double(rgbs.count)
    return ThemeCanvasComposer.prefersDarkChrome(canvas: mean)
  }

  private func panelHeader(
    _ space: Space,
    isActive: Bool,
    isDark: Bool,
    role: SpaceRolePresentation,
  ) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Circle()
        .fill(Color(appHex: colorHex(space)) ?? .accentColor)
        .overlay(Circle().strokeBorder(panelText(isDark, 0.15), lineWidth: 1))
        .frame(width: 10, height: 10)

      if role.showsSharedGlyph {
        Image(systemName: "person.2.fill")
          .font(.appBadge)
          .foregroundStyle(panelText(isDark, 0.6))
          .accessibilityHidden(true)
      }

      nameLabel(space, isDark: isDark, canEdit: role.canEditIdentity)

      if isActive {
        activePill(isDark: isDark)
      }

      Spacer(minLength: 0)

      if role.canEditIdentity {
        Button { editing.send(.renameButtonTapped(space)) } label: {
          Image(systemName: "pencil")
            .font(.appCaption.weight(.medium))
            .foregroundStyle(panelText(isDark, 0.4))
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
            .hoverHighlight(cornerRadius: AppLayout.CornerRadius.sm)
        }
        .buttonStyle(.plain)
        .lensTooltip("Rename")
        .accessibilityIdentifier("manageSpaces-rename-\(space.name)")
      }
    }
  }

  @ViewBuilder
  private func sharingStatusLine(
    _ status: SpaceSharingStatus,
    role: SpaceRolePresentation,
    isDark: Bool,
  ) -> some View {
    if let roleLabel = role.rolePillLabel {
      HStack(spacing: AppLayout.Padding.sm) {
        Text(roleLabel.uppercased())
          .font(.system(size: 9, weight: .semibold))
          .tracking(0.4)
          .foregroundStyle(panelText(isDark, 0.6))
          .padding(.horizontal, 6)
          .padding(.vertical, 2.5)
          .background(Capsule().fill(panelText(isDark, 0.08)))

        if status.participantCount > 0 {
          Text(participantCountLabel(status.participantCount))
            .font(.appCaption)
            .foregroundStyle(panelText(isDark, 0.6))
            .monospacedDigit()
        }
      }
      .padding(.top, AppLayout.Padding.sm)
      .accessibilityElement(children: .combine)
      .accessibilityLabel(role.accessibilityDescription)
    }
  }

  private func activePill(isDark: Bool) -> some View {
    Text("ACTIVE")
      .font(.system(size: 9, weight: .semibold))
      .tracking(0.5)
      .foregroundStyle(panelText(isDark, 0.6))
      .padding(.horizontal, 6)
      .padding(.vertical, 2.5)
      .background(Capsule().fill(panelText(isDark, 0.08)))
  }

  @ViewBuilder
  private func nameLabel(_ space: Space, isDark: Bool, canEdit: Bool) -> some View {
    if canEdit, editing.renamingSpaceId == space.id {
      TextField("Space name", text: $editing.nameDraft)
        .textFieldStyle(.plain)
        .font(.appHeadline)
        .foregroundStyle(panelText(isDark))
        .focused($focusedNameField, equals: space.id)
        .onSubmit { editing.send(.renameCommitted(space)) }
        .onExitCommand { editing.send(.renameCancelled) }
        .onChange(of: focusedNameField) { _, focused in
          if focused != space.id, editing.renamingSpaceId == space.id {
            editing.send(.renameCommitted(space))
          }
        }
        .accessibilityIdentifier("manageSpaces-renameField")
    } else {
      Text(space.name)
        .font(.appHeadline)
        .foregroundStyle(panelText(isDark))
        .lineLimit(1)
        .truncationMode(.tail)
    }
  }

  @ViewBuilder
  private func ruleList(for space: Space, isDark: Bool) -> some View {
    let digests = store.summaries.ruleDigests[space.id] ?? []
    if digests.isEmpty {
      Text("No rules")
        .font(.system(size: 12))
        .foregroundStyle(panelText(isDark, 0.4))
        .padding(.vertical, AppLayout.Padding.xs)
    } else {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(Array(digests.prefix(ManageSpacesMetrics.maxRuleRows).enumerated()), id: \.offset) { _, digest in
          ruleRow(digest, isDark: isDark)
        }
        if digests.count > ManageSpacesMetrics.maxRuleRows {
          Text("+\(digests.count - ManageSpacesMetrics.maxRuleRows) more")
            .font(.appCaption.weight(.medium))
            .foregroundStyle(panelText(isDark, 0.4))
            .padding(.leading, 24)
            .padding(.top, AppLayout.Padding.xs)
        }
      }
    }
  }

  private func ruleRow(_ digest: SpaceRuleDigest, isDark: Bool) -> some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Image(systemName: digest.kind.glyph)
        .font(.appBadge)
        .foregroundStyle(digest.kind.tint)
        .frame(width: 16, height: 16)

      Text(digest.name)
        .font(.system(size: 12.5))
        .foregroundStyle(panelText(isDark))
        .lineLimit(1)
        .truncationMode(.tail)
    }
    .frame(height: 26)
    .lensTooltip(verbatim: digest.kind.label)
  }

  @ViewBuilder
  private func sharingActionButton(
    _ space: Space,
    role: SpaceRolePresentation,
    isDark: Bool,
  ) -> some View {
    if
      !space.isDefault,
      let action = role.sharingAction,
      let label = role.sharingActionLabel,
      let symbol = role.sharingActionSymbol {
      Button {
        editing.send(.sharingActionButtonTapped(spaceId: space.id, action: action))
      } label: {
        Label(label, systemImage: symbol)
          .font(.appCaption.weight(.medium))
          .foregroundStyle(panelText(isDark, 0.8))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, AppLayout.Padding.sm)
          .padding(.vertical, 7)
          .background(panelText(isDark, 0.08), in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.md))
          .hoverHighlight(cornerRadius: AppLayout.CornerRadius.md)
      }
      .buttonStyle(.plain)
      .disabled(editing.isSharingWorking)
      .lensTooltip(verbatim: role.accessibilityDescription)
      .accessibilityLabel("\(label), \(role.accessibilityDescription)")
      .padding(.bottom, AppLayout.Padding.sm)
    }
  }

  private func panelFooter(
    _ space: Space,
    isDark: Bool,
    role: SpaceRolePresentation,
  ) -> some View {
    HStack(spacing: 0) {
      if !space.isDefault, role.canReorder {
        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
          .font(.appCaption.weight(.medium))
          .foregroundStyle(panelText(isDark, 0.4))
          .frame(width: 24, height: 24)
          .contentShape(Rectangle())
          .onTapGesture {
          }
          .gesture(reorderGesture(for: space))
          .lensTooltip("Drag to reorder")
          .accessibilityIdentifier("manageSpaces-reorder-\(space.name)")
      }

      Spacer(minLength: 0)

      panelMenu(space, isDark: isDark, role: role)
    }
  }

  private func copySpaceIDButtonTapped(_ space: Space) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(space.id.uuidString, forType: .string)
    ToastCenter.shared.show(String(localized: "Copied Space ID"), topic: .copied)
  }

  @ViewBuilder
  func panelMenuItems(_ space: Space, role: SpaceRolePresentation) -> some View {
    let editsTheme = canEditTheme(space.id)

    if role.canEditIdentity {
      Button("Rename") { editing.send(.renameButtonTapped(space)) }
    }
    if editsTheme {
      Button("Edit Theme Color…") { editThemeButtonTapped(space) }
    }

    if role.canEditIdentity || editsTheme {
      Divider()
    }
    Button("Copy Space ID") { copySpaceIDButtonTapped(space) }

    if !space.isDefault, role.canDelete {
      Divider()
      Button("Delete Space…", role: .destructive) { editing.send(.deleteButtonTapped(space)) }
    }
  }

  private func panelMenu(
    _ space: Space,
    isDark: Bool,
    role: SpaceRolePresentation,
  ) -> some View {
    Menu {
      panelMenuItems(space, role: role)
    } label: {
      Image(systemName: "ellipsis")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(panelText(isDark, 0.6))
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
        .hoverHighlight(cornerRadius: AppLayout.CornerRadius.sm)
    }
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .lensTooltip("Space options")
    .accessibilityIdentifier("manageSpaces-menu-\(space.name)")
  }

  private var newSpacePanel: some View {
    Button { onNewSpace() } label: {
      VStack(spacing: AppLayout.Padding.sm) {
        Image(systemName: "plus")
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(chromeSecondary)
        Text("New Space")
          .font(.appCaption)
          .foregroundStyle(chromeTertiary)
      }
      .frame(width: ManageSpacesMetrics.panelWidth * 0.4)
      .frame(maxHeight: .infinity)
      .background {
        ManageSpacesMetrics.panelShape
          .strokeBorder(
            chromeTertiary.opacity(0.5),
            style: StrokeStyle(lineWidth: 1, dash: [5, 4]),
          )
      }
      .contentShape(ManageSpacesMetrics.panelShape)
      .hoverHighlight(cornerRadius: ManageSpacesMetrics.panelRadius)
    }
    .buttonStyle(.plain)
    .lensTooltip("New Space")
    .accessibilityIdentifier("manageSpaces-new")
  }

  private func spacePanelTapped(_ space: Space) {
    commitRename()
    store.send(.spacePanelTapped(space.id))
    onDismiss()
  }

  private func editThemeButtonTapped(_ space: Space) {
    commitRename()
    onDismiss()
    onEditTheme(space.id)
  }

  private func commitRename() {
    if let renamed = spaces.spaces.first(where: { $0.id == editing.renamingSpaceId }) {
      editing.send(.renameCommitted(renamed))
    }
  }

  private func participantCountLabel(_ count: Int) -> String {
    count == 1 ? String(localized: "\(count) participant") : String(localized: "\(count) participants")
  }

  private struct ReorderDrag {
    let spaceId: UUID
    let originalIndex: Int
    var order: [UUID]
    var translation: CGFloat = 0
    var slotShift = 0
  }

  private func reorderGesture(for space: Space) -> some Gesture {
    DragGesture(minimumDistance: 2, coordinateSpace: .global)
      .onChanged { value in
        updateReorderDrag(for: space, translation: value.translation.width)
      }
      .onEnded { _ in
        settleReorderDrag(for: space)
      }
  }

  private var reflow: Animation? {
    ManageSpacesMetrics.reorderSpring.unlessReduced(reduceMotion)
  }

  private func updateReorderDrag(for space: Space, translation: CGFloat) {
    if reorderDrag == nil {
      guard !space.isDefault else { return }
      let ids = spaces.spaces.map(\.id)
      guard let index = ids.firstIndex(of: space.id) else { return }
      withAnimation(reflow) {
        reorderDrag = ReorderDrag(spaceId: space.id, originalIndex: index, order: ids)
      }
    }
    guard var drag = reorderDrag, drag.spaceId == space.id else { return }
    drag.translation = translation

    var didSwap = false
    while true {
      let currentIndex = drag.originalIndex + drag.slotShift
      let displacement = drag.translation - CGFloat(drag.slotShift) * ManageSpacesMetrics.slotWidth
      if displacement > ManageSpacesMetrics.slotWidth / 2, currentIndex + 1 < drag.order.count {
        drag.order.swapAt(currentIndex, currentIndex + 1)
        drag.slotShift += 1
        didSwap = true
      } else if displacement < -ManageSpacesMetrics.slotWidth / 2, currentIndex - 1 >= 1 {
        drag.order.swapAt(currentIndex, currentIndex - 1)
        drag.slotShift -= 1
        didSwap = true
      } else {
        break
      }
    }

    if didSwap {
      withAnimation(reflow) { reorderDrag = drag }
    } else {
      reorderDrag = drag
    }
  }

  private func settleReorderDrag(for space: Space) {
    guard var drag = reorderDrag, drag.spaceId == space.id else { return }
    drag.translation = CGFloat(drag.slotShift) * ManageSpacesMetrics.slotWidth
    let landedOrder = drag.order
    withAnimation(reflow, completionCriteria: .logicallyComplete) {
      reorderDrag = drag
    } completion: {
      withAnimation(reflow) {
        reorderDrag = nil
        spaces.send(.spacesReordered(landedOrder))
      }
    }
  }
}

@MainActor
enum ManageSpacesMetrics {
  static let fallbackWashIntensity = 0.42

  static let maxRuleRows = 8

  static let slotWidth: CGFloat = panelWidth + panelGap

  static let reorderSpring: Animation = .spring(response: 0.3, dampingFraction: 0.82)

  static let panelWidth: CGFloat = 270
  static let panelRadius: CGFloat = 12
  static let panelGap: CGFloat = 20
  static let pageMargin: CGFloat = AppLayout.SemanticSpacing.pageMarginS
  static let headerHeight: CGFloat = 48
  static let bottomMargin: CGFloat = 56
  static let indicatorStrip: CGFloat = 8

  static var panelShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: panelRadius, style: .continuous)
  }
}

#if DEBUG
#Preview {
  ManageSpacesView(
    store: Store(initialState: ManageSpaces.State()) { ManageSpaces() },
    spaces: Store(initialState: SpaceFeature.State(spaces: [
      .makeDefault(),
      Space(name: "Acme API", colorHex: "#9A2D3F", sortOrder: 1),
    ])) { SpaceFeature() },
    canEditTheme: { _ in true },
    colorHex: { $0.colorHex },
    onDismiss: {
    },
    onEditTheme: { _ in },
    onNewSpace: {
    },
    wash: { _ in Color.clear },
  )
  .environment(ThemeManager())
  .frame(width: 960, height: 640)
  .background(Color(appHex: "#e6ebfb"))
}
#endif
