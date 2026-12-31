import Crypto
import Foundation
import SwiftASN1
import X509

public enum CALoadError: Error, LocalizedError, Sendable, Equatable {
  case notSelfSigned
  case subjectMismatch
  case notCertificateAuthority
  case keyMismatch

  public var errorDescription: String? {
    switch self {
    case .notSelfSigned:
      "Stored CA certificate is not self-signed."
    case .subjectMismatch:
      "Stored CA certificate has an unexpected subject."
    case .notCertificateAuthority:
      "Stored CA certificate is missing the certificate-authority constraint."
    case .keyMismatch:
      "Stored CA private key does not match the stored certificate."
    }
  }

  public var recoverySuggestion: String? {
    """
    Lens refused to start because the on-disk CA failed integrity checks. \
    To recover, remove the existing CA from your login Keychain (search for \
    "Lens Development CA" in Keychain Access) and delete the directory at \
    ~/Library/Application Support/Lens, then relaunch Lens. A fresh CA will \
    be generated and you'll be prompted to re-trust it.
    """
  }
}

public final class CertificateAuthority: Sendable {
  public static let commonName = "Lens Development CA"

  private let caPrivateKey: P256.Signing.PrivateKey
  private let caCertificate: X509.Certificate

  public var caCertificatePEM: String {
    get throws {
      var serializer = DER.Serializer()
      try caCertificate.serialize(into: &serializer)
      let derBytes = serializer.serializedBytes
      let base64 = Data(derBytes).base64EncodedString(options: .lineLength64Characters)
      return "-----BEGIN CERTIFICATE-----\n\(base64)\n-----END CERTIFICATE-----\n"
    }
  }

  public var caCertificateDER: Data {
    get throws {
      var serializer = DER.Serializer()
      try caCertificate.serialize(into: &serializer)
      return Data(serializer.serializedBytes)
    }
  }

  public var caCertificateSHA256Fingerprint: String {
    get throws {
      let derData = try caCertificateDER
      let hash = SHA256.hash(data: derData)
      return hash.map { String(format: "%02X", $0) }.joined()
    }
  }

  public convenience init() throws {
    try self.init(storageDirectory: Self.appSupportDirectory())
  }

  init(storageDirectory: URL) throws {
    let keyURL = storageDirectory.appendingPathComponent("ca_key.p8")
    let certURL = storageDirectory.appendingPathComponent("ca_cert.der")

    if
      FileManager.default.fileExists(atPath: keyURL.path),
      FileManager.default.fileExists(atPath: certURL.path) {
      do {
        let keyData = try Data(contentsOf: keyURL)
        let key = try P256.Signing.PrivateKey(rawRepresentation: keyData)

        let certData = try Data(contentsOf: certURL)
        let cert = try X509.Certificate(derEncoded: Array(certData))

        try Self.validateLoadedCA(certificate: cert, against: key)

        caPrivateKey = key
        caCertificate = cert

        try? Self.lockDownPermissions(directory: storageDirectory, key: keyURL)
        return
      } catch let error as CALoadError {
        throw error
      } catch {
        try? FileManager.default.removeItem(at: keyURL)
        try? FileManager.default.removeItem(at: certURL)
      }
    }

    let key = P256.Signing.PrivateKey()
    let cert = try Self.generateRootCA(privateKey: key)

    try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
    try key.rawRepresentation.write(to: keyURL, options: .atomic)

    var serializer = DER.Serializer()
    try cert.serialize(into: &serializer)
    try Data(serializer.serializedBytes).write(to: certURL, options: .atomic)

    try Self.lockDownPermissions(directory: storageDirectory, key: keyURL)

    caPrivateKey = key
    caCertificate = cert
  }

  public func issueCertificate(forHost host: String) throws -> (X509.Certificate, P256.Signing.PrivateKey) {
    let hostKey = P256.Signing.PrivateKey()

    let now = Date()
    let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
    let oneYearLater = Calendar.current.date(byAdding: .year, value: 1, to: now)!

    let subject = try DistinguishedName {
      CommonName(host)
      OrganizationName("Lens")
    }

    let extensions = try X509.Certificate.Extensions {
      Critical(
        BasicConstraints.notCertificateAuthority
      )
      KeyUsage(digitalSignature: true)
      try ExtendedKeyUsage([.serverAuth])
      SubjectAlternativeNames(Self.subjectAlternativeNames(forHost: host).map { .dnsName($0) })
      AuthorityKeyIdentifier(keyIdentifier: computeCAKeyIdentifier())
    }

    let certificate = try X509.Certificate(
      version: .v3,
      serialNumber: Certificate.SerialNumber(),
      publicKey: Certificate.PublicKey(hostKey.publicKey),
      notValidBefore: yesterday,
      notValidAfter: oneYearLater,
      issuer: caCertificate.subject,
      subject: subject,
      signatureAlgorithm: .ecdsaWithSHA256,
      extensions: extensions,
      issuerPrivateKey: Certificate.PrivateKey(caPrivateKey),
    )

    return (certificate, hostKey)
  }

