import Foundation
import Testing
@testable import Lens

@MainActor
struct NetworkMonitorVPNTests {
  @Test
  func `network path starts unknown before the first monitor result`() {
    let monitor = NetworkMonitor()

    #expect(monitor.pathAvailability == .unknown)
  }

  @Test
  func `offline restore retries once when auth and network signals arrive in either order`() {
    let offline = AuthSessionState.offline(OfflineAuthIdentity(
      identity: AuthIdentity(userID: UUID(), sessionID: UUID()),
      lastValidatedAt: .distantPast,
    ))

    var pathFirst = OfflineRestoreRetryCoordinator()
    let pathFirstAvailable = pathFirst.pathDidChange(to: .available, authState: .restoring)
    let pathFirstOffline = pathFirst.authStateDidChange(to: offline, pathAvailability: .available)
    let pathFirstDuplicate = pathFirst.authStateDidChange(to: offline, pathAvailability: .available)
    #expect(!pathFirstAvailable)
    #expect(pathFirstOffline)
    #expect(!pathFirstDuplicate)

    var authFirst = OfflineRestoreRetryCoordinator()
    let authFirstOffline = authFirst.authStateDidChange(to: offline, pathAvailability: .unknown)
    let authFirstAvailable = authFirst.pathDidChange(to: .available, authState: offline)
    let authFirstDuplicate = authFirst.authStateDidChange(to: offline, pathAvailability: .available)
    #expect(!authFirstOffline)
    #expect(authFirstAvailable)
    #expect(!authFirstDuplicate)
  }

  @Test
  func `offline restore can retry after authentication or a new available path`() {
    let offline = AuthSessionState.offline(OfflineAuthIdentity(
      identity: AuthIdentity(userID: UUID(), sessionID: UUID()),
      lastValidatedAt: .distantPast,
    ))
    let authenticated = AuthSessionState.authenticated(AuthIdentity(userID: UUID(), sessionID: UUID()))
    var coordinator = OfflineRestoreRetryCoordinator()

    let initialAvailable = coordinator.pathDidChange(to: .available, authState: offline)
    let duplicateOffline = coordinator.authStateDidChange(to: offline, pathAvailability: .available)
    let authenticatedResult = coordinator.authStateDidChange(
      to: authenticated,
      pathAvailability: .available,
    )
    let offlineAfterAuthentication = coordinator.authStateDidChange(to: offline, pathAvailability: .available)
    let unavailable = coordinator.pathDidChange(to: .unavailable, authState: offline)
    let nextAvailable = coordinator.pathDidChange(to: .available, authState: offline)

    #expect(initialAvailable)
    #expect(!duplicateOffline)
    #expect(!authenticatedResult)
    #expect(offlineAfterAuthentication)
    #expect(!unavailable)
    #expect(nextAvailable)
  }

  @Test
  func `rate limited restore waits instead of retrying on an available path`() {
    let rateLimited = AuthSessionState.offline(OfflineAuthIdentity(
      identity: AuthIdentity(userID: UUID(), sessionID: UUID()),
      lastValidatedAt: .distantPast,
      failure: .rateLimited,
    ))
    var coordinator = OfflineRestoreRetryCoordinator()

    let authResult = coordinator.authStateDidChange(to: rateLimited, pathAvailability: .available)
    let pathResult = coordinator.pathDidChange(to: .available, authState: rateLimited)

    #expect(!authResult)
    #expect(!pathResult)
  }

  @Test
  func `detects ipsec interface as VPN`() {
    let result = NetworkMonitor.detectVPN(interfaceNames: ["en0", "ipsec0", "lo0"])
    #expect(result.isActive == true)
    #expect(result.name == "ipsec0")
  }

  @Test
  func `detects ppp interface as VPN`() {
    let result = NetworkMonitor.detectVPN(interfaceNames: ["en0", "ppp0"])
    #expect(result.isActive == true)
    #expect(result.name == "ppp0")
  }

  @Test
  func `detects tun interface as VPN`() {
    let result = NetworkMonitor.detectVPN(interfaceNames: ["tun0", "en0"])
    #expect(result.isActive == true)
    #expect(result.name == "tun0")
  }

  @Test
  func `does not detect utun as VPN`() {
    let result = NetworkMonitor.detectVPN(interfaceNames: ["en0", "utun0", "utun1", "utun2"])
    #expect(result.isActive == false)
    #expect(result.name == nil)
  }

  @Test
  func `returns false for empty interface list`() {
    let result = NetworkMonitor.detectVPN(interfaceNames: [])
    #expect(result.isActive == false)
    #expect(result.name == nil)
  }

  @Test
  func `returns false for non-VPN interfaces only`() {
    let result = NetworkMonitor.detectVPN(interfaceNames: ["en0", "en1", "lo0", "bridge0", "awdl0"])
    #expect(result.isActive == false)
    #expect(result.name == nil)
  }

  @Test
  func `returns first VPN interface when multiple present`() {
    let result = NetworkMonitor.detectVPN(interfaceNames: ["en0", "ipsec0", "tun1", "ppp0"])
    #expect(result.isActive == true)
    #expect(result.name == "ipsec0")
  }
}

@MainActor
struct NetworkMonitorDedupeTests {
  @Test
  func `removes consecutive duplicates`() {
    let result = NetworkMonitor.dedupePreservingOrder(["en0", "en0", "lo0"])
    #expect(result == ["en0", "lo0"])
  }

  @Test
  func `removes non-adjacent duplicates while preserving order`() {
    let result = NetworkMonitor.dedupePreservingOrder(["utun0", "en0", "utun0", "en1", "en0"])
    #expect(result == ["utun0", "en0", "en1"])
  }

  @Test
  func `passes through already-unique input unchanged`() {
    let input = ["en0", "en1", "lo0", "utun0"]
    #expect(NetworkMonitor.dedupePreservingOrder(input) == input)
  }

  @Test
  func `empty input is empty output`() {
    #expect(NetworkMonitor.dedupePreservingOrder([]) == [])
  }
}
