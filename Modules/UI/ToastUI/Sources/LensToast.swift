import ButtonsUI
import MotionUI
import Observation
import SwiftUI

@MainActor
@Observable
public final class ToastCenter {
  public static let shared: ToastCenter = .init()

  public private(set) var queue: ToastQueue = .init()
  @ObservationIgnored private var clock: Task<Void, Never>?
  @ObservationIgnored private var actions: [Toast.ID: @MainActor () -> Void] = [:]

  public init() {
  }

  public func show(_ message: String, kind: Toast.Kind = .success, topic: Toast.Topic? = nil) {
    show(Toast(message, kind: kind, topic: topic), perform: nil)
  }

  public func show(
    _ message: String,
    kind: Toast.Kind = .success,
    topic: Toast.Topic? = nil,
    action title: String,
    perform: @escaping @MainActor () -> Void,
  ) {
    show(Toast(message, kind: kind, topic: topic, actionTitle: title), perform: perform)
  }

  private func show(_ toast: Toast, perform: (@MainActor () -> Void)?) {
    let shownID = queue.show(toast)
    actions[shownID] = perform
    startClock()
  }

  public func dismiss(_ id: Toast.ID) {
    queue.dismiss(id)
    forgetActions()
  }

  func performAction(of id: Toast.ID) {
    SecondClickGuard.shared.start()
    let action = actions[id]
    dismiss(id)
    action?()
  }

  private func forgetActions() {
    let shown = Set(queue.toasts.map(\.id))
    actions = actions.filter { shown.contains($0.key) }
  }

  func setHovering(_ hovering: Bool) {
    queue.setPaused(hovering)
  }

  private func startClock() {
    guard clock == nil else { return }
    clock = Task { [weak self] in
      let step: TimeInterval = 0.25
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(step))
        guard let self else { return }
        queue.tick(step)
        forgetActions()
        if queue.entries.isEmpty {
          clock = nil
          return
        }
      }
    }
  }
}

extension View {
  public func lensToastHost(_ center: ToastCenter = .shared) -> some View {
    overlayPreferenceValue(ToastAnchorKey.self) { anchor in
      GeometryReader { proxy in
        let frame = anchor.map { proxy[$0] } ?? proxy.frame(in: .local)
        ToastStack(center: center, width: frame.width)
          .frame(width: frame.width, height: frame.height, alignment: .top)
          .position(x: frame.midX, y: frame.midY)
      }
    }
  }

  public func lensToastAnchor() -> some View {
    anchorPreference(key: ToastAnchorKey.self, value: .bounds) { $0 }
  }
}

private struct ToastAnchorKey: PreferenceKey {
  static var defaultValue: Anchor<CGRect>? {
    nil
  }

  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = value ?? nextValue()
  }
}

private struct ToastStack: View {
  let center: ToastCenter
  let width: CGFloat

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isOpen: Bool = false

  var body: some View {
    let entries = center.queue.entries
    ToastStackLayout(isOpen: isOpen) {
      ForEach(Array(entries.enumerated().reversed()), id: \.element.toast.id) { age, entry in
        let toast = entry.toast
        let depth = entries.count - 1 - age
        ToastView(
          toast: toast,
          repeats: entry.repeats,
          isCovered: depth > 0 && !isOpen,
          contentWidth: ToastStackMetrics.contentWidth(in: width),
          onAction: { center.performAction(of: toast.id) },
          onDismiss: { center.dismiss(toast.id) },
        )
        .scaleEffect(ToastStackMetrics.scale(atDepth: depth, isOpen: isOpen), anchor: .bottom)
        .zIndex(Double(age))
        .transition(reduceMotion ? .toastFade : .toastPresence)
      }
    }
    .animation(restackAnimation.unlessReduced(reduceMotion), value: entries.map(\.toast.id))
    .animation(ToastStyle.layerAnimation.unlessReduced(reduceMotion), value: isOpen)
    .padding(.top, ToastStyle.edgeInset)
    .onHover { pointerMoved(over: $0) }
  }

  private var restackAnimation: Animation {
    isOpen ? ToastStyle.restackSpring : ToastStyle.layerAnimation
  }

  private func pointerMoved(over isOver: Bool) {
    isOpen = isOver
    center.setHovering(isOver)
  }
}

extension AnyTransition {
  fileprivate static var toastPresence: AnyTransition {
    .asymmetric(
      insertion: .toastShift(scale: ToastStyle.appearScale).animation(ToastStyle.appearSpring)
        .combined(with: .toastBlur(ToastStyle.appearBlur).animation(ToastStyle.appearFade))
        .combined(with: .opacity.animation(ToastStyle.appearFade)),
      removal: .toastShift(scale: ToastStyle.dismissScale).animation(ToastStyle.dismissSpring)
        .combined(with: .toastBlur(ToastStyle.dismissBlur).animation(ToastStyle.dismissFade))
        .combined(with: .opacity.animation(ToastStyle.dismissFade)),
    )
  }

  fileprivate static var toastFade: AnyTransition {
    .asymmetric(
      insertion: .opacity.animation(ToastStyle.appearFade),
      removal: .opacity.animation(ToastStyle.dismissFade),
    )
  }

  private static func toastShift(scale: CGFloat) -> AnyTransition {
    .modifier(
      active: ToastShift(scale: scale, offset: -ToastStyle.travel),
      identity: ToastShift(scale: 1, offset: 0),
    )
  }

  private static func toastBlur(_ radius: CGFloat) -> AnyTransition {
    .modifier(active: ToastBlur(radius: radius), identity: ToastBlur(radius: 0))
  }
}

