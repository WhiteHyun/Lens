import AppKit
import LensFoundation
import SwiftUI

extension View {
  public func lensTooltip(_ text: LocalizedStringResource, shortcut: String? = nil) -> some View {
    modifier(TooltipModifier(content: TooltipContent(text, shortcut: shortcut)))
  }

  public func lensTooltip(verbatim text: String, shortcut: String? = nil) -> some View {
    modifier(TooltipModifier(content: TooltipContent(text: text, shortcut: shortcut)))
  }
}

public struct TooltipContent: Equatable {
  private enum Source: Equatable {
    case verbatim(String)
    case catalog(LocalizedStringResource)
  }

  private let source: Source
  public var shortcut: String?

  public init(text: String, shortcut: String? = nil) {
    source = .verbatim(text)
    self.shortcut = shortcut
  }

  public init(_ text: LocalizedStringResource, shortcut: String? = nil) {
    source = .catalog(text)
    self.shortcut = shortcut
  }

  public var text: String {
    switch source {
    case let .verbatim(text): text
    case let .catalog(resource): catalogText(resource)
    }
  }

  var isEmpty: Bool {
    text.isEmpty
  }

  var accessibilityHint: Text {
    switch (source, shortcut) {
    case let (.catalog(resource), nil): Text(resource)
    case let (_, shortcut?): Text(verbatim: "\(text), \(shortcut)")
    case (.verbatim, nil): Text(verbatim: text)
    }
  }
}

private struct TooltipModifier: ViewModifier {
  let content: TooltipContent
  @State private var anchor: TooltipAnchor?

  func body(content view: Content) -> some View {
    view
      .background {
        if let anchor {
          TooltipAnchorReader(anchor: anchor)
            .onAppear { TooltipController.shared.pointerEntered(anchor, content: content) }
            .onChange(of: content) { _, new in TooltipController.shared.update(anchor, content: new) }
        }
      }
      .onHover { inside in
        if inside, !content.isEmpty {
          if anchor == nil {
            anchor = TooltipAnchor()
          }
        } else {
          leave()
        }
      }
      .onDisappear(perform: leave)
      .accessibilityHint(content.accessibilityHint)
  }

  private func leave() {
    guard let anchor else { return }
    TooltipController.shared.pointerExited(anchor)
    self.anchor = nil
  }
}

final class TooltipAnchor {
  weak var view: NSView?
  var rect: CGRect?

  var window: NSWindow? {
    view?.window
  }

  var screenFrame: CGRect? {
    guard let view, let window = view.window else { return nil }
    return window.convertToScreen(view.convert(rect ?? view.bounds, to: nil))
  }
}

public final class LensTooltipRegion {
  private let anchor: TooltipAnchor = .init()
  private var isInside = false

  public init() {
  }

  public func pointerEntered(_ content: TooltipContent, over rect: CGRect, of view: NSView) {
    guard !isInside || anchor.view !== view || anchor.rect != rect else { return }
    isInside = true
    anchor.view = view
    anchor.rect = rect
    TooltipController.shared.pointerEntered(anchor, content: content)
  }

  public func pointerExited() {
    isInside = false
    TooltipController.shared.pointerExited(anchor)
  }
}

private struct TooltipAnchorReader: NSViewRepresentable {
  let anchor: TooltipAnchor

  func makeNSView(context _: Context) -> NSView {
    let view = PassthroughView()
    anchor.view = view
    return view
  }

  func updateNSView(_ view: NSView, context _: Context) {
    anchor.view = view
  }

  private final class PassthroughView: NSView {
    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }
  }
}

@MainActor
final class TooltipController {
  static let shared: TooltipController = .init()

  private let timing: TooltipTiming = .init()
  private var lastDismissedAt: Date?
  private var pending: Task<Void, Never>?
  private weak var current: TooltipAnchor?
  private var window: NSPanel?
  private var eventMonitor: Any?

  var isShown: Bool {
    window?.isVisible == true
  }

  func pointerEntered(_ anchor: TooltipAnchor, content: TooltipContent) {
    pending?.cancel()
    let delay = isShown ? 0 : timing.delay(now: Date(), lastDismissedAt: lastDismissedAt)
    current = anchor
    watchForDismissal()
    pending = Task { [weak self, weak anchor] in
      if delay > 0 {
        try? await Task.sleep(for: .seconds(delay))
      }
      guard !Task.isCancelled, let self, let anchor, current === anchor else { return }
      show(content, at: anchor)
    }
  }

