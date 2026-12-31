import AppKit
import DesignTokens
import DockUI
import SwiftUI

nonisolated enum ChatPane {
  case workspace
  case chat

  var other: Self {
    self == .chat ? .workspace : .chat
  }
}

nonisolated struct ChatPaneSlots: Equatable {
  var size: CGSize = .zero
  var beside = true
  var extent: CGFloat = 0

  func edge(swapped: Bool) -> CGRectEdge {
    if beside {
      swapped ? .minXEdge : .maxXEdge
    } else {
      swapped ? .minYEdge : .maxYEdge
    }
  }

  func rects(in bounds: CGRect, swapped: Bool) -> (workspace: CGRect, grip: CGRect, chat: CGRect) {
    let edge = edge(swapped: swapped)
    let (chat, rest) = bounds.divided(atDistance: extent, from: edge)
    let (grip, workspace) = rest.divided(atDistance: MainWindow.panelGap, from: edge)
    return (workspace, grip, chat)
  }

  func rect(of pane: ChatPane, swapped: Bool) -> CGRect {
    let rects = rects(in: CGRect(origin: .zero, size: size), swapped: swapped)
    return pane == .chat ? rects.chat : rects.workspace
  }

  func distancePastMiddle(_ point: CGPoint) -> CGFloat {
    beside ? point.x - size.width / 2 : point.y - size.height / 2
  }

  static func isSwapped(whenAtEnd pane: ChatPane) -> Bool {
    pane == .workspace
  }
}

nonisolated struct ChatPanePose: Equatable {
  static let rest: Self = .init()

  var anchor: CGPoint = .zero
  var offset: CGVector = .zero
  var lift: CGFloat = 0
  var angle: CGFloat = 0

  var transform: CGAffineTransform {
    let scale = 1 - (1 - ChatPaneMotion.heldScale) * lift
    return CGAffineTransform(translationX: -anchor.x, y: -anchor.y)
      .concatenating(CGAffineTransform(scaleX: scale, y: scale))
      .concatenating(CGAffineTransform(rotationAngle: angle))
      .concatenating(CGAffineTransform(translationX: anchor.x + offset.dx, y: anchor.y + offset.dy))
  }

  mutating func grab(at place: CGPoint) {
    anchor = place.applying(transform.inverted())
    follow(place)
  }

  mutating func follow(_ place: CGPoint) {
    offset = CGVector(dx: place.x - anchor.x, dy: place.y - anchor.y)
  }
}

nonisolated struct ChatPaneSwivel {
  static let limit: CGFloat = 0.12
  private static let stiffness: CGFloat = 160
  private static let damping: CGFloat = 16
  private static let step: TimeInterval = 1 / 120
  private static let smoothing: TimeInterval = 0.04

  private let arm: CGVector
  private let inertia: CGFloat
  private(set) var angle: CGFloat
  private var speed: CGFloat = 0
  private var hand: CGVector = .zero

  init(size: CGSize, anchor: CGPoint, angle: CGFloat = 0) {
    arm = CGVector(dx: size.width / 2 - anchor.x, dy: size.height / 2 - anchor.y)
    inertia = max((size.width * size.width + size.height * size.height) / 12 + arm.dx * arm.dx + arm.dy * arm.dy, 1)
    self.angle = angle
  }

  mutating func advance(by time: TimeInterval, movedBy distance: CGVector) {
    guard time > 0 else { return }
    let share = 1 - exp(-time / Self.smoothing)
    let change = CGVector(
      dx: (distance.dx / time - hand.dx) * share,
      dy: (distance.dy / time - hand.dy) * share,
    )
    hand = CGVector(dx: hand.dx + change.dx, dy: hand.dy + change.dy)
    speed += 0.7 * turn(change)
    let push = 2.5 * turn(hand)
    var left = time
    while left > 0 {
      let step = min(left, Self.step)
      speed += (push - Self.stiffness * angle - Self.damping * speed) * step
      angle += speed * step
      if abs(angle) >= Self.limit {
        angle = min(max(angle, -Self.limit), Self.limit)
        speed = 0
      }
      left -= step
    }
  }

  private func turn(_ movement: CGVector) -> CGFloat {
    (arm.dy * movement.dx - arm.dx * movement.dy) / inertia
  }
}

@MainActor
@Observable
final class ChatPaneMotion {
  nonisolated static let heldScale: CGFloat = 0.65
  private static let liftSpring: Spring = .init(response: 0.18, dampingRatio: 1)
  private static let settleSpring: Spring = .init(response: 0.32, dampingRatio: 1)
  private static let longestFrame: TimeInterval = 1 / 30
  private static let slack: CGFloat = 12

  private(set) var swapped: Bool
  private(set) var held: ChatPane?
  private(set) var front: ChatPane = .chat
  private(set) var isUnderWay = false
  private(set) var workspacePose: ChatPanePose = .rest
  private(set) var chatPose: ChatPanePose = .rest

  @ObservationIgnored var slots: ChatPaneSlots = .init()
  @ObservationIgnored var reduceMotion = false
  @ObservationIgnored var ordered: (Bool) -> Void = { _ in }
  @ObservationIgnored var feedback: () -> Void = {
    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
  }

