import Testing
@testable import Lens

struct HelperToolServiceTests {
  @Test
  func `network services parser preserves disabled service names`() {
    let services = [
      "Wi-Fi",
      "*USB Ethernet",
      "* Thunderbolt Bridge",
      "",
    ]

    #expect(XPCSystemProxyClient.normalizeNetworkServices(services) == [
      "Wi-Fi",
      "USB Ethernet",
      "Thunderbolt Bridge",
    ])
  }

  @Test
  func `rejected stale watcher start does not restore dead ownership`() {
    let coordinator = SystemProxyOperationCoordinator()

    coordinator.claim("old")
    #expect(coordinator.watcherStarted(token: "old"))

    coordinator.claim("stale")
    coordinator.claim("current")
    #expect(!coordinator.watcherStarted(token: "stale"))

    coordinator.finish("current")
    #expect(coordinator.allowsTokenlessOperation)
    #expect(!coordinator.isActiveWatcher(token: "old"))
  }
}

@MainActor
final class HelperPreparationGate {
  private var continuation: CheckedContinuation<Void, Never>?
  private(set) var calls = 0

  func prepare() async {
    calls += 1
    await withCheckedContinuation { continuation = $0 }
  }

  func resume() {
    continuation?.resume()
    continuation = nil
  }
}