private nonisolated struct ToastShift: GeometryEffect {
  var scale: CGFloat
  var offset: CGFloat

  var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { .init(scale, offset) }
    set {
      scale = newValue.first
      offset = newValue.second
    }
  }

  func effectValue(size: CGSize) -> ProjectionTransform {
    let center = CGPoint(x: size.width / 2, y: size.height / 2)
    return ProjectionTransform(
      CGAffineTransform(translationX: center.x, y: center.y + offset)
        .scaledBy(x: scale, y: scale)
        .translatedBy(x: -center.x, y: -center.y)
    )
  }
}

private struct ToastBlur: ViewModifier {
  let radius: CGFloat

  func body(content: Content) -> some View {
    content.blur(radius: radius)
  }
}

struct ToastView: View {
  let toast: Toast
  var repeats: Int = 0
  var isCovered: Bool = false
  var contentWidth: CGFloat = ToastStackMetrics.maxWidth
  var onAction: () -> Void = {
  }

  var onDismiss: () -> Void = {
  }

  @Environment(\.colorScheme) private var scheme

  var body: some View {
    ToastCardLayout(isCovered: isCovered, contentWidth: contentWidth) {
      content
        .opacity(isCovered ? 0 : 1)
    }
    .clipShape(shape)
    .background(panel, in: shape)
    .overlay { shape.inset(by: 0.5).stroke(ink(0.1), lineWidth: 1) }
    .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.12), radius: 12, y: 4)
    .modifier(ToastBump(repeats: repeats))
    .contentShape(shape)
    .onTapGesture(perform: onDismiss)
    .allowsHitTesting(!isCovered)
    .accessibilityElement(children: toast.actionTitle == nil ? .combine : .contain)
    .accessibilityAddTraits(toast.actionTitle == nil ? .isStaticText : [])
  }

  private var content: some View {
    HStack(spacing: ToastStyle.iconSpacing) {
      glyph
      Text(toast.message)
        .font(.system(size: ToastStyle.fontSize, weight: .medium))
        .foregroundStyle(ink(ToastStyle.inkOpacity))
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
      if let actionTitle = toast.actionTitle {
        Button(action: onAction) {
          Text(actionTitle)
            .font(.system(size: ToastStyle.fontSize, weight: .semibold))
            .foregroundStyle(ink(ToastStyle.inkOpacity))
            .padding(.horizontal, ToastStyle.actionPadding)
            .frame(height: ToastStyle.actionHeight)
            .background(ink(0.08), in: RoundedRectangle(cornerRadius: ToastStyle.actionCornerRadius))
        }
        .buttonStyle(.plain)
        .padding(.leading, ToastStyle.actionSpacing)
      }
    }
    .padding(.horizontal, ToastStyle.horizontalPadding)
    .padding(.vertical, ToastStyle.verticalPadding)
    .frame(minHeight: ToastStyle.height)
  }

  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: ToastStyle.cornerRadius, style: .continuous)
  }

  @ViewBuilder
  private var glyph: some View {
    switch toast.kind {
    case .success:
      ToastSuccessGlyph()

    case .failure:
      Image(systemName: "exclamationmark.circle")
        .font(.system(size: ToastStyle.iconSize, weight: .medium))
        .foregroundStyle(ToastStyle.failure)

    case .info:
      EmptyView()
    }
  }

  private var panel: Color {
    scheme == .dark ? ToastStyle.darkPanel : .white
  }

  private func ink(_ opacity: Double) -> Color {
    (scheme == .dark ? Color.white : Color.black).opacity(opacity)
  }
}

struct ToastBump: ViewModifier {
  nonisolated static let scale: CGFloat = 1.02
  nonisolated static let duration: TimeInterval = 0.2

  let repeats: Int

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content.keyframeAnimator(initialValue: CGFloat(1), trigger: repeats) { content, scale in
      content.scaleEffect(reduceMotion ? 1 : scale)
    } keyframes: { _ in
      Self.keyframes()
    }
  }

  @KeyframesBuilder<CGFloat>
  nonisolated static func keyframes() -> some Keyframes<CGFloat> {
    CubicKeyframe(scale, duration: duration / 2)
    CubicKeyframe(1, duration: duration / 2)
  }
}

enum ToastStyle {
  static let height: CGFloat = 36
  static let cornerRadius: CGFloat = 10
  static let horizontalPadding: CGFloat = 14
  static let verticalPadding: CGFloat = 8
  static let iconSpacing: CGFloat = 6
  static let iconSize: CGFloat = 14
  static let fontSize: CGFloat = 12
  static let actionHeight: CGFloat = 22
  static let actionPadding: CGFloat = 8
  static let actionCornerRadius: CGFloat = 6
  static let actionSpacing: CGFloat = 4
  static let edgeInset: CGFloat = 4
  static let inkOpacity: Double = 0.85
  static let travel: CGFloat = 28
  static let appearScale: CGFloat = 0.94
  static let appearBlur: CGFloat = 5
  static let appearSpring: Animation = .spring(response: 0.32, dampingFraction: 0.48)
  static let appearFade: Animation = .easeOut(duration: 0.12)
  static let dismissScale: CGFloat = 0.96
  static let dismissBlur: CGFloat = 4
  static let dismissSpring: Animation = .spring(response: 0.25, dampingFraction: 0.6)
  static let dismissFade: Animation = .easeOut(duration: 0.14)
  static let restackSpring: Animation = .spring(response: 0.4, dampingFraction: 0.4)
  static let layerAnimation: Animation = .lensSnappy
  static let darkPanel: Color = .init(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1C / 255)
  static let failure: Color = .init(red: 0xCE / 255, green: 0x28 / 255, blue: 0x1F / 255)
}
