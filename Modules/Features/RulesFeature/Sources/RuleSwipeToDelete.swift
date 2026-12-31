import AlertUI
import AppKit
import DesignTokens
import MotionUI
import SwiftUI

struct RuleSwipeToDelete: ViewModifier {
  let id: UUID
  let isEnabled: Bool
  @Binding var revealedID: UUID?
  let onDelete: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var tracker: SwipeTracker = .init()
  @State private var width: CGFloat = 0

  func body(content: Content) -> some View {
    let offset = isEnabled ? tracker.offset : 0
    content
      .offset(x: offset)
      .background(alignment: .trailing) {
        if offset < 0 {
          deleteButton(width: -offset)
        }
      }
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
      .onHover { tracker.setHovered($0, enabled: isEnabled) }
      .onChange(of: isEnabled) { _, enabled in
        if !enabled {
          tracker.settle(to: 0, animated: !reduceMotion)
        }
      }
      .onChange(of: revealedID) { _, revealed in
        if revealed != id, tracker.offset != 0, !tracker.isTracking {
          tracker.settle(to: 0, animated: !reduceMotion)
        }
      }
      .onAppear {
        tracker.onEnd = { offset in
          let fullSwipe = min(max(width * 0.45, Self.revealWidth * 2), 260)
          if -offset >= fullSwipe {
            tracker.settle(to: 0, animated: !reduceMotion)
            revealedID = nil
            onDelete()
          } else if -offset >= Self.revealWidth / 2 {
            tracker.settle(to: -Self.revealWidth, animated: !reduceMotion)
            revealedID = id
          } else {
            tracker.settle(to: 0, animated: !reduceMotion)
            if revealedID == id {
              revealedID = nil
            }
          }
        }
        tracker.onBegin = { revealedID = id }
      }
      .onDisappear { tracker.stop() }
  }

  static let revealWidth: CGFloat = 84

  private func deleteButton(width: CGFloat) -> some View {
    Button {
      tracker.settle(to: 0, animated: !reduceMotion)
      revealedID = nil
      onDelete()
    } label: {
      VStack(spacing: 3) {
        Image(systemName: "trash")
          .font(.system(size: 13, weight: .semibold))
        if width > 64 {
          Text("Delete")
            .font(.system(size: 11, weight: .medium))
        }
      }
      .foregroundStyle(.white)
      .frame(width: max(width - 6, 0))
      .frame(maxHeight: .infinity)
      .background(LensInk.destructive, in: RoundedRectangle(cornerRadius: AppLayout.CornerRadius.xl, style: .continuous))
    }
    .buttonStyle(.plain)
    .allowsWindowActivationEvents(false)
    .accessibilityLabel("Delete Rule")
  }
}

extension View {
  func ruleSwipeToDelete(
    id: UUID,
    isEnabled: Bool,
    revealedID: Binding<UUID?>,
    onDelete: @escaping () -> Void,
  ) -> some View {
    modifier(RuleSwipeToDelete(id: id, isEnabled: isEnabled, revealedID: revealedID, onDelete: onDelete))
  }
}

@MainActor
@Observable
final class SwipeTracker {
  private(set) var offset: CGFloat = 0
  private(set) var isTracking = false

  @ObservationIgnored var onBegin: () -> Void = {
  }

  @ObservationIgnored var onEnd: (CGFloat) -> Void = { _ in }

  @ObservationIgnored private var monitor: Any?
  @ObservationIgnored private var isHovered = false
  @ObservationIgnored private var travel: CGSize = .zero
  @ObservationIgnored private var startOffset: CGFloat = 0
  @ObservationIgnored private var isSwallowingMomentum = false

  func setHovered(_ hovered: Bool, enabled: Bool) {
    isHovered = hovered && enabled
    if isHovered {
      start()
    } else if !isTracking, !isSwallowingMomentum {
      stop()
    }
  }

  func settle(to target: CGFloat, animated: Bool) {
    isTracking = false
    withAnimation(animated ? .lensSnappy : nil) { offset = target }
  }

  func stop() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
  }

  private func start() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
      let passes = MainActor.assumeIsolated { self?.passes(event) ?? true }
      return passes ? event : nil
    }
  }

  private func passes(_ event: NSEvent) -> Bool {
    guard event.hasPreciseScrollingDeltas else { return true }
    if event.momentumPhase != [] {
      if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
        isSwallowingMomentum = false
        if !isHovered {
          stop()
        }
      }
      return !isSwallowingMomentum
    }
    let dx = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
    let dy = event.scrollingDeltaY
    switch event.phase {
    case .began, .mayBegin:
      isSwallowingMomentum = false
      travel = .zero
      isTracking = false
      startOffset = offset
      return true

    case .changed:
      if isTracking {
        travel.width += dx
      } else {
        guard isHovered else { return true }
        travel.width += dx
        travel.height += dy
        guard abs(travel.width) > 10, abs(travel.width) > abs(travel.height) * 1.5 else { return true }
        isTracking = true
        onBegin()
      }
      let proposed = startOffset + travel.width
      offset = proposed > 0 ? proposed / 3 : proposed
      return false

    case .ended, .cancelled:
      guard isTracking else { return true }
      isTracking = false
      isSwallowingMomentum = true
      onEnd(offset)
      return false

    default:
      return true
    }
  }
}
