import ButtonsUI
import ComposableArchitecture
import DesignTokens
import LensFoundation
import LensSync
import MotionUI
import ProxyEngine
import SidebarUI
import SpaceAccessClient
import SpacesFeature
import SwiftUI
import TooltipUI

struct SpacePageControl: View {
  let store: StoreOf<SpaceFeature>
  var position: Double?
  let onSwitch: (UUID) -> Void
  var onReorder: ([UUID]) -> Void = { _ in }
  var onSearch: () -> Void = {
  }

  @State private var drag: SpaceDotDrag?
  @GestureState private var isDragging = false
  @Environment(AppState.self) private var appState: AppState?
  @Environment(SpaceSharingManager.self) private var sharingManager: SpaceSharingManager?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  static let height: CGFloat = 44

  var body: some View {
    let movable = movable
    HStack(spacing: 0) {
      ForEach((drag?.spaces ?? spaces).enumerated(), id: \.element.id) { index, space in
        let isHeld = drag?.id == space.id
        let isLifted = isHeld && drag?.isSettling == false
        let offset = drag?.offset(at: index) ?? 0
        dot(for: space, page: index + 1, isLifted: isLifted)
          .scaleEffect(isLifted ? Self.liftedDotScale : 1)
          .offset(x: offset)
          .transaction(value: offset) { transaction in
            if isLifted {
              transaction.animation = nil
            }
          }
          .zIndex(isHeld ? 1 : 0)
          .highPriorityGesture(reorderGesture(for: space), including: movable.contains(space.id) ? .all : .subviews)
          .accessibilityActions {
            if movable.contains(space.id) {
              Button("Move Left") { move(space, by: -1) }
              Button("Move Right") { move(space, by: 1) }
            }
          }
      }
    }
    .frame(maxWidth: .infinity)
    .onChange(of: isDragging) { _, isDragging in
      if !isDragging {
        dotReleased()
      }
    }
    .overlay(alignment: .trailing) {
      Button(action: onSearch) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(.lensChrome)
          .frame(width: 28, height: 28)
          .contentShape(Rectangle())
          .hoverHighlight()
      }
      .buttonStyle(.plain)
      .lensTooltip("Command Bar", shortcut: "⌘L")
      .accessibilityLabel("Command Bar")
      .accessibilityIdentifier("sidebarSearch")
      .padding(.trailing, 10)
    }
    .frame(height: Self.height)
  }

  static let dotSize: CGFloat = 6
  static let activeDotOpacity = 0.85
  static let inactiveDotOpacity = 0.25
  static let liftedDotScale: CGFloat = 2

  @ViewBuilder
  private func dot(for space: Space, page: Int, isLifted: Bool) -> some View {
    let isActive = space.id == store.activeSpaceId
    let weight = isLifted ? 1 : position.map { max(0, 1 - abs($0 - Double(page))) } ?? (isActive ? 1 : 0)
    let opacity = Self.inactiveDotOpacity + weight * (Self.activeDotOpacity - Self.inactiveDotOpacity)
    let access = appState?.teamAccess(space.id) ?? sharingManager?.access(for: space.id)
      ?? (space.isDefault ? .personal : .unavailable)
    let role = SpaceRolePresentation(access: access)
    Button {
      onSwitch(space.id)
    } label: {
      ZStack(alignment: .bottomTrailing) {
        Circle()
          .fill(Color.primary.opacity(opacity))
          .frame(width: Self.dotSize, height: Self.dotSize)

        if role.showsSharedGlyph {
          Image(systemName: "person.2.fill")
            .font(.system(size: 5, weight: .bold))
            .foregroundStyle(.secondary)
            .offset(x: 5, y: 4)
        }
      }
      .frame(width: SpaceDotDrag.slotWidth, height: 28)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .lensTooltip(verbatim: helpLabel(space: space, role: role))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(helpLabel(space: space, role: role))
    .accessibilityHint("Switch Space")
    .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
  }

  private var spaces: [Space] {
    appState?.spaces ?? store.spaces
  }

  private var movable: Set<UUID> {
    guard appState?.teamWorkspace == nil else { return [] }
    return Set(store.spaces.filter { !$0.isDefault && appState?.isTeamSpace($0.id) != true }.map(\.id))
  }

  private func reorderGesture(for space: Space) -> some Gesture {
    DragGesture(minimumDistance: SidebarMetrics.dragDistance, coordinateSpace: .global)
      .updating($isDragging) { _, isDragging, _ in isDragging = true }
      .onChanged { dotDragged(space, by: $0.translation.width) }
  }

  private func dotDragged(_ space: Space, by distance: CGFloat) {
    if let held = drag, held.id == space.id, !held.isSettling {
      var next = held
      if next.move(to: distance) {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        withAnimation(Animation.spaceDotsPart.unlessReduced(reduceMotion)) { drag = next }
      } else {
        drag = next
      }
    } else if var picked = SpaceDotDrag(space.id, among: spaces, movable: movable) {
      _ = picked.move(to: distance)
      withAnimation(Animation.spaceDotsPart.unlessReduced(reduceMotion)) { drag = picked }
    }
  }

  private func dotReleased() {
    guard var drag, !drag.isSettling else { return }
    drag.settle()
    withAnimation(Animation.spaceDotSettle.unlessReduced(reduceMotion), completionCriteria: .logicallyComplete) {
      self.drag = drag
    } completion: {
      if self.drag?.isSettling == true {
        self.drag = nil
      }
    }
    if drag.hasMoved {
      onReorder(drag.order)
    }
  }

  private func move(_ space: Space, by step: Int) {
    guard
      var drag = SpaceDotDrag(space.id, among: spaces, movable: movable),
      drag.move(to: CGFloat(step) * SpaceDotDrag.slotWidth)
    else { return }
    onReorder(drag.order)
  }

  private func helpLabel(space: Space, role: SpaceRolePresentation) -> String {
    if appState?.isTeamSpace(space.id) == true {
      return String(localized: "Team Space · \(space.name)")
    }
    return "\(space.name), \(role.accessibilityDescription)"
  }
}

extension Animation {
  fileprivate static let spaceDotsPart: Animation = .timingCurve(0.25, 0.46, 0.45, 0.94, duration: 0.15)
  fileprivate static let spaceDotSettle: Animation = .timingCurve(0.25, 0.46, 0.45, 0.94, duration: 0.18)
}

#if DEBUG
#Preview {
  SpacePageControl(
    store: Store(initialState: SpaceFeature.State(spaces: [
      .makeDefault(),
      Space(name: "Acme API", colorHex: "#9A2D3F", sortOrder: 1),
      Space(name: "Staging", colorHex: "#1A8580", sortOrder: 2),
    ])) {
      SpaceFeature()
    },
    onSwitch: { _ in },
  )
  .frame(width: 240)
}
#endif