  @ObservationIgnored let clock: ChatPaneClock

  @ObservationIgnored private var hand: Hand?
  @ObservationIgnored private var speeds: [ChatPane: Speed] = [:]

  private struct Hand {
    var place: CGPoint
    var drawn: CGPoint
    var swivel: ChatPaneSwivel
    var wasSwapped: Bool
    let middle: CGVector
  }

  private struct Speed {
    var offset: CGVector = .zero
    var lift: CGFloat = 0
    var angle: CGFloat = 0
  }

  init(swapped: Bool, clock: ChatPaneClock = ChatPaneClock()) {
    self.swapped = swapped
    self.clock = clock
    clock.ticked = { [weak self] in self?.advance(by: $0) }
  }

  func pose(of pane: ChatPane) -> ChatPanePose {
    pane == .chat ? chatPose : workspacePose
  }

  func gripDragged(_ pane: ChatPane, from start: CGPoint, to place: CGPoint) {
    if held == nil {
      take(pane, at: start)
    }
    guard held == pane, hand != nil else { return }
    hand?.place = place
    follow()
    orderPanes()
  }

  func gripReleased() {
    guard held != nil, let hand else { return }
    held = nil
    self.hand = nil
    if swapped != hand.wasSwapped {
      ordered(swapped)
    }
    settle()
  }

  func dragTakenBack() {
    guard held != nil, let hand else { return }
    if swapped != hand.wasSwapped {
      reorder(to: hand.wasSwapped)
    }
    held = nil
    self.hand = nil
    settle()
  }

  private func take(_ pane: ChatPane, at place: CGPoint) {
    let rect = slots.rect(of: pane, swapped: swapped)
    let local = CGPoint(x: place.x - rect.minX, y: place.y - rect.minY)
    var pose = pose(of: pane)
    if reduceMotion {
      pose.anchor = local
    } else {
      pose.grab(at: local)
      set(pose, for: pane)
      isUnderWay = true
    }
    held = pane
    front = pane
    speeds[pane] = Speed()
    hand = Hand(
      place: place,
      drawn: place,
      swivel: ChatPaneSwivel(size: rect.size, anchor: pose.anchor, angle: pose.angle),
      wasSwapped: swapped,
      middle: CGVector(dx: rect.width / 2 - pose.anchor.x, dy: rect.height / 2 - pose.anchor.y),
    )
    run()
  }

  private func follow() {
    guard let held, let hand, !reduceMotion else { return }
    let rect = slots.rect(of: held, swapped: swapped)
    var pose = pose(of: held)
    pose.follow(CGPoint(x: hand.place.x - rect.minX, y: hand.place.y - rect.minY))
    set(pose, for: held)
  }

  private func orderPanes() {
    guard let held, let hand else { return }
    let past = slots.distancePastMiddle(CGPoint(x: hand.place.x + hand.middle.dx, y: hand.place.y + hand.middle.dy))
    guard abs(past) > Self.slack else { return }
    let isAtEnd = past > 0
    let next = ChatPaneSlots.isSwapped(whenAtEnd: isAtEnd ? held : held.other)
    guard next != swapped else { return }
    reorder(to: next)
    follow()
    feedback()
  }

  func orderChanged(to swapped: Bool, isPresented: Bool = true) {
    hand?.wasSwapped = swapped
    guard held == nil, swapped != self.swapped else { return }
    guard isPresented else {
      self.swapped = swapped
      return
    }
    if !isUnderWay {
      front = .chat
    }
    reorder(to: swapped)
    settle()
  }

  func finish() {
    clock.stop()
    if let hand {
      swapped = hand.wasSwapped
    }
    held = nil
    hand = nil
    front = .chat
    rest()
  }

  private func reorder(to swapped: Bool) {
    let last = self.swapped
    self.swapped = swapped
    guard !reduceMotion else { return }
    for pane in [ChatPane.workspace, .chat] {
      let old = slots.rect(of: pane, swapped: last)
      let new = slots.rect(of: pane, swapped: swapped)
      var pose = pose(of: pane)
      pose.offset.dx += old.minX - new.minX
      pose.offset.dy += old.minY - new.minY
      set(pose, for: pane)
    }
    isUnderWay = true
    run()
  }

  private func settle() {
    if reduceMotion {
      rest()
    } else {
      run()
    }
  }

  private func run() {
    guard isUnderWay, !clock.start(), held == nil else { return }
    rest()
  }

  private func rest() {
    speeds = [:]
    set(.rest, for: .workspace)
    set(.rest, for: .chat)
    if isUnderWay {
      isUnderWay = false
    }
  }

  func advance(by time: TimeInterval) {
    let time = min(time, Self.longestFrame)
    advanceHeld(by: time)
    for pane in [ChatPane.workspace, .chat] where pane != held {
      advance(pane, by: time)
    }
    if held == nil, isAtRest(.workspace), isAtRest(.chat) {
      clock.stop()
      rest()
    }
  }

