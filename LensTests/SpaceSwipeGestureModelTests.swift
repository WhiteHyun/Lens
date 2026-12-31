import Foundation
import Testing
@testable import Lens

struct SpaceSwipeGestureModelTests {
  private typealias Model = SpaceSwipeGestureModel

  @Test
  func `engagement forwards accumulated travel once then raw deltas`() {
    var model = Model()
    #expect(model.handle(.init(phase: .began, deltaX: 0, deltaY: 0, timestamp: 1)) == nil)
    #expect(model.handle(.init(phase: .changed, deltaX: 4, deltaY: 1, timestamp: 1.01)) == nil)
    #expect(model.handle(.init(phase: .changed, deltaX: 8, deltaY: 1, timestamp: 1.02))
      == .tracking(deltaX: 12, time: 1.02, isBeginning: true))
    #expect(model.handle(.init(phase: .changed, deltaX: -3, deltaY: 10, timestamp: 1.03))
      == .tracking(deltaX: -3, time: 1.03, isBeginning: false))
    #expect(model.handle(.init(phase: .ended, deltaX: 0, deltaY: 0, timestamp: 1.04))
      == .finished(cancelled: false, time: 1.04))
  }

  @Test
  func `vertical movement and horizontal jitter never own the gesture`() {
    var model = Model()
    for direction in [1.0, -1.0, 1.0] {
      #expect(model.handle(.init(phase: .changed, deltaX: 4, deltaY: direction * 12)) == nil)
    }
    #expect(model.handle(.init(phase: .ended, deltaX: 0, deltaY: 0)) == nil)
  }

  @Test
  func `momentum cannot engage move or finish a gesture`() {
    var model = Model()
    #expect(model.handle(.init(phase: .changed, deltaX: 100, deltaY: 0, isMomentum: true)) == nil)
    #expect(model.handle(.init(phase: .changed, deltaX: 12, deltaY: 0))
      == .tracking(deltaX: 12, time: 0, isBeginning: true))
    #expect(model.handle(.init(phase: .ended, deltaX: 100, deltaY: 0, isMomentum: true)) == nil)
    #expect(model.interrupt(at: 2) == .finished(cancelled: true, time: 2))
  }

  @Test
  func `cancellation and interruption reset accumulation`() {
    var model = Model()
    _ = model.handle(.init(phase: .changed, deltaX: 20, deltaY: 0))
    #expect(model.handle(.init(phase: .cancelled, deltaX: 0, deltaY: 0))
      == .finished(cancelled: true, time: 0))
    #expect(model.handle(.init(phase: .changed, deltaX: 6, deltaY: 0)) == nil)
    #expect(model.interrupt() == nil)
    #expect(model.handle(.init(phase: .changed, deltaX: 6, deltaY: 0)) == nil)
  }

  @Test
  func `movement is not clipped before native resistance calculation`() {
    var model = Model()
    #expect(model.handle(.init(phase: .changed, deltaX: 10000, deltaY: 0), trackingWidth: 256)
      == .tracking(deltaX: 10000, time: 0, isBeginning: true))
  }

  @Test
  func `Lens manager and default boundaries remain explicit`() {
    #expect(Model.resolve(.previous, activeIndex: 0, spaceCount: 3) == .openManager)
    #expect(Model.resolve(.next, activeIndex: 2, spaceCount: 3) == .none)
    #expect(Model.resolve(.next, activeIndex: 1, spaceCount: 3) == .switchToIndex(2))
    #expect(Model.resolve(.previous, activeIndex: 1, spaceCount: 3) == .switchToIndex(0))
    #expect(Model.resolve(.previous, activeIndex: nil, spaceCount: 3) == .none)
  }
}
