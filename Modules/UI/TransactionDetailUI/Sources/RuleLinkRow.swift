import AppKit
import ButtonsUI
import Carbon.HIToolbox
import DesignTokens
import MotionUI
import Observation
import ProxyEngine
import SwiftUI
import TooltipUI

@Observable
public final class RuleLinkHighlight {
  public private(set) var id: RuleLink.ID?
  @ObservationIgnored private var restingPointer: CGPoint?

  public init() {
  }

  public func move(by step: Int, in openable: [RuleLink.ID], pointer: CGPoint) {
    guard !openable.isEmpty else { return }
    restingPointer = pointer
    guard let id, let index = openable.firstIndex(of: id) else {
      id = step < 0 ? openable.last : openable.first
      return
    }
    self.id = openable[min(max(index + step, 0), openable.count - 1)]
  }

  public func pointerMoved(over id: RuleLink.ID, at pointer: CGPoint) {
    guard pointer != restingPointer else { return }
    restingPointer = nil
    self.id = id
  }

  public func pointerLeft(_ id: RuleLink.ID) {
    if self.id == id {
      self.id = nil
    }
  }
}

public struct RuleLinkRow: View {
  let link: RuleLink
  let highlight: RuleLinkHighlight
  let detail: Text?
  let trailing: Text?
  let spoken: [String]
  let ruleSwitch: RuleLinks.Switch?
  let open: (UUID) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public static let bleed = AppLayout.Padding.sm

  public init(
    _ link: RuleLink,
    highlight: RuleLinkHighlight,
    detail: Text? = nil,
    trailing: Text? = nil,
    spoken: [String],
    ruleSwitch: RuleLinks.Switch? = nil,
    open: @escaping (UUID) -> Void,
  ) {
    self.link = link
    self.highlight = highlight
    self.detail = detail
    self.trailing = trailing
    self.spoken = spoken
    self.ruleSwitch = ruleSwitch
    self.open = open
  }

  public var body: some View {
    if link.opens {
      openableRow
        .background { wash }
        .onContinuousHover { pointerMoved($0) }
    } else {
      content
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: link.spokenLabel(spoken)))
        .accessibilityAddTraits(.isStaticText)
    }
  }

  @ViewBuilder
  private var openableRow: some View {
    if let ruleSwitch {
      HStack(spacing: AppLayout.Padding.sm) {
        openButton(names)
        toggle(ruleSwitch)
          .background { clickArea(opens: false) }
        chevron
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .padding(.horizontal, Self.bleed)
      .padding(.vertical, AppLayout.Padding.xs)
      .background { clickArea(opens: true) }
    } else {
      openButton(content)
    }
  }

  private func openButton(_ label: some View) -> some View {
    Button { rowTapped() } label: { label.contentShape(Rectangle()) }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(verbatim: link.spokenLabel(spoken)))
      .accessibilityHint("Opens the rule on the Rules page")
  }

  private func clickArea(opens: Bool) -> some View {
    Color.clear
      .contentShape(Rectangle())
      .onTapGesture {
        if opens {
          rowTapped()
        }
      }
      .accessibilityHidden(true)
  }

  private func toggle(_ ruleSwitch: RuleLinks.Switch) -> some View {
    Toggle("Enable \(link.title)", isOn: ruleSwitch.isOn)
      .toggleStyle(.lensSwitch)
      .controlSize(.small)
      .labelsHidden()
      .focusable(false)
      .disabled(ruleSwitch.blockedReason != nil)
      .lensTooltip(verbatim: ruleSwitch.blockedReason ?? "")
  }

  private var content: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      names
      chevron.opacity(link.opens ? 1 : 0)
    }
    .padding(.horizontal, Self.bleed)
    .padding(.vertical, AppLayout.Padding.xs)
  }

  private var names: some View {
    HStack(spacing: AppLayout.Padding.sm) {
      Image(systemName: link.kind.glyph)
        .font(.system(size: AppLayout.IconSize.sm))
        .foregroundStyle(link.kind.tint)
        .frame(width: 16)
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: AppLayout.Padding.sm) {
          Text(verbatim: link.title)
            .font(.appBody)
            .foregroundStyle(.primary)
            .lineLimit(1)
          if let note = link.note {
            Text(verbatim: note)
              .font(.appCaption)
              .foregroundStyle(.secondary)
              .fixedSize()
          }
        }
        detail
      }
      Spacer(minLength: AppLayout.Padding.sm)
      trailing
        .lineLimit(1)
        .fixedSize()
    }
  }

  private var chevron: some View {
    Image(systemName: "chevron.right")
      .font(.system(size: 9, weight: .semibold))
      .foregroundStyle(.tertiary)
  }

  private var wash: some View {
    RoundedRectangle(cornerRadius: AppLayout.CornerRadius.lg, style: .continuous)
      .fill(Color.lensFillHover)
      .opacity(highlight.id == link.id ? 1 : 0)
      .animation(.lensHover.unlessReduced(reduceMotion), value: highlight.id == link.id)
  }

  private func rowTapped() {
    SecondClickGuard.shared.start()
    open(link.ruleID)
  }

  private func pointerMoved(_ phase: HoverPhase) {
    switch phase {
    case .active:
      if highlight.id != link.id {
        highlight.pointerMoved(over: link.id, at: NSEvent.mouseLocation)
      }

    case .ended:
      highlight.pointerLeft(link.id)
    }
  }
}

