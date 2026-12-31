import Foundation
import MotionUI
import Testing

struct AmbientMotionTests {
  private let start: Date = .init(timeIntervalSinceReferenceDate: 1000)

  @Test
  func `runs with the wall clock until it is stopped`() {
    let motion = AmbientMotion()

    #expect(motion.isRunning)
    #expect(motion.time(at: start) == 1000)
    #expect(motion.time(at: start + 5) == 1005)
  }

  @Test
  func `stands still while stopped`() {
    var motion = AmbientMotion()
    motion.setRunning(false, at: start)

    #expect(!motion.isRunning)
    #expect(motion.time(at: start + 1) == 1000)
    #expect(motion.time(at: start + 86400) == 1000)
  }

  @Test
  func `goes on from where it stood, each time`() {
    var motion = AmbientMotion()
    motion.setRunning(false, at: start)
    motion.setRunning(true, at: start + 60)
    #expect(motion.isRunning)
    #expect(motion.time(at: start + 60) == 1000)
    #expect(motion.time(at: start + 63) == 1003)

    motion.setRunning(false, at: start + 63)
    motion.setRunning(true, at: start + 100)
    #expect(motion.time(at: start + 101) == 1004)
  }

  @Test
  func `hearing the same thing twice changes nothing`() {
    var motion = AmbientMotion()
    motion.setRunning(true, at: start)
    #expect(motion == AmbientMotion())

    motion.setRunning(false, at: start)
    motion.setRunning(false, at: start + 30)
    motion.setRunning(true, at: start + 40)
    #expect(motion.time(at: start + 40) == 1000)
  }
}
