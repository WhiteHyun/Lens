import AppKit
import SwiftUI

@Observable
public final class BodyFinder {
  public static let shared: BodyFinder = .init()

  public private(set) var canFind = false
  public private(set) var canStep = false

  @ObservationIgnored private let bodies: NSHashTable<BodyFindView> = .weakObjects()

  public init() {
  }

  public func find() {
    let bodies = frontBodies
    if let index = BodyFindState.toSearch(among: bodies.map(\.state)) {
      bodies[index].controller?.showFindInterface()
    }
  }

  public func findNext() {
    step(.nextMatch)
  }

  public func findPrevious() {
    step(.previousMatch)
  }

  private func step(_ action: NSTextFinder.Action) {
    let bodies = frontBodies
    if let index = BodyFindState.toStep(among: bodies.map(\.state)) {
      bodies[index].controller?.step(action)
    }
  }

  func add(_ body: BodyFindView) {
    bodies.add(body)
  }

  func bodiesChanged() {
    let bodies = frontBodies
    if canFind != !bodies.isEmpty {
      canFind = !bodies.isEmpty
    }
    let canStep = bodies.contains(where: \.canStep)
    if canStep != self.canStep {
      self.canStep = canStep
    }
  }

  private var frontBodies: [BodyFindView] {
    bodies.allObjects.filter { $0.isReady && $0.window?.isKeyWindow == true }
  }
}

nonisolated struct BodyFindState: Equatable {
  enum Half { case request, response }

  let half: Half
  var hasKeyboard = false
  var isFindBarOpen = false
  var canStep = false

  static func toSearch(among bodies: [BodyFindState]) -> Int? {
    bodies.firstIndex(where: \.hasKeyboard)
      ?? bodies.firstIndex { $0.half == .response }
      ?? bodies.indices.first
  }

  static func toStep(among bodies: [BodyFindState]) -> Int? {
    let ready = bodies.indices.filter { bodies[$0].canStep }
    return ready.first { bodies[$0].hasKeyboard }
      ?? ready.first { bodies[$0].isFindBarOpen }
      ?? ready.first { bodies[$0].half == .response }
      ?? ready.first
  }
}

extension BodySubject.Part {
  nonisolated var half: BodyFindState.Half {
    switch self {
    case .request: .request
    case .response, .modified: .response
    }
  }
}

extension EnvironmentValues {
  @Entry var bodyFinder: BodyFinder?
}

struct BodyFindPlace: View {
  let half: BodyFindState.Half
  let hasText: Bool
  let controller: TextViewerFindController
  var navigator: BodyMatchNavigator?

  var body: some View {
    BodyFindStandIn(
      half: half,
      hasText: hasText,
      canStep: controller.hasSearched || (navigator?.count ?? 0) > 0,
      controller: controller,
    )
    .accessibilityHidden(true)
  }
}

private struct BodyFindStandIn: NSViewRepresentable {
  let half: BodyFindState.Half
  let hasText: Bool
  let canStep: Bool
  let controller: TextViewerFindController

  func makeNSView(context _: Context) -> BodyFindView {
    BodyFindView(half: half)
  }

  func updateNSView(_ view: BodyFindView, context: Context) {
    view.half = half
    view.controller = controller
    view.isReady = hasText && context.environment.isEnabled
    view.canStep = canStep
    let finder = context.environment.bodyFinder ?? .shared
    finder.add(view)
    view.finder = finder
    finder.bodiesChanged()
  }
}

final class BodyFindView: NSView {
  var half: BodyFindState.Half
  var isReady = false
  var canStep = false
  weak var controller: TextViewerFindController?
  weak var finder: BodyFinder?

  init(half: BodyFindState.Half) {
    self.half = half
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  var state: BodyFindState {
    BodyFindState(
      half: half,
      hasKeyboard: controller?.hasKeyboard == true,
      isFindBarOpen: controller?.isFindBarOpen == true,
      canStep: canStep,
    )
  }

  override func hitTest(_: NSPoint) -> NSView? {
    nil
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    let center = NotificationCenter.default
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      center.removeObserver(self, name: name, object: nil)
      if let window {
        center.addObserver(self, selector: #selector(frontWindowChanged), name: name, object: window)
      }
    }
    finder?.bodiesChanged()
  }

  @objc
  private func frontWindowChanged() {
    finder?.bodiesChanged()
  }
}
