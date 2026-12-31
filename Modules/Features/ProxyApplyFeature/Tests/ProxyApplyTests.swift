import ComposableArchitecture
import ProxyApplyFeature
import ProxyConfigClient
import Testing

@MainActor
struct ProxyApplyTests {
  @Test
  func `Apply shows why it failed`() async {
    let store = TestStore(initialState: ProxyApply.State()) { ProxyApply() } withDependencies: {
      $0.proxyConfig.apply = { "Port 8888 is already in use." }
    }

    await store.send(.buttonTapped(isProxyRunning: false)) { $0.isApplying = true }
    await store.receive(\.finished) {
      $0.isApplying = false
      $0.error = "Port 8888 is already in use."
    }
    await store.send(.errorDismissed) { $0.error = nil }
  }

  @Test
  func `what was pressed is what it says until it is done, and once is enough`() async {
    let applies = LockIsolated(0)
    let done = AsyncStream<Void>.makeStream()
    let store = TestStore(initialState: ProxyApply.State()) { ProxyApply() } withDependencies: {
      $0.proxyConfig.apply = {
        applies.withValue { $0 += 1 }
        for await _ in done.stream {
        }
        return nil
      }
    }

    await store.send(.buttonTapped(isProxyRunning: true)) {
      $0.isApplying = true
      $0.isRestart = true
    }
    await store.send(.buttonTapped(isProxyRunning: false))
    done.continuation.finish()
    await store.receive(\.finished) { $0.isApplying = false }
    #expect(applies.value == 1)
  }
}
