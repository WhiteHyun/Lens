import AppKit
import DesignTokens
import MotionUI
import SwiftUI

public struct SettingsDisclosure<Content: View>: View {
  private let title: LocalizedStringResource
  @Binding private var isExpanded: Bool
  private let content: Content
  @State private var scroller: OpeningScroller = .init()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(
    _ title: LocalizedStringResource,
    isExpanded: Binding<Bool>,
    @ViewBuilder content: () -> Content,
  ) {
    self.title = title
    _isExpanded = isExpanded
    self.content = content()
  }

  public var body: some View {
    DisclosureGroup(isExpanded: $isExpanded[toggledIn: scroller]) {
      content
    } label: {
      Text(title)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { titleTapped() }
    }
    .background { OpeningPart(scroller: scroller) }
  }

  private func titleTapped() {
    withAnimation(.default.unlessReduced(reduceMotion)) {
      $isExpanded[toggledIn: scroller].wrappedValue.toggle()
    }
  }
}

extension Bool {
  fileprivate subscript(toggledIn scroller: OpeningScroller) -> Bool {
    get { self }
    set {
      self = newValue
      scroller.toggled(opens: newValue)
    }
  }
}

private struct OpeningPart: NSViewRepresentable {
  let scroller: OpeningScroller

  func makeNSView(context _: Context) -> NSView {
    let view = NSView()
    scroller.part = view
    return view
  }

  func updateNSView(_: NSView, context _: Context) {
  }
}

// SwiftUI: scrolling stops at the height the page has when it starts.
private final class OpeningScroller: NSObject {
  private static let settlingTime: TimeInterval = 1

  weak var part: NSView?
  private var start: CGFloat = 0
  private var end: TimeInterval = 0

  func toggled(opens: Bool) {
    stop()
    guard opens, let part, let scrollView = part.enclosingScrollView, let page = scrollView.documentView else { return }
    start = scrollView.contentView.bounds.minY
    end = ProcessInfo.processInfo.systemUptime + Self.settlingTime
    for view in [page, part] {
      view.postsFrameChangedNotifications = true
      observe(NSView.frameDidChangeNotification, of: view, #selector(partGrew))
    }
    observe(NSScrollView.willStartLiveScrollNotification, of: scrollView, #selector(stop))
    observe(NSScrollView.didLiveScrollNotification, of: scrollView, #selector(stop))
  }

  private func observe(_ name: Notification.Name, of object: NSView, _ selector: Selector) {
    NotificationCenter.default.addObserver(self, selector: selector, name: name, object: object)
  }

  @objc
  private func partGrew() {
    guard
      ProcessInfo.processInfo.systemUptime < end,
      let part, let scrollView = part.enclosingScrollView, let page = scrollView.documentView
    else {
      stop()
      return
    }
    let clip = scrollView.contentView
    let insets = scrollView.contentInsets
    let frame = part.convert(part.bounds, to: page)
    let margin = AppLayout.Padding.sm
    let goal = min(
      max(start, frame.maxY + margin + insets.bottom - clip.bounds.height),
      frame.minY - margin - insets.top,
      page.frame.height + insets.bottom - clip.bounds.height,
    )
    guard goal > clip.bounds.minY else { return }
    clip.scroll(to: NSPoint(x: clip.bounds.minX, y: goal))
    scrollView.reflectScrolledClipView(clip)
  }

  @objc
  private func stop() {
    NotificationCenter.default.removeObserver(self)
  }
}
