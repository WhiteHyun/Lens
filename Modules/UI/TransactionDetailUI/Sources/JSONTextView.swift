import AppKit
import LensFoundation

final class JSONTextView: BaseBodyTextView {
  weak var coordinator: JSONBodyView.Coordinator?
  let branchPress: JSONBranchPressView = .init()

  override func selectionRange(
    forProposedRange proposed: NSRange,
    granularity: NSSelectionGranularity,
  ) -> NSRange {
    guard granularity == .selectByWord, let coordinator else {
      return super.selectionRange(forProposedRange: proposed, granularity: granularity)
    }
    func word(at index: Int) -> NSRange {
      coordinator.string(around: index) ?? super.selectionRange(
        forProposedRange: NSRange(location: index, length: 0),
        granularity: granularity,
      )
    }
    let first = word(at: proposed.location)
    return proposed.length > 1 ? NSUnionRange(first, word(at: NSMaxRange(proposed) - 1)) : first
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    let hit = super.hitTest(point)
    guard
      hit === self, let event = NSApp.currentEvent, event.type == .leftMouseDown, event.window === window,
      event.modifierFlags.isDisjoint(with: [.command, .control, .shift])
    else { return hit }
    if event.clickCount > 1 {
      return branchPress.hasOpened ? branchPress : hit
    }
    return coordinator?.foldedLine(at: convert(point, from: superview)) == nil ? hit : branchPress
  }

  override func findBarWillOpen() {
    coordinator?.unfoldAll()
  }

  override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
    let own = coordinator?.accessibilityActions(atCharacter: selectedRange().location) ?? []
    return own + (super.accessibilityCustomActions() ?? [])
  }
}

final class JSONBranchPressView: NSView {
  weak var textView: JSONTextView?
  private(set) var hasOpened = false
  private var press: NSEvent?

  override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
    true
  }

  override func mouseDown(with event: NSEvent) {
    press = event.clickCount == 1 ? event : nil
    hasOpened = event.clickCount > 1 && hasOpened
  }

  override func mouseDragged(with event: NSEvent) {
    guard let press else { return }
    let distance = hypot(
      event.locationInWindow.x - press.locationInWindow.x,
      event.locationInWindow.y - press.locationInWindow.y,
    )
    guard distance > 3 else { return }
    self.press = nil
    window?.sendEvent(press)
  }

  override func mouseUp(with event: NSEvent) {
    guard let press, let textView, let coordinator = textView.coordinator else { return }
    self.press = nil
    guard let line = coordinator.foldedLine(at: textView.convert(press.locationInWindow, from: nil)) else { return }
    hasOpened = true
    window?.makeFirstResponder(textView)
    coordinator.toggleFold(at: line, withSiblings: event.modifierFlags.contains(.option))
  }
}
