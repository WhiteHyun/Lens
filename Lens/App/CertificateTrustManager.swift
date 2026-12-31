import CryptoKit
import Foundation
import os.log
import ProxyEngine
import Security

private nonisolated let logger: Logger = .init(subsystem: "com.whitehyun.Lens", category: "CertificateTrustManager")

@Observable
@MainActor
final class CertificateTrustManager {
  enum InstallStatus: Equatable, Sendable {
    case unknown
    case notInstalled
    case installed
    case mismatch
    case error(String)
  }

  private nonisolated static let lensCommonName: String = CertificateAuthority.commonName

  private enum Work {
    case check
    case change
  }

  private(set) var installStatus: InstallStatus = .unknown
  private var work: Work?
  private var operationGeneration: UInt = 0
  @ObservationIgnored private let operationGate: ProxyLifecycleGate = .init()
  @ObservationIgnored private let statusChecker: @Sendable (String) async -> InstallStatus

  init(statusChecker: @escaping @Sendable (String) async -> InstallStatus = {
    await CertificateTrustManager.computeInstallStatus(expectedFingerprint: $0)
  }) {
    self.statusChecker = statusChecker
  }

  var isOperationInProgress: Bool {
    work == .change
  }

  var isChecking: Bool {
    work == .check
  }

  func resetStatus() {
    operationGeneration &+= 1
    installStatus = .unknown
  }

  func checkInstallStatus(sha256Fingerprint: String) async {
    await run(.check) { await statusChecker(sha256Fingerprint.uppercased()) }
  }

  func installCertificate(derData: Data) async {
    await run(.change) {
      let status = await performInstall(derData: derData)
      AppTelemetry.track(.certificate(simulator: false, installed: status == .installed))
      return status
    }
  }

  func uninstallAllLensCerts() async {
    await run(.change) { await performUninstallAllLensCerts() }
  }

  func uninstallCertificate(sha256Fingerprint: String) async {
    await run(.change) { await performUninstall(expectedFingerprint: sha256Fingerprint.uppercased()) }
  }

  private func run(_ work: Work, _ operation: @MainActor @Sendable () async -> InstallStatus) async {
    let requestGeneration = operationGeneration
    try? await operationGate.withLock { [self] in
      guard work == .change || operationGeneration == requestGeneration else { return }
      operationGeneration &+= 1
      let generation = operationGeneration
      self.work = work
      defer { self.work = nil }
      let status = await operation()
      guard operationGeneration == generation else { return }
      installStatus = status
    }
  }

  @concurrent
  private static func computeInstallStatus(expectedFingerprint: String) async -> InstallStatus {
    let query: [CFString: Any] = [
      kSecClass: kSecClassCertificate,
      kSecMatchLimit: kSecMatchLimitAll,
      kSecReturnRef: true,
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)

    guard status == errSecSuccess, let certs = result as? [SecCertificate] else {
      return .notInstalled
    }

    var foundMismatch = false
    for cert in certs {
      let certData = SecCertificateCopyData(cert) as Data
      let hash = Self.sha256Hex(certData)

      if hash == expectedFingerprint {
        var trustSettings: CFArray?
        let trustStatus = SecTrustSettingsCopyTrustSettings(cert, .user, &trustSettings)
        guard
          trustStatus == errSecSuccess,
          let settings = trustSettings as? [[String: Any]],
          !settings.isEmpty
        else {
          return .notInstalled
        }
        return .installed
      }

      if
        let summary = SecCertificateCopySubjectSummary(cert) as String?,
        summary == Self.lensCommonName {
        foundMismatch = true
      }
    }

    return foundMismatch ? .mismatch : .notInstalled
  }

  @concurrent
  private func performInstall(derData: Data) async -> InstallStatus {
    guard derData.count <= 10240 else {
      return .error(String(localized: "Certificate data exceeds 10KB limit"))
    }
    guard let certificate = SecCertificateCreateWithData(nil, derData as CFData) else {
      return .error(String(localized: "Invalid certificate data"))
    }

    removeStaleLensCerts()

    let addQuery: [CFString: Any] = [
      kSecClass: kSecClassCertificate,
      kSecValueRef: certificate,
    ]
    let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
    if addStatus != errSecSuccess, addStatus != errSecDuplicateItem {
      return .error(String(localized: "Failed to add certificate to keychain (OSStatus \(String(addStatus)))"))
    }

    let trustSettings = [
      kSecTrustSettingsResult: NSNumber(value: SecTrustSettingsResult.trustRoot.rawValue)
    ] as NSDictionary
    let trustStatus = SecTrustSettingsSetTrustSettings(certificate, .user, trustSettings)
    if trustStatus != errSecSuccess {
      logger.error("SecTrustSettingsSetTrustSettings(.user) failed: OSStatus \(trustStatus)")
      return .error(String(localized: "Failed to set certificate trust (OSStatus \(String(trustStatus)))"))
    }

    return .installed
  }

  @concurrent
  private func performUninstallAllLensCerts() async -> InstallStatus {
    removeStaleLensCerts()
    return .notInstalled
  }

  @concurrent
  private func performUninstall(expectedFingerprint: String) async -> InstallStatus {
    let query: [CFString: Any] = [
      kSecClass: kSecClassCertificate,
      kSecMatchLimit: kSecMatchLimitAll,
      kSecReturnRef: true,
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)

    guard status == errSecSuccess, let certs = result as? [SecCertificate] else {
      return .notInstalled
    }

    for cert in certs {
      let certData = SecCertificateCopyData(cert) as Data
      if Self.sha256Hex(certData) == expectedFingerprint {
        let removeTrustStatus = SecTrustSettingsRemoveTrustSettings(cert, .user)
        if removeTrustStatus != errSecSuccess, removeTrustStatus != errSecItemNotFound {
          logger.warning("Failed to remove trust settings: OSStatus \(removeTrustStatus)")
        }

        let deleteQuery: [CFString: Any] = [
          kSecClass: kSecClassCertificate,
          kSecValueRef: cert,
        ]
        let deleteStatus = SecItemDelete(deleteQuery as CFDictionary)
        if deleteStatus != errSecSuccess, deleteStatus != errSecItemNotFound {
          return .error(String(localized: "Failed to remove certificate (OSStatus \(String(deleteStatus)))"))
        }

        return .notInstalled
      }
    }

    return .notInstalled
  }

  private nonisolated func removeStaleLensCerts() {
    let query: [CFString: Any] = [
      kSecClass: kSecClassCertificate,
      kSecMatchLimit: kSecMatchLimitAll,
      kSecReturnRef: true,
    ]
    var result: CFTypeRef?
    guard
      SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
      let certs = result as? [SecCertificate]
    else { return }

    for cert in certs {
      guard
        let summary = SecCertificateCopySubjectSummary(cert) as String?,
        summary == Self.lensCommonName
      else { continue }

      SecTrustSettingsRemoveTrustSettings(cert, .user)
      let deleteQuery: [CFString: Any] = [
        kSecClass: kSecClassCertificate,
        kSecValueRef: cert,
      ]
      SecItemDelete(deleteQuery as CFDictionary)
    }
  }

  private nonisolated static func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02X", $0) }.joined()
  }
}