extension View {
  public func ruleLinkKeys(
    _ links: [RuleLink],
    highlight: RuleLinkHighlight,
    onMove: @escaping (RuleLink.ID) -> Void = { _ in },
    pressSwitch: ((UUID) -> Void)? = nil,
    open: @escaping (UUID) -> Void,
  ) -> some View {
    background {
      RuleLinkKeys(
        links: links.filter(\.opens),
        highlight: highlight,
        onMove: onMove,
        pressSwitch: pressSwitch,
        open: open,
      )
    }
  }
}

private struct RuleLinkKeys: NSViewRepresentable {
  final class Listener: NSView {
    var list: RuleLinkKeys?
    private var monitor: Any?
    private var keyboardWatch: NSKeyValueObservation?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stop()
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        self?.takes(event) == true ? nil : event
      }
      DispatchQueue.main.async { [weak self] in self?.watchKeyboard() }
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    func stop() {
      if let monitor {
        NSEvent.removeMonitor(monitor)
      }
      monitor = nil
      keyboardWatch = nil
    }

    isolated deinit { stop() }

    private func watchKeyboard() {
      guard let page = window?.parent else { return }
      keyboardWatch = page.observe(\.firstResponder) { [weak self, weak holder = page.keyboardHolder] page, _ in
        MainActor.assumeIsolated {
          let current = page.keyboardHolder
          if current !== page, current !== holder {
            self?.leave()
          }
        }
      }
    }

    private func takes(_ event: NSEvent) -> Bool {
      guard
        let list, let window, let target = event.window, target === window || target === window.parent,
        event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
      else { return false }
      switch Int(event.keyCode) {
      case kVK_UpArrow: list.arrowPressed(-1)

      case kVK_DownArrow: list.arrowPressed(1)

      case kVK_Return, kVK_ANSI_KeypadEnter:
        if list.returnPressed() {
          keyboardWatch = nil
        }

      case kVK_Space:
        guard let pressSwitch = list.pressSwitch else { return false }
        if !event.isARepeat, let link = list.highlighted {
          pressSwitch(link.ruleID)
        }

      case kVK_Escape: leave()

      default: return false
      }
      return true
    }

    private func leave() {
      stop()
      DispatchQueue.main.async { [weak self] in self?.list?.dismiss() }
    }
  }

  let links: [RuleLink]
  let highlight: RuleLinkHighlight
  let onMove: (RuleLink.ID) -> Void
  let pressSwitch: ((UUID) -> Void)?
  let open: (UUID) -> Void
  @Environment(\.dismiss) private var dismiss

  func makeNSView(context _: Context) -> Listener {
    Listener()
  }

  func updateNSView(_ view: Listener, context _: Context) {
    view.list = self
  }

  static func dismantleNSView(_ view: Listener, coordinator _: ()) {
    view.stop()
    view.list = nil
  }

  private func arrowPressed(_ step: Int) {
    highlight.move(by: step, in: links.map(\.id), pointer: NSEvent.mouseLocation)
    if let id = highlight.id {
      onMove(id)
    }
  }

  private var highlighted: RuleLink? {
    links.first { $0.id == highlight.id }
  }

  private func returnPressed() -> Bool {
    guard let link = highlighted else { return false }
    open(link.ruleID)
    return true
  }
}

extension NSWindow {
  fileprivate var keyboardHolder: NSResponder? {
    guard let editor = firstResponder as? NSTextView, editor.isFieldEditor else { return firstResponder }
    return editor.delegate as? NSResponder ?? self
  }
}
