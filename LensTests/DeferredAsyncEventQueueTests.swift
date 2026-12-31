import CustomDump
import Testing
@testable import Lens

@MainActor
struct DeferredAsyncEventQueueTests {
  @Test
  func `cold launch event waits for the acceptance handler`() async {
    let queue = DeferredAsyncEventQueue<Int>()
    var receivedEvents = [Int]()

    queue.enqueue(1)
    queue.installHandler { receivedEvents.append($0) }
    await queue.waitUntilIdle()

    expectNoDifference(receivedEvents, [1])
  }

  @Test
  func `running app events drain serially through the installed handler`() async {
    let queue = DeferredAsyncEventQueue<Int>()
    var receivedEvents = [Int]()
    queue.installHandler { receivedEvents.append($0) }

    queue.enqueue(1)
    queue.enqueue(2)
    queue.enqueue(3)
    await queue.waitUntilIdle()

    expectNoDifference(receivedEvents, [1, 2, 3])
  }
}
