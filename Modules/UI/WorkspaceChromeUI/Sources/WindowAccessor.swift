import AppKit
import SwiftUI

public struct WindowAccessor: NSViewRepresentable {
  var onWindow: @MainActor (NSWindow) -> Void

  public init(onWindow: @escaping @MainActor (NSWindow) -> Void) {
    self.onWindow = onWindow
  }

  public func makeNSView(context _: Context) -> AccessorView {
    let view = AccessorView()
    view.onWindow = onWindow
    return view
  }

  public func updateNSView(_: AccessorView, context _: Context) {
  }

  public final class AccessorView: NSView {
    var onWindow: (@MainActor (NSWindow) -> Void)?

    public override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let window else { return }
      onWindow?(window)
    }
  }
}
