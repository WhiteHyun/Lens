import AlertUI
import AppKit
import ButtonsUI
import DesignTokens
import ProxyEngine
import SwiftUI
import TooltipUI
import WorkspaceChromeUI

public enum BreakpointQueueAnswer: Sendable {
  case drop
  case resume
  case resumeAll
  case resumeOriginal
}

struct BreakpointQueueActionBar: View {
  let interception: BreakpointInterception
  let editorStore: BreakpointQueueEditorStore
  let listedCount: Int
  let answer: (BreakpointQueueAnswer) -> Void

  @Environment(\.appearsActive) private var appearsActive
  @Environment(\.isEnabled) private var isEnabled
  @State private var heldKeys: EventModifiers = []
  @State private var presses: AnswerPresses = .init()
  @State private var current: CurrentAnswer = .init()

  var body: some View {
    current.give = answer
    let isEdited = editorStore.isEdited(interception)
    return HStack(spacing: AppLayout.Padding.sm) {
      Button("Drop", role: .destructive) { pressed(.drop) }
        .buttonStyle(.lensDanger)
        .lensTooltip("Close the connection, send nothing", shortcut: "⌫")
        .accessibilityIdentifier("dropInterception")

      Spacer()

      Button("Resume Original") { pressed(.resumeOriginal) }
        .buttonStyle(.lensQuiet)
        .keyboardShortcut(.return, modifiers: [.command, .option])
        .disabled(!isEdited)
        .lensTooltip("Resume without your edits", shortcut: "⌥⌘↩")
        .accessibilityIdentifier("resumeOriginalInterception")

      resumeButton(isEdited: isEdited)
    }
    .allowsWindowActivationEvents(false)
    .padding(.horizontal, AppLayout.Padding.md)
    .padding(.vertical, AppLayout.Padding.sm)
    .background { OptionReturnKey(isEnabled: isEnabled, pressed: optionReturnPressed) }
    .onModifierKeysChanged(mask: [.option, .command]) { _, held in heldKeys = held }
    .onChange(of: appearsActive) { heldKeys = [] }
  }

  private func resumeButton(isEdited: Bool) -> some View {
    let resumesAll = listedCount > 1 && heldKeys == .option
    return Button(resumesAll ? "Resume All (\(listedCount))" : "Resume") {
      pressed(resumesAll ? .resumeAll : .resume)
    }
    .buttonStyle(.lensPrimary)
    .keyboardShortcut(.defaultAction)
    .background { resumeFromAnywhere }
    .lensTooltip(
      verbatim: Self.resumeTooltip(isEdited: isEdited, listedCount: listedCount, resumesAll: resumesAll),
      shortcut: resumesAll ? "⌥↩" : "⌘↩",
    )
    .accessibilityIdentifier("resumeInterception")
    .accessibilityActions {
      if listedCount > 1 {
        Button("Resume All (\(listedCount))") { pressed(.resumeAll) }
      }
    }
  }

  static func resumeTooltip(isEdited: Bool, listedCount: Int, resumesAll: Bool) -> String {
    if resumesAll {
      return String(localized: "Resume everything listed, each with its own edits")
    }
    let resume = isEdited
      ? String(localized: "Resume with edited values")
      : String(localized: "Resume as it was held")
    guard listedCount > 1 else { return resume }
    return resume + "\n" + String(localized: "Hold ⌥ to resume all \(listedCount)")
  }

  private var resumeFromAnywhere: some View {
    Button("Resume") { pressed(.resume) }
      .keyboardShortcut(.return, modifiers: .command)
      .focusable(false)
      .opacity(0)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }

  private func optionReturnPressed() {
    pressed(listedCount > 1 ? .resumeAll : .resume)
  }

  private func pressed(_ answer: BreakpointQueueAnswer) {
    let window = NSApp.keyWindow
    if let window, LensDialogPresence.isPresenting(in: window) {
      return
    }
    let event = NSApp.currentEvent
    if let event, event.isReturn, event.window?.isWritingMessage == true {
      return
    }
    guard presses.isAnswer(event) else { return }
    let give = current.give
    guard let editor = window?.firstResponder as? NSTextView, editor.hasMarkedText() else {
      give(answer)
      return
    }
    editor.unmarkText()
    editor.inputContext?.discardMarkedText()
    Task { give(answer) }
  }
}

@MainActor
private final class CurrentAnswer {
  var give: (BreakpointQueueAnswer) -> Void = { _ in }
}

private struct OptionReturnKey: NSViewRepresentable {
  let isEnabled: Bool
  let pressed: () -> Void

  final class Listener: NSView {
    var isEnabled = false
    var pressed: (() -> Void)?
    private var monitor: Any?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stop()
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        self?.takes(event) == true ? nil : event
      }
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }

    func stop() {
      if let monitor {
        NSEvent.removeMonitor(monitor)
      }
      monitor = nil
    }

    isolated deinit { stop() }

    private func takes(_ event: NSEvent) -> Bool {
      guard
        isEnabled, let pressed, event.isOptionReturn,
        let window, event.window === window, window.attachedSheet == nil, !LensDialogPresence.isPresenting(in: window)
      else { return false }
      if let text = window.firstResponder as? NSTextView, text.isEditable, !text.isFieldEditor || window.isWritingMessage {
        return false
      }
      pressed()
      return true
    }
  }

  func makeNSView(context _: Context) -> Listener {
    Listener()
  }

  func updateNSView(_ view: Listener, context _: Context) {
    view.isEnabled = isEnabled
    view.pressed = pressed
  }

  static func dismantleNSView(_ view: Listener, coordinator _: ()) {
    view.stop()
  }
}

struct AnswerPresses {
  static let doubleClick: TimeInterval = 0.25

  private var answeredAt: TimeInterval?

  mutating func isAnswer(_ event: NSEvent?) -> Bool {
    guard let event else { return true }
    if event.isHeldKey {
      return false
    }
    if
      event.type == .leftMouseUp, let answeredAt,
      event.timestamp > answeredAt, event.timestamp - answeredAt < Self.doubleClick {
      return false
    }
    answeredAt = event.timestamp
    return true
  }
}

extension NSEvent {
  public var isHeldKey: Bool {
    type == .keyDown && isARepeat
  }

  var isReturn: Bool {
    type == .keyDown && ["\r", "\u{3}"].contains(charactersIgnoringModifiers)
  }

  fileprivate var isOptionReturn: Bool {
    isReturn && modifierFlags.intersection([.command, .control, .option, .shift]) == .option
  }
}

extension NSApplication {
  public var isWritingMessage: Bool {
    windows.contains { $0.isKeyWindow && $0.isWritingMessage }
  }
}

extension NSWindow {
  fileprivate var isWritingMessage: Bool {
    if firstResponder is MessageStandInView {
      return true
    }
    guard let editor = firstResponder as? NSTextView, editor.isFieldEditor else { return false }
    return (editor.delegate as? NSTextField)?.cell?.wraps == true
  }
}
