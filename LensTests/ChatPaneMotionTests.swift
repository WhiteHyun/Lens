import CustomDump
import SwiftUI
import Testing
@testable import Lens

@MainActor
struct ChatPaneMotionTests {
  private static let slots: ChatPaneSlots = .init(size: CGSize(width: 1200, height: 700), beside: true, extent: 456)
  private static let chatGrip: CGPoint = .init(x: 760, y: 20)
  private static let frame: TimeInterval = 1 / 120

  private final class Log {
    var orders: [Bool] = []
    var taps = 0
  }

  private func motion(swapped: Bool = false, slots: ChatPaneSlots = slots) -> (ChatPaneMotion, Log) {
    let motion = ChatPaneMotion(swapped: swapped, clock: ChatPaneClock(isManual: true))
    let log = Log()
    motion.slots = slots
    motion.ordered = { log.orders.append($0) }
    motion.feedback = { log.taps += 1 }
    return (motion, log)
  }

  private func place(of point: CGPoint, in pane: ChatPane, _ motion: ChatPaneMotion) -> CGPoint {
    let slot = motion.slots.rect(of: pane, swapped: motion.swapped)
    let seen = point.applying(motion.pose(of: pane).transform)
    return CGPoint(x: slot.minX + seen.x, y: slot.minY + seen.y)
  }

  private func expect(_ point: CGPoint, near other: CGPoint, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(hypot(point.x - other.x, point.y - other.y) < 0.01, "\(point), \(other)", sourceLocation: sourceLocation)
  }

  private func run(_ motion: ChatPaneMotion, for time: TimeInterval) {
    for _ in 0 ..< Int(time / Self.frame) {
      motion.advance(by: Self.frame)
    }
  }

  @Test
  func `a held pane gets smaller around the hand and stays under it`() {
    let (motion, _) = motion()
    motion.gripDragged(.chat, from: Self.chatGrip, to: CGPoint(x: 740, y: 60))
    #expect(motion.held == .chat)
    #expect(motion.front == .chat)
    let grabbed = CGPoint(x: 16, y: 20)
    expect(place(of: grabbed, in: .chat, motion), near: CGPoint(x: 740, y: 60))

    run(motion, for: 0.5)
    expect(place(of: grabbed, in: .chat, motion), near: CGPoint(x: 740, y: 60))
    #expect(abs(motion.chatPose.lift - 1) < 0.01)
    #expect(abs(motion.chatPose.angle) < 0.001)
    expectNoDifference(motion.workspacePose, .rest)
  }

  @Test
  func `the other pane makes way from where it is seen, once the held one's middle is past the window's`() {
    let (motion, log) = motion()
    motion.gripDragged(.chat, from: Self.chatGrip, to: CGPoint(x: 400, y: 20))
    #expect(!motion.swapped)

    motion.gripDragged(.chat, from: Self.chatGrip, to: CGPoint(x: 360, y: 20))
    #expect(motion.swapped)
    #expect(log.taps == 1)
    #expect(log.orders.isEmpty)
    expect(place(of: .zero, in: .workspace, motion), near: .zero)
    expect(place(of: CGPoint(x: 16, y: 20), in: .chat, motion), near: CGPoint(x: 360, y: 20))

    run(motion, for: 0.1)
    let onItsWay = place(of: .zero, in: .workspace, motion).x
    #expect(onItsWay > 10 && onItsWay < 456)
    run(motion, for: 0.6)
    expect(place(of: .zero, in: .workspace, motion), near: CGPoint(x: 466, y: 0))
    #expect(motion.held == .chat)
    #expect(motion.isUnderWay)
  }

  @Test
  func `close to the middle the panes don't go back and forth`() {
    let (motion, log) = motion()
    for place in [370.0, 380, 395, 380, 395] {
      motion.gripDragged(.chat, from: Self.chatGrip, to: CGPoint(x: place, y: 20))
    }
    #expect(log.taps == 1)
    motion.gripDragged(.chat, from: Self.chatGrip, to: CGPoint(x: 410, y: 20))
    #expect(!motion.swapped)
    #expect(log.taps == 2)
  }

