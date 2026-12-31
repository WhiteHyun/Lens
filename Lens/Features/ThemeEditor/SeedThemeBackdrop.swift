import AppKit
import SwiftUI

struct SeedThemeBackdrop: NSViewRepresentable {
  let isDark: Bool

  func makeNSView(context _: Context) -> SeedThemeBackdropView {
    let view = SeedThemeBackdropView()
    view.update(isDark: isDark)
    return view
  }

  func updateNSView(_ view: SeedThemeBackdropView, context _: Context) {
    view.update(isDark: isDark)
  }
}

final class SeedThemeBackdropView: NSView {
  private let effect: NSVisualEffectView = .init()
  private var targetIsDark: Bool?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    effect.material = .themeLight
    effect.blendingMode = .behindWindow
    effect.state = .followsWindowActiveState
    effect.isEmphasized = true
    effect.autoresizingMask = [.width, .height]
    addSubview(effect)
  }

  required init?(coder _: NSCoder) {
    nil
  }

  override var isOpaque: Bool {
    false
  }

  override func hitTest(_: NSPoint) -> NSView? {
    nil
  }

  func update(isDark: Bool) {
    guard targetIsDark != isDark else { return }
    targetIsDark = isDark
    effect.material = isDark ? .themeDark : .themeLight
  }

  override func layout() {
    super.layout()
    effect.frame = bounds
  }
}

extension NSVisualEffectView.Material {
  fileprivate static var themeLight: Self {
    Self(rawValue: 1) ?? .underWindowBackground
  }

  fileprivate static var themeDark: Self {
    Self(rawValue: 2) ?? .underWindowBackground
  }
}
