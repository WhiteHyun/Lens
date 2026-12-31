import AppKit

@MainActor
enum AccessibilityTree {
  static func elements(_ role: NSAccessibility.Role?, in view: NSView) -> [AnyObject] {
    var found = [AnyObject]()
    func visit(_ element: AnyObject) {
      if role == nil || element.accessibilityRole?() == role {
        found.append(element)
      }
      for child in (element.accessibilityChildren?() ?? nil) ?? [] {
        visit(child as AnyObject)
      }
    }
    announceAssistiveClient(to: view)
    visit(view)
    return found
  }

  static func labels(_ role: NSAccessibility.Role, in view: NSView) -> [String] {
    elements(role, in: view).compactMap { element in
      (element.accessibilityLabel?() ?? nil) ?? (element as? NSObject)?.value(forKey: "accessibilityValue") as? String
    }
  }

  private static func announceAssistiveClient(to view: NSView) {
    let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = NSApplication.shared.perform(setValue, with: true, with: "AXEnhancedUserInterface")
    settle(view)
  }

  static func settle(_ view: NSView) {
    view.layoutSubtreeIfNeeded()
    for _ in 0 ..< 10 {
      RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
  }
}