  static func subjectAlternativeNames(forHost host: String) -> [String] {
    guard !host.contains(":"), !host.hasPrefix("*") else { return [host] }
    let labels = host.split(separator: ".", omittingEmptySubsequences: false)
    guard labels.count >= 3, labels.allSatisfy({ !$0.isEmpty }) else { return [host] }
    guard let last = labels.last, !last.allSatisfy(\.isNumber) else { return [host] }
    return [host, "*." + labels.dropFirst().joined(separator: ".")]
  }

  private func computeCAKeyIdentifier() -> ArraySlice<UInt8> {
    ArraySlice(Insecure.SHA1.hash(data: caPrivateKey.publicKey.rawRepresentation))
  }

  public static func deleteStoredCA() {
    deleteStoredCA(in: appSupportDirectory())
  }

  static func deleteStoredCA(in directory: URL) {
    let keyURL = directory.appendingPathComponent("ca_key.p8")
    let certURL = directory.appendingPathComponent("ca_cert.der")
    try? FileManager.default.removeItem(at: keyURL)
    try? FileManager.default.removeItem(at: certURL)
  }

  private static func appSupportDirectory() -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    return base.appendingPathComponent("Lens")
  }

  static func validateLoadedCA(
    certificate: X509.Certificate,
    against privateKey: P256.Signing.PrivateKey,
  ) throws {
    guard certificate.issuer == certificate.subject else {
      throw CALoadError.notSelfSigned
    }

    let expectedSubject: DistinguishedName
    do {
      expectedSubject = try DistinguishedName {
        CommonName(Self.commonName)
        OrganizationName("Lens")
      }
    } catch {
      throw CALoadError.subjectMismatch
    }
    guard certificate.subject == expectedSubject else {
      throw CALoadError.subjectMismatch
    }

    let basicConstraints: BasicConstraints?
    do {
      basicConstraints = try certificate.extensions.basicConstraints
    } catch {
      throw CALoadError.notCertificateAuthority
    }
    guard let basicConstraints else {
      throw CALoadError.notCertificateAuthority
    }
    switch basicConstraints {
    case .isCertificateAuthority:
      break
    case .notCertificateAuthority:
      throw CALoadError.notCertificateAuthority
    }

    let derivedPublicKey = Certificate.PublicKey(privateKey.publicKey)
    guard certificate.publicKey == derivedPublicKey else {
      throw CALoadError.keyMismatch
    }
  }

  private static func lockDownPermissions(directory: URL, key: URL) throws {
    try FileManager.default.setAttributes(
      [.posixPermissions: NSNumber(value: 0o700)],
      ofItemAtPath: directory.path,
    )
    try FileManager.default.setAttributes(
      [.posixPermissions: NSNumber(value: 0o600)],
      ofItemAtPath: key.path,
    )
  }

  private static func generateRootCA(privateKey: P256.Signing.PrivateKey) throws -> X509.Certificate {
    let now = Date()
    let tenYearsLater = Calendar.current.date(byAdding: .year, value: 10, to: now)!

    let subject = try DistinguishedName {
      CommonName(Self.commonName)
      OrganizationName("Lens")
    }

    let extensions = try X509.Certificate.Extensions {
      Critical(
        BasicConstraints.isCertificateAuthority(maxPathLength: nil)
      )
      KeyUsage(keyCertSign: true, cRLSign: true)
    }

    return try X509.Certificate(
      version: .v3,
      serialNumber: Certificate.SerialNumber(),
      publicKey: Certificate.PublicKey(privateKey.publicKey),
      notValidBefore: now.addingTimeInterval(-86400),
      notValidAfter: tenYearsLater,
      issuer: subject,
      subject: subject,
      signatureAlgorithm: .ecdsaWithSHA256,
      extensions: extensions,
      issuerPrivateKey: Certificate.PrivateKey(privateKey),
    )
  }
}