  func pointerExited(_ anchor: TooltipAnchor) {
    guard current === anchor else { return }
    dismiss()
  }

  func update(_ anchor: TooltipAnchor, content: TooltipContent) {
    guard current === anchor, isShown else { return }
    show(content, at: anchor)
  }

  private func show(_ content: TooltipContent, at anchor: TooltipAnchor) {
    guard
      let anchorFrame = anchor.screenFrame,
      let screen = anchor.window?.screen ?? NSScreen.main
    else { return }
    let panel = window ?? makeWindow()
    panel.appearance = anchor.window?.effectiveAppearance
    let measured = NSHostingController(rootView: TooltipView(content: content))
      .sizeThatFits(in: CGSize(width: TooltipView.maxWidth, height: .greatestFiniteMagnitude))
    let size = CGSize(width: measured.width.rounded(.up), height: measured.height.rounded(.up))
    panel.contentView = Self.contentView(for: content, size: size)
    var frame = TooltipPlacement.frame(size: size, anchor: anchorFrame, screen: screen.visibleFrame)
    frame.origin = CGPoint(x: frame.origin.x.rounded(), y: frame.origin.y.rounded())
    panel.setFrame(frame, display: true)
    if !panel.isVisible {
      panel.alphaValue = 0
      panel.orderFront(nil)
      NSAnimationContext.runAnimationGroup { context in
        context.duration = TooltipView.fadeDuration
        panel.animator().alphaValue = 1
      }
    }
  }

  private func dismiss() {
    pending?.cancel()
    pending = nil
    current = nil
    if let eventMonitor {
      NSEvent.removeMonitor(eventMonitor)
      self.eventMonitor = nil
    }
    guard let window, isShown else { return }
    window.orderOut(nil)
    window.contentView = nil
    lastDismissedAt = Date()
  }

  private func watchForDismissal() {
    guard eventMonitor == nil else { return }
    eventMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]
    ) { [weak self] event in
      let isPress = [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type)
      if let self, isPress || isShown {
        dismiss()
      }
      return event
    }
  }

  // AppKit: throws when a hosting view that sizes its window keeps asking for constraint passes.
  private static func contentView(for content: TooltipContent, size: CGSize) -> NSView {
    let host = NSHostingView(rootView: TooltipView(content: content).frame(width: size.width, height: size.height))
    host.sizingOptions = []
    host.frame = CGRect(origin: .zero, size: size)
    host.autoresizingMask = []
    let container = NSView(frame: CGRect(origin: .zero, size: size))
    container.addSubview(host)
    return container
  }

  private func makeWindow() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: true,
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.ignoresMouseEvents = true
    panel.level = .popUpMenu
    panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
    window = panel
    return panel
  }
}

struct TooltipView: View {
  static let fadeDuration: TimeInterval = 0.1
  static let maxWidth: CGFloat = 296
  static let cornerRadius: CGFloat = 6
  static let horizontalPadding: CGFloat = 8
  static let verticalPadding: CGFloat = 5
  static let shortcutSpacing: CGFloat = 6
  static let keyCornerRadius: CGFloat = 3
  static let keyHorizontalPadding: CGFloat = 4

  let content: TooltipContent
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    HStack(spacing: Self.shortcutSpacing) {
      Text(content.text)
        .font(.system(size: 12))
        .foregroundStyle(ink(0.85))
        .multilineTextAlignment(.leading)
      if let shortcut = content.shortcut {
        Text(shortcut)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(ink(0.6))
          .padding(.horizontal, Self.keyHorizontalPadding)
          .padding(.vertical, 1)
          .background(ink(0.08), in: RoundedRectangle(cornerRadius: Self.keyCornerRadius, style: .continuous))
          .fixedSize()
      }
    }
    .padding(.horizontal, Self.horizontalPadding)
    .padding(.vertical, Self.verticalPadding)
    .background(panel, in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        .inset(by: 0.5)
        .stroke(ink(0.1), lineWidth: 1)
    }
  }

  private var panel: Color {
    scheme == .dark ? Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1C / 255) : .white
  }

  private func ink(_ opacity: Double) -> Color {
    (scheme == .dark ? Color.white : Color.black).opacity(opacity)
  }
}
