import AlertUI
import AppKit
import ButtonsUI
import ComposableArchitecture
import LensFoundation
import MotionUI
import ProxyControlClient
import SwiftUI
import TooltipUI

struct SendButton: View {
  let store: StoreOf<RequestEditor>
  let proxyStatus: ProxyStatus
  let canSend: Bool
  let send: () -> Void
  let cancel: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.isEnabled) private var isEnabled
  @State private var lateClick: LateClick = .init()

  var body: some View {
    let offersCancel = store.offersCancel
    Button {
      pressed(offeringCancel: offersCancel)
    } label: {
      label
    }
    .buttonStyle(.lensPrimary)
    .fixedSize()
    .disabled(!canSend && !offersCancel)
    .animation(offersCancel ? .lensHover.unlessReduced(reduceMotion) : nil, value: offersCancel)
    .lensTooltip(tooltip, shortcut: offersCancel ? "⌘." : problem == nil ? "⌘↩" : nil)
    .accessibilityLabel(Text(title))
    .accessibilityIdentifier("editRepeatSend")
    .allowsWindowActivationEvents(false)
    .background { sendShortcut }
    .background { CancelKey(isEnabled: isEnabled && store.canCancelSend, pressed: cancel) }
    .onChange(of: offersCancel) { offerChanged() }
  }

  private var label: some View {
    ZStack {
      if store.isSending {
        Text("Sending…").opacity(store.offersCancel ? 0 : 1)
        Text("Cancel").opacity(store.offersCancel ? 1 : 0)
      } else {
        Text(title)
      }
    }
  }

  private var title: LocalizedStringResource {
    if store.offersCancel {
      "Cancel"
    } else if store.isSending {
      "Sending…"
    } else if store.isStartingProxy || proxyStatus == .starting {
      "Starting…"
    } else if proxyStatus == .running {
      "Send"
    } else {
      "Start Proxy and Send"
    }
  }

  private var tooltip: LocalizedStringResource {
    if store.offersCancel {
      "Cancel"
    } else if let problem {
      switch problem {
      case .noAddress: "Enter an address, such as https://api.example.com"
      case let .variablesNotSet(names): "Not set: \(names.formatted(.list(type: .and)))"
      }
    } else if proxyStatus == .running {
      "Send"
    } else {
      "Start Lens’s proxy, then send"
    }
  }

  private var problem: RequestEditor.State.SendProblem? {
    store.isSending || store.isStartingProxy ? nil : store.state.sendProblem
  }

  private func pressed(offeringCancel: Bool) {
    if store.offersCancel {
      SecondClickGuard.shared.start()
      cancel()
    } else if offeringCancel || lateClick.takes(NSApp.currentEvent, at: ProcessInfo.processInfo.systemUptime) {
      SecondClickGuard.shared.start()
    } else {
      send()
    }
  }

  private func offerChanged() {
    guard !store.offersCancel, store.lastSend?.cancellation == nil else { return }
    lateClick.answerCame(at: ProcessInfo.processInfo.systemUptime)
  }

  private var sendShortcut: some View {
    Button("Send", action: sendShortcutPressed)
      .keyboardShortcut(.return, modifiers: .command)
      .buttonStyle(.plain)
      .disabled(!canSend)
      .focusable(false)
      .opacity(0)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }

  private func sendShortcutPressed() {
    if let window = NSApp.currentEvent?.window, LensDialogPresence.isPresenting(in: window) {
      return
    }
    send()
  }
}

struct LateClick {
  static let reach: TimeInterval = 0.5

  private var answeredAt: TimeInterval?

  mutating func answerCame(at time: TimeInterval) {
    answeredAt = time
  }

  mutating func takes(_ event: NSEvent?, at now: TimeInterval) -> Bool {
    guard let answeredAt, let event, event.type == .leftMouseUp else { return false }
    let time = event.timestamp < answeredAt ? now : event.timestamp
    guard time < answeredAt + Self.reach else { return false }
    self.answeredAt = nil
    return true
  }
}

private struct CancelKey: NSViewRepresentable {
  let isEnabled: Bool
  let pressed: () -> Void

  final class KeyView: NSView {
    var isEnabled = false
    var pressed: (() -> Void)?
    private var isHeld = false

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
      guard event.isCommandPeriod else { return super.performKeyEquivalent(with: event) }
      if event.isARepeat {
        return isHeld || (isEnabled && isInFront(for: event))
      }
      isHeld = false
      guard isEnabled, let pressed, isInFront(for: event) else { return false }
      isHeld = true
      pressed()
      return true
    }

    private func isInFront(for event: NSEvent) -> Bool {
      guard
        let window, event.window === window, window.attachedSheet == nil,
        !LensDialogPresence.isPresenting(in: window)
      else { return false }
      return (window.firstResponder as? any NSTextInputClient)?.hasMarkedText() != true
    }
  }

  func makeNSView(context _: Context) -> KeyView {
    KeyView()
  }

  func updateNSView(_ view: KeyView, context _: Context) {
    view.isEnabled = isEnabled
    view.pressed = pressed
  }
}