  private func advanceHeld(by time: TimeInterval) {
    guard let held, var hand else { return }
    hand.swivel.advance(
      by: time,
      movedBy: CGVector(dx: hand.place.x - hand.drawn.x, dy: hand.place.y - hand.drawn.y),
    )
    hand.drawn = hand.place
    self.hand = hand
    var pose = pose(of: held)
    var speed = speeds[held] ?? Speed()
    Self.liftSpring.update(value: &pose.lift, velocity: &speed.lift, target: 1, deltaTime: time)
    pose.angle = hand.swivel.angle
    speeds[held] = speed
    set(pose, for: held)
  }

  private func advance(_ pane: ChatPane, by time: TimeInterval) {
    var pose = pose(of: pane)
    var speed = speeds[pane] ?? Speed()
    let spring = Self.settleSpring
    spring.update(value: &pose.offset.dx, velocity: &speed.offset.dx, target: 0, deltaTime: time)
    spring.update(value: &pose.offset.dy, velocity: &speed.offset.dy, target: 0, deltaTime: time)
    spring.update(value: &pose.lift, velocity: &speed.lift, target: 0, deltaTime: time)
    spring.update(value: &pose.angle, velocity: &speed.angle, target: 0, deltaTime: time)
    speeds[pane] = speed
    set(pose, for: pane)
  }

  private func isAtRest(_ pane: ChatPane) -> Bool {
    let pose = pose(of: pane)
    let speed = speeds[pane] ?? Speed()
    return hypot(pose.offset.dx, pose.offset.dy) < 0.5 && hypot(speed.offset.dx, speed.offset.dy) < 10
      && abs(pose.lift) < 0.001 && abs(pose.angle) < 0.0005
  }

  private func set(_ pose: ChatPanePose, for pane: ChatPane) {
    guard pose != self.pose(of: pane) else { return }
    if pane == .chat {
      chatPose = pose
    } else {
      workspacePose = pose
    }
  }
}

@MainActor
final class ChatPaneClock: NSObject {
  weak var view: NSView?
  var ticked: (TimeInterval) -> Void = { _ in }

  private let isManual: Bool
  private var link: CADisplayLink?
  private var last: TimeInterval?

  init(isManual: Bool = false) {
    self.isManual = isManual
  }

  func start() -> Bool {
    if isManual || link != nil {
      return true
    }
    guard let view, view.window?.screen != nil else { return false }
    let link = view.displayLink(target: self, selector: #selector(frameDrawn))
    link.add(to: .main, forMode: .common)
    self.link = link
    return true
  }

  func stop() {
    link?.invalidate()
    link = nil
    last = nil
  }

  func place(ofWindowPoint point: CGPoint) -> CGPoint? {
    view?.convert(point, from: nil)
  }

  @objc
  private func frameDrawn(_ link: CADisplayLink) {
    let time = link.targetTimestamp
    let passed = last.map { time - $0 } ?? link.duration
    last = time
    ticked(passed)
  }
}

struct ChatPaneClockView: NSViewRepresentable {
  let clock: ChatPaneClock

  func makeNSView(context _: Context) -> PlaceView {
    PlaceView()
  }

  func updateNSView(_ view: PlaceView, context _: Context) {
    clock.view = view
  }

  final class PlaceView: NSView {
    override var isFlipped: Bool {
      true
    }

    override func hitTest(_: NSPoint) -> NSView? {
      nil
    }
  }
}

struct ChatPaneHold {
  let pane: ChatPane
  let motion: ChatPaneMotion

  func gripMoved(_ event: PointerGripView.Event, clicked: () -> Void) {
    switch event {
    case let .dragged(start, place):
      guard let start = motion.clock.place(ofWindowPoint: start), let place = motion.clock.place(ofWindowPoint: place)
      else { return }
      motion.gripDragged(pane, from: start, to: place)

    case .letGo: motion.gripReleased()

    case .takenBack: motion.dragTakenBack()

    case .clicked: clicked()
    }
  }
}

extension EnvironmentValues {
  @Entry var chatPaneHold: ChatPaneHold?
}

struct ChatPanePosed: ViewModifier {
  let pane: ChatPane
  let motion: ChatPaneMotion

  func body(content: Content) -> some View {
    let pose = motion.pose(of: pane)
    content
      .background {
        RoundedRectangle(cornerRadius: MainWindow.panelRadius, style: .continuous)
          .fill(Color.lensBackgroundDefault)
          .shadow(color: .black.opacity(0.22), radius: 28, y: 14)
          .opacity(min(max(pose.lift, 0), 1))
      }
      .transformEffect(pose.transform)
  }
}

struct ChatPaneGripArea: NSViewRepresentable {
  let hold: ChatPaneHold
  let clicked: () -> Void

  func makeNSView(context _: Context) -> PointerGripView {
    PointerGripView()
  }

  func updateNSView(_ view: PointerGripView, context _: Context) {
    view.happened = { hold.gripMoved($0, clicked: clicked) }
  }

  static func dismantleNSView(_ view: PointerGripView, coordinator _: ()) {
    view.happened(.takenBack)
    view.forget()
  }
}
