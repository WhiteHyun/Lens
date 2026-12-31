import Foundation
import Testing
@testable import Lens

@MainActor
struct CertificateTrustManagerStateTests {
  @Test
  func `initial status is unknown`() {
    let manager = CertificateTrustManager()
    #expect(manager.installStatus == .unknown)
    #expect(!manager.isOperationInProgress)
  }

  @Test
  func `reset clears status to unknown`() async {
    let manager = CertificateTrustManager()

    await manager.checkInstallStatus(
      sha256Fingerprint: "0000000000000000000000000000000000000000000000000000000000000000"
    )
    #expect(manager.installStatus != .unknown)

    manager.resetStatus()
    #expect(manager.installStatus == .unknown)
  }

  @Test
  func `operation in progress resets after check`() async {
    let manager = CertificateTrustManager()

    await manager.checkInstallStatus(
      sha256Fingerprint: "0000000000000000000000000000000000000000000000000000000000000000"
    )
    #expect(!manager.isOperationInProgress)
  }

  @Test
  func `looked up again, the certificate keeps its last status until the new one is known`() async {
    let checker = SuspendedTrustChecker()
    let manager = CertificateTrustManager(statusChecker: { await checker.check($0) })
    let first = Task { await manager.checkInstallStatus(sha256Fingerprint: "A") }
    await checker.waitUntilStarted()
    #expect(manager.isChecking)
    #expect(!manager.isOperationInProgress)
    await checker.finish(with: .installed)
    await first.value
    #expect(!manager.isChecking)

    let second = Task { await manager.checkInstallStatus(sha256Fingerprint: "A") }
    await checker.waitUntilStarted(2)
    #expect(manager.isChecking)
    #expect(manager.installStatus == .installed)
    await checker.finish(with: .notInstalled)
    await second.value
    #expect(manager.installStatus == .notInstalled)
  }

  @Test
  func `reset invalidates an in flight trust result`() async {
    let checker = SuspendedTrustChecker()
    let manager = CertificateTrustManager(statusChecker: { await checker.check($0) })
    let check = Task { await manager.checkInstallStatus(sha256Fingerprint: "A") }
    await checker.waitUntilStarted()

    manager.resetStatus()
    await checker.finish(with: .installed)
    await check.value

    #expect(manager.installStatus == .unknown)
    #expect(!manager.isOperationInProgress)
  }

  @Test
  func `check after reset waits for and supersedes the in flight check`() async {
    let checker = SuspendedTrustChecker()
    let manager = CertificateTrustManager(statusChecker: { await checker.check($0) })
    let first = Task { await manager.checkInstallStatus(sha256Fingerprint: "A") }
    await checker.waitUntilStarted()

    manager.resetStatus()
    let second = Task { await manager.checkInstallStatus(sha256Fingerprint: "B") }
    await checker.finish(with: .installed)
    await checker.waitUntilStarted(2)
    await checker.finish(with: .notInstalled)
    await first.value
    await second.value

    #expect(manager.installStatus == .notInstalled)
    #expect(!manager.isOperationInProgress)
  }

  @Test
  func `queued check requested before reset cannot publish afterward`() async {
    let checker = StaleQueuedTrustChecker()
    let manager = CertificateTrustManager(statusChecker: { await checker.check($0) })
    let first = Task { await manager.checkInstallStatus(sha256Fingerprint: "FIRST") }
    await checker.waitUntilFirstStarts()
    let stale = Task { await manager.checkInstallStatus(sha256Fingerprint: "STALE") }
    await Task.yield()

    manager.resetStatus()
    let current = Task { await manager.checkInstallStatus(sha256Fingerprint: "CURRENT") }
    await checker.finishFirst()
    await first.value
    await stale.value
    await current.value

    #expect(await checker.fingerprints == ["FIRST", "CURRENT"])
    #expect(manager.installStatus == .installed)
  }

  @Test
  func `an install waits for the checks before it and isn't dropped`() async {
    let checker = SuspendedTrustChecker()
    let manager = CertificateTrustManager(statusChecker: { await checker.check($0) })
    let running = Task { await manager.checkInstallStatus(sha256Fingerprint: "A") }
    await checker.waitUntilStarted()
    let queued = Task { await manager.checkInstallStatus(sha256Fingerprint: "A") }
    await Task.yield()
    let install = Task { await manager.installCertificate(derData: Data("not-a-certificate".utf8)) }
    await Task.yield()

    await checker.finish(with: .notInstalled)
    await running.value
    await checker.waitUntilStarted(2)
    await checker.finish(with: .notInstalled)
    await queued.value
    await install.value
    #expect(manager.installStatus == .error("Invalid certificate data"))
  }

  @Test
  func `check with nonexistent fingerprint returns not installed or mismatch`() async {
    let manager = CertificateTrustManager()

    await manager.checkInstallStatus(
      sha256Fingerprint: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
    )
    #expect(manager.installStatus == .notInstalled || manager.installStatus == .mismatch)
  }

  @Test
  func `install rejects oversized certificate`() async {
    let manager = CertificateTrustManager()

    let oversizedData = Data(repeating: 0xFF, count: 11 * 1024)
    await manager.installCertificate(derData: oversizedData)

    #expect(manager.installStatus == .error("Certificate data exceeds 10KB limit"))
  }

  @Test
  func `install rejects invalid certificate data`() async {
    let manager = CertificateTrustManager()

    let invalidData = Data("not-a-certificate".utf8)
    await manager.installCertificate(derData: invalidData)

    #expect(manager.installStatus == .error("Invalid certificate data"))
  }

  @Test
  func `uninstall with nonexistent fingerprint returns not installed`() async {
    let manager = CertificateTrustManager()

    await manager.uninstallCertificate(
      sha256Fingerprint: "0000000000000000000000000000000000000000000000000000000000000000"
    )
    #expect(manager.installStatus == .notInstalled)
  }
}

private actor SuspendedTrustChecker {
  private var callCount = 0
  private var startWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
  private var continuation: CheckedContinuation<CertificateTrustManager.InstallStatus, Never>?

  func check(_: String) async -> CertificateTrustManager.InstallStatus {
    callCount += 1
    let ready = startWaiters.filter { $0.0 <= callCount }
    startWaiters.removeAll { $0.0 <= callCount }
    for (_, continuation) in ready {
      continuation.resume()
    }
    return await withCheckedContinuation { continuation = $0 }
  }

  func waitUntilStarted(_ count: Int = 1) async {
    guard callCount < count else { return }
    await withCheckedContinuation { startWaiters.append((count, $0)) }
  }

  func finish(with status: CertificateTrustManager.InstallStatus) {
    continuation?.resume(returning: status)
    continuation = nil
  }
}

private actor StaleQueuedTrustChecker {
  private var calls: [String] = []
  private var firstStarted = false
  private var startWaiters: [CheckedContinuation<Void, Never>] = []
  private var firstContinuation: CheckedContinuation<Void, Never>?

  func check(_ fingerprint: String) async -> CertificateTrustManager.InstallStatus {
    calls.append(fingerprint)
    if calls.count == 1 {
      firstStarted = true
      for startWaiter in startWaiters {
        startWaiter.resume()
      }
      startWaiters.removeAll()
      await withCheckedContinuation { firstContinuation = $0 }
    }
    return fingerprint == "CURRENT" ? .installed : .mismatch
  }

  func waitUntilFirstStarts() async {
    guard !firstStarted else { return }
    await withCheckedContinuation { startWaiters.append($0) }
  }

  func finishFirst() {
    firstContinuation?.resume()
    firstContinuation = nil
  }

  var fingerprints: [String] {
    calls
  }
}
