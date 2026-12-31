import ComposableArchitecture
import SwiftUI
import Testing
@testable import ButtonsUI

@MainActor
struct WorkFeedbackTests {
  private let clock: TestClock = .init()

  @Test
  func `short work goes straight to its checkmark, which leaves after 1,2 seconds`() async {
    let feedback = WorkFeedback(clock: clock)
    await feedback.run { true }
    #expect(feedback.phase == .done)

    await clock.advance(by: .milliseconds(1190))
    #expect(feedback.phase == .done)
    await clock.advance(by: .milliseconds(10))
    #expect(feedback.phase == .idle)
  }

  @Test
  func `work that takes longer than an instant is seen to go on until it is done`() async {
    let feedback = WorkFeedback(clock: clock)
    let work = Work()
    async let run: Void = feedback.run(work.wait)
    await work.begins()

    await clock.advance(by: .milliseconds(140))
    #expect(feedback.phase == .idle)
    await clock.advance(by: .milliseconds(10))
    #expect(feedback.phase == .working)

    work.end(true)
    await run
    #expect(feedback.phase == .done)
  }

  @Test
  func `work that came to nothing gets no checkmark`() async {
    let feedback = WorkFeedback(clock: clock)
    let work = Work()
    async let run: Void = feedback.run(work.wait)
    await work.begins()
    await clock.advance(by: WorkFeedback.patience)
    #expect(feedback.phase == .working)

    work.end(false)
    await run
    #expect(feedback.phase == .idle)
    await clock.run()
    #expect(feedback.phase == .idle)
  }

  @Test
  func `a second press while the work goes on starts nothing`() async {
    let feedback = WorkFeedback(clock: clock)
    let work = Work()
    async let run: Void = feedback.run(work.wait)
    await work.begins()

    var isStartedAgain = false
    await feedback.run {
      isStartedAgain = true
      return true
    }
    #expect(!isStartedAgain)
    #expect(feedback.phase == .idle)

    work.end(true)
    await run
    #expect(feedback.phase == .done)
  }

  @Test
  func `a press while the checkmark shows starts anew, and that one's time no longer counts`() async {
    let feedback = WorkFeedback(clock: clock)
    await feedback.run { true }
    await clock.advance(by: .milliseconds(1000))
    await feedback.run { true }
    #expect(feedback.phase == .done)

    await clock.advance(by: .milliseconds(1000))
    #expect(feedback.phase == .done)
    await clock.advance(by: .milliseconds(200))
    #expect(feedback.phase == .idle)
  }
}

@MainActor
struct WorkLabelTests {
  @Test(arguments: [LocalizedStringResource?.none, "Restarting…"])
  func `the button takes the same room whatever it shows`(working: LocalizedStringResource?) {
    let sizes = [WorkFeedback.Phase.idle, .working, .done].map { phase in
      NSHostingView(
        rootView: Button {
        } label: {
          WorkLabel("Apply & Restart Proxy", working: working, phase: phase)
        }
        .buttonStyle(.lensQuiet)
      ).fittingSize
    }
    #expect(sizes[0].width > 100)
    #expect(sizes == [sizes[0], sizes[0], sizes[0]])
  }
}

@MainActor
private final class Work {
  private let beginning: (stream: AsyncStream<Void>, continuation: AsyncStream<Void>.Continuation)
  private let result: (stream: AsyncStream<Bool>, continuation: AsyncStream<Bool>.Continuation)

  init() {
    beginning = AsyncStream.makeStream()
    result = AsyncStream.makeStream()
  }

  func wait() async -> Bool {
    beginning.continuation.finish()
    for await wentThrough in result.stream {
      return wentThrough
    }
    return false
  }

  func begins() async {
    for await _ in beginning.stream {
    }
  }

  func end(_ wentThrough: Bool) {
    result.continuation.yield(wentThrough)
  }
}