  @Test
  func `a workspace much wider than the chat stays on its side until it is moved`() {
    let wide = ChatPaneSlots(size: CGSize(width: 1800, height: 900), beside: true, extent: 320)
    let (motion, log) = motion(swapped: true, slots: wide)
    let grip = CGPoint(x: wide.rect(of: .workspace, swapped: true).minX + 14, y: 14)
    motion.gripDragged(.workspace, from: grip, to: CGPoint(x: grip.x - 10, y: grip.y))
    run(motion, for: 0.5)
    motion.gripDragged(.workspace, from: grip, to: CGPoint(x: grip.x - 100, y: grip.y))
    #expect(motion.swapped)
    motion.gripDragged(.workspace, from: grip, to: CGPoint(x: grip.x - 200, y: grip.y))
    #expect(!motion.swapped)
    motion.gripReleased()
    #expect(log.orders == [false])
  }

  @Test
  func `chosen elsewhere during a drag, the order is what the hand leaves`() {
    let (motion, log) = motion()
    motion.gripDragged(.chat, from: Self.chatGrip, to: CGPoint(x: 740, y: 20))
    motion.orderChanged(to: true)
    motion.gripReleased()
    #expect(!motion.swapped)
    #expect(log.orders == [false])

    motion.orderChanged(to: true)
    #expect(motion.swapped)
  }

  @Test
  func `let go, the pane goes to its place, and the order is told once`() {
    let (motion, log) = motion()
    motion.gripDragged(.chat, from: Self.chatGrip, to: CGPoint(x: 300, y: 80))
    run(motion, for: 0.3)
    let last = place(of: CGPoint(x: 16, y: 20), in: .chat, motion)
    let drawn = motion.chatPose
    motion.gripReleased()
    expectNoDifference(motion.chatPose, drawn)
    expect(place(of: CGPoint(x: 16, y: 20), in: .chat, motion), near: last)
    #expect(log.orders == [true])

    run(motion, for: 1)
    expectNoDifference(motion.chatPose, .rest)
    expectNoDifference(motion.workspacePose, .rest)
    #expect(!motion.isUnderWay)
    #expect(log.orders == [true])
  }

  @Test
  func `taken back, or let go where it was, the panes keep their order`() {
    let (motion, log) = motion()
    motion.gripDragged(.chat, from: Self.chatGrip, to: CGPoint(x: 200, y: 20))
    #expect(motion.swapped)
    motion.dragTakenBack()
    #expect(!motion.swapped)
    #expect(motion.held == nil)

    motion.gripDragged(.workspace, from: CGPoint(x: 14, y: 14), to: CGPoint(x: 60, y: 40))
    #expect(motion.front == .workspace)
    motion.gripReleased()
    #expect(!motion.swapped)
    #expect(log.orders.isEmpty)
  }

  @Test
  func `either pane is dragged from either side, side by side and one above the other`() {
    let stacked = ChatPaneSlots(size: CGSize(width: 800, height: 700), beside: false, extent: 336)
    for slots in [Self.slots, stacked] {
      for swapped in [false, true] {
        for pane in [ChatPane.workspace, .chat] {
          let (motion, log) = motion(swapped: swapped, slots: slots)
          let slot = slots.rect(of: pane, swapped: swapped)
          let grip = CGPoint(x: slot.minX + 14, y: slot.minY + 14)
          motion.gripDragged(pane, from: grip, to: CGPoint(x: grip.x + 4, y: grip.y + 4))
          #expect(motion.swapped == swapped, "\(pane) of \(slots) is taken along at once")
          let isAtStart = slot.origin == .zero
          let far: CGFloat = isAtStart ? 500 : -400
          let end = slots.beside ? CGPoint(x: grip.x + far, y: grip.y) : CGPoint(x: grip.x, y: grip.y + far)
          motion.gripDragged(pane, from: grip, to: end)
          motion.gripReleased()
          #expect(log.orders == [!swapped])
        }
      }
    }
  }

