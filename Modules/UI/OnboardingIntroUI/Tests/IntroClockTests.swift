import Testing
@testable import OnboardingIntroUI

struct IntroClockTests {
  private let start: ContinuousClock.Instant = .now

  @Test
  func `time passes from the first start`() {
    var clock = IntroClock()
    #expect(!clock.hasStarted)
    #expect(clock.elapsed(at: start) == 0)

    clock.start(at: start)
    clock.start(at: start + .seconds(3))
    #expect(clock.hasStarted)
    #expect(clock.elapsed(at: start + .seconds(5)) == 5)
  }

  @Test
  func `a rest takes no time`() {
    var clock = IntroClock()
    clock.start(at: start)
    clock.setResting(true, at: start + .seconds(10))
    clock.setResting(true, at: start + .seconds(20))
    #expect(clock.isResting)
    #expect(clock.elapsed(at: start + .seconds(3600)) == 10)

    clock.setResting(false, at: start + .seconds(3600))
    #expect(!clock.isResting)
    #expect(clock.elapsed(at: start + .seconds(3602)) == 12)
  }
}