  @Test
  func `taken again on its way, a pane goes on from where it is seen`() {
    let (motion, _) = motion()
    motion.gripDragged(.chat, from: Self.chatGrip, to: CGPoint(x: 300, y: 200))
    run(motion, for: 0.3)
    motion.gripReleased()
    run(motion, for: 0.08)
    let corners = [CGPoint.zero, CGPoint(x: 456, y: 700)]
    let seen = corners.map { place(of: $0, in: .chat, motion) }
    let hand = place(of: CGPoint(x: 16, y: 20), in: .chat, motion)
    motion.gripDragged(.chat, from: hand, to: hand)
    for (corner, last) in zip(corners, seen) {
      expect(place(of: corner, in: .chat, motion), near: last)
    }
  }

  @Test
  func `with Reduce Motion the panes only change places`() {
    let (motion, log) = motion()
    motion.reduceMotion = true
    motion.gripDragged(.chat, from: Self.chatGrip, to: CGPoint(x: 360, y: 20))
    #expect(motion.swapped)
    expectNoDifference(motion.chatPose, .rest)
    expectNoDifference(motion.workspacePose, .rest)
    #expect(!motion.isUnderWay)
    motion.gripReleased()
    #expect(log.orders == [true])
    motion.orderChanged(to: false)
    #expect(!motion.swapped)
    #expect(!motion.isUnderWay)
  }

  @Test
  func `without a screen a chosen order is there at once`() {
    let motion = ChatPaneMotion(swapped: false)
    motion.slots = Self.slots
    motion.orderChanged(to: true)
    #expect(motion.swapped)
    #expect(!motion.isUnderWay)
    expectNoDifference(motion.chatPose, .rest)
  }

  @Test
  func `chosen in the menu, the panes pass each other on the same way`() {
    let (motion, log) = motion()
    motion.orderChanged(to: true)
    expect(place(of: .zero, in: .chat, motion), near: CGPoint(x: 744, y: 0))
    expect(place(of: .zero, in: .workspace, motion), near: .zero)
    run(motion, for: 0.1)
    let last = place(of: .zero, in: .chat, motion)
    #expect(last.x > 10 && last.x < 734)
    motion.orderChanged(to: false)
    expect(place(of: .zero, in: .chat, motion), near: last)
    run(motion, for: 1)
    #expect(!motion.isUnderWay)
    #expect(log.orders.isEmpty)
    #expect(log.taps == 0)
  }

  @Test
  func `the chat closed under the hand leaves everything in its place`() {
    let (motion, log) = motion()
    motion.gripDragged(.chat, from: Self.chatGrip, to: CGPoint(x: 300, y: 20))
    motion.finish()
    #expect(!motion.swapped)
    #expect(motion.held == nil)
    expectNoDifference(motion.chatPose, .rest)
    motion.gripReleased()
    #expect(log.orders.isEmpty)
  }

  @Test
  func `a pane held at its corner lags behind the hand and swings back`() {
    let size = CGSize(width: 456, height: 700)
    var right = ChatPaneSwivel(size: size, anchor: CGPoint(x: 16, y: 20))
    var left = right
    var down = right
    for _ in 0 ..< 12 {
      right.advance(by: Self.frame, movedBy: CGVector(dx: 12, dy: 0))
      left.advance(by: Self.frame, movedBy: CGVector(dx: -12, dy: 0))
      down.advance(by: Self.frame, movedBy: CGVector(dx: 0, dy: 12))
    }
    #expect(right.angle > 0.01)
    #expect(abs(left.angle + right.angle) < 0.0001)
    #expect(down.angle < -0.01)

    for _ in 0 ..< 240 {
      right.advance(by: Self.frame, movedBy: .zero)
    }
    #expect(abs(right.angle) < 0.0001)
  }

  @Test
  func `however fast the hand, a pane turns by no more than its limit`() {
    var swivel = ChatPaneSwivel(size: CGSize(width: 456, height: 700), anchor: CGPoint(x: 16, y: 20))
    var most: CGFloat = 0
    for _ in 0 ..< 60 {
      swivel.advance(by: Self.frame, movedBy: CGVector(dx: 400, dy: 0))
      most = max(most, abs(swivel.angle))
    }
    #expect(most == ChatPaneSwivel.limit)
  }
}
