import Crypto
import Foundation
import Security
import SwiftASN1
import Testing
import X509
@testable import ProxyEngine

@Suite(.serialized)
struct CertificateAuthorityTests {
  @Test
  func `init creates CA successfully`() throws {
    let ca = try CertificateAuthority()
    _ = ca
  }

  @Test
  func `CA certificate PEM is valid format`() throws {
    let ca = try CertificateAuthority()
    let pem = try ca.caCertificatePEM
    #expect(pem.hasPrefix("-----BEGIN CERTIFICATE-----"))
    #expect(pem.contains("-----END CERTIFICATE-----"))
  }

  @Test
  func `CA certificate PEM is non empty`() throws {
    let ca = try CertificateAuthority()
    let pem = try ca.caCertificatePEM
    #expect(!pem.isEmpty)
  }

  @Test
  func `CA certificate DER is non empty`() throws {
    let ca = try CertificateAuthority()
    let der = try ca.caCertificateDER
    #expect(!der.isEmpty)
  }

  @Test
  func `common name is expected value`() {
    #expect(CertificateAuthority.commonName == "Lens Development CA")
  }

  @Test
  func `sha256 fingerprint is64 hex characters`() throws {
    let ca = try CertificateAuthority()
    let fingerprint = try ca.caCertificateSHA256Fingerprint
    #expect(fingerprint.count == 64)
    let allHex = fingerprint.allSatisfy(\.isHexDigit)
    #expect(allHex)
  }

  @Test
  func `sha256 fingerprint is uppercase hex`() throws {
    let ca = try CertificateAuthority()
    let fingerprint = try ca.caCertificateSHA256Fingerprint
    #expect(fingerprint == fingerprint.uppercased())
  }

  @Test
  func `sha256 fingerprint is consistent across calls`() throws {
    let ca = try CertificateAuthority()
    let fingerprint1 = try ca.caCertificateSHA256Fingerprint
    let fingerprint2 = try ca.caCertificateSHA256Fingerprint
    #expect(fingerprint1 == fingerprint2)
  }

  @Test
  func `sha256 fingerprint matches DER hash`() throws {
    let ca = try CertificateAuthority()
    let der = try ca.caCertificateDER
    let fingerprint = try ca.caCertificateSHA256Fingerprint

    let hash = SHA256.hash(data: der)
    let expected = hash.map { String(format: "%02X", $0) }.joined()
    #expect(fingerprint == expected)
  }

  @Test
  func `issue certificate for host`() throws {
    let ca = try CertificateAuthority()
    let (cert, key) = try ca.issueCertificate(forHost: "test.example.com")
    _ = cert
    _ = key
  }

  @Test
  func `issue certificate generates different certs for different hosts`() throws {
    let ca = try CertificateAuthority()
    let (cert1, key1) = try ca.issueCertificate(forHost: "host1.example.com")
    let (cert2, key2) = try ca.issueCertificate(forHost: "host2.example.com")

    #expect(key1.rawRepresentation != key2.rawRepresentation)

    #expect(cert1.subject != cert2.subject)
  }

  @Test(arguments: [
    ("staging.example.com", ["staging.example.com", "*.example.com"]),
    ("a.b.example.com", ["a.b.example.com", "*.b.example.com"]),
    ("example.co.uk", ["example.co.uk", "*.co.uk"]),
    ("example.com", ["example.com"]),
    ("localhost", ["localhost"]),
    ("10.0.0.1", ["10.0.0.1"]),
    ("::1", ["::1"]),
    ("fe80::1", ["fe80::1"]),
    ("example.com.", ["example.com."]),
    ("a..example.com", ["a..example.com"]),
    ("*.example.com", ["*.example.com"]),
  ])
  func `a host of three or more labels also gets its parent's wildcard`(host: String, names: [String]) {
    #expect(CertificateAuthority.subjectAlternativeNames(forHost: host) == names)
  }

  @Test
  func `an issued certificate carries the host and its parent's wildcard`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let ca = try CertificateAuthority(storageDirectory: tempDir)

    let (certificate, _) = try ca.issueCertificate(forHost: "staging.example.com")

    let names = try #require(try certificate.extensions.subjectAlternativeNames)
    #expect(Array(names) == [.dnsName("staging.example.com"), .dnsName("*.example.com")])
  }

  @Test
  func `Apple's TLS check accepts the certificate for the host and for a sibling host`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let ca = try CertificateAuthority(storageDirectory: tempDir)

    let (certificate, _) = try ca.issueCertificate(forHost: "staging.example.com")

    #expect(try Self.isTrusted(certificate, forHost: "staging.example.com", by: ca))
    #expect(try Self.isTrusted(certificate, forHost: "release.example.com", by: ca))
    #expect(try !Self.isTrusted(certificate, forHost: "example.com", by: ca))
    #expect(try !Self.isTrusted(certificate, forHost: "staging.example.org", by: ca))
  }

  @Test
  func `a wildcard over a public suffix leaves the host's own name trusted`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let ca = try CertificateAuthority(storageDirectory: tempDir)

    let (certificate, _) = try ca.issueCertificate(forHost: "example.co.uk")

    #expect(try Self.isTrusted(certificate, forHost: "example.co.uk", by: ca))
  }

  @Test
  func `new CA is written with 0600 key file permissions`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    _ = try CertificateAuthority(storageDirectory: tempDir)

    let keyURL = tempDir.appendingPathComponent("ca_key.p8")
    let perms = try Self.posixPermissions(of: keyURL)
    #expect(perms == 0o600)
  }

  @Test
  func `new CA storage directory is 0700`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    _ = try CertificateAuthority(storageDirectory: tempDir)

    let perms = try Self.posixPermissions(of: tempDir)
    #expect(perms == 0o700)
  }

  @Test
  func `existing 0644 key file is migrated to 0600 on init`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    _ = try CertificateAuthority(storageDirectory: tempDir)
    let keyURL = tempDir.appendingPathComponent("ca_key.p8")
    try FileManager.default.setAttributes(
      [.posixPermissions: NSNumber(value: 0o644)],
      ofItemAtPath: keyURL.path,
    )
    #expect(try Self.posixPermissions(of: keyURL) == 0o644)

    _ = try CertificateAuthority(storageDirectory: tempDir)

    #expect(try Self.posixPermissions(of: keyURL) == 0o600)
  }

  @Test
  func `existing 0755 storage directory is migrated to 0700 on init`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    _ = try CertificateAuthority(storageDirectory: tempDir)
    try FileManager.default.setAttributes(
      [.posixPermissions: NSNumber(value: 0o755)],
      ofItemAtPath: tempDir.path,
    )
    #expect(try Self.posixPermissions(of: tempDir) == 0o755)

    _ = try CertificateAuthority(storageDirectory: tempDir)

    #expect(try Self.posixPermissions(of: tempDir) == 0o700)
  }

  @Test
  func `migration preserves the existing CA fingerprint (no rotation)`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let first = try CertificateAuthority(storageDirectory: tempDir)
    let firstFingerprint = try first.caCertificateSHA256Fingerprint

    let keyURL = tempDir.appendingPathComponent("ca_key.p8")
    try FileManager.default.setAttributes(
      [.posixPermissions: NSNumber(value: 0o644)],
      ofItemAtPath: keyURL.path,
    )

    let second = try CertificateAuthority(storageDirectory: tempDir)
    let secondFingerprint = try second.caCertificateSHA256Fingerprint

    #expect(firstFingerprint == secondFingerprint)
  }

  @Test
  func `legitimate freshly-generated CA passes validation`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    _ = try CertificateAuthority(storageDirectory: tempDir)

    let reloaded = try CertificateAuthority(storageDirectory: tempDir)
    _ = reloaded
  }

  @Test
  func `non self-signed certificate is rejected with notSelfSigned`() throws {
    let key = P256.Signing.PrivateKey()

    let differentIssuer = try DistinguishedName {
      CommonName("Other Root")
      OrganizationName("Lens")
    }
    let lensSubject = try DistinguishedName {
      CommonName(CertificateAuthority.commonName)
      OrganizationName("Lens")
    }
    let cert = try Self.makeCertificate(
      issuer: differentIssuer,
      subject: lensSubject,
      publicKey: key.publicKey,
      signingKey: key,
      isCA: true,
    )

    #expect(throws: CALoadError.notSelfSigned) {
      try CertificateAuthority.validateLoadedCA(certificate: cert, against: key)
    }
  }

  @Test
  func `wrong common name is rejected with subjectMismatch`() throws {
    let key = P256.Signing.PrivateKey()

    let foreignSubject = try DistinguishedName {
      CommonName("Evil Development CA")
      OrganizationName("Lens")
    }
    let cert = try Self.makeCertificate(
      issuer: foreignSubject,
      subject: foreignSubject,
      publicKey: key.publicKey,
      signingKey: key,
      isCA: true,
    )

    #expect(throws: CALoadError.subjectMismatch) {
      try CertificateAuthority.validateLoadedCA(certificate: cert, against: key)
    }
  }

  @Test
  func `non-CA basic constraints is rejected with notCertificateAuthority`() throws {
    let key = P256.Signing.PrivateKey()

    let lensSubject = try DistinguishedName {
      CommonName(CertificateAuthority.commonName)
      OrganizationName("Lens")
    }
    let cert = try Self.makeCertificate(
      issuer: lensSubject,
      subject: lensSubject,
      publicKey: key.publicKey,
      signingKey: key,
      isCA: false,
    )

    #expect(throws: CALoadError.notCertificateAuthority) {
      try CertificateAuthority.validateLoadedCA(certificate: cert, against: key)
    }
  }

  @Test
  func `key not matching certificate public key is rejected with keyMismatch`() throws {
    let certKey = P256.Signing.PrivateKey()
    let lensSubject = try DistinguishedName {
      CommonName(CertificateAuthority.commonName)
      OrganizationName("Lens")
    }
    let cert = try Self.makeCertificate(
      issuer: lensSubject,
      subject: lensSubject,
      publicKey: certKey.publicKey,
      signingKey: certKey,
      isCA: true,
    )

    let unrelatedKey = P256.Signing.PrivateKey()
    #expect(throws: CALoadError.keyMismatch) {
      try CertificateAuthority.validateLoadedCA(certificate: cert, against: unrelatedKey)
    }
  }

  @Test
  func `validation failure on disk refuses to start (does not regenerate)`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    let foreignKey = P256.Signing.PrivateKey()
    let foreignSubject = try DistinguishedName {
      CommonName("Evil Development CA")
      OrganizationName("Lens")
    }
    let foreignCert = try Self.makeCertificate(
      issuer: foreignSubject,
      subject: foreignSubject,
      publicKey: foreignKey.publicKey,
      signingKey: foreignKey,
      isCA: true,
    )
    try foreignKey.rawRepresentation.write(
      to: tempDir.appendingPathComponent("ca_key.p8"),
      options: .atomic,
    )
    var serializer = DER.Serializer()
    try foreignCert.serialize(into: &serializer)
    try Data(serializer.serializedBytes).write(
      to: tempDir.appendingPathComponent("ca_cert.der"),
      options: .atomic,
    )

    #expect(throws: CALoadError.subjectMismatch) {
      _ = try CertificateAuthority(storageDirectory: tempDir)
    }

    #expect(FileManager.default.fileExists(
      atPath: tempDir.appendingPathComponent("ca_key.p8").path
    ))
    #expect(FileManager.default.fileExists(
      atPath: tempDir.appendingPathComponent("ca_cert.der").path
    ))
  }

  @Test
  func `deleteStoredCA is idempotent on a clean directory`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    CertificateAuthority.deleteStoredCA(in: tempDir)
    CertificateAuthority.deleteStoredCA(in: tempDir)

    #expect(!FileManager.default.fileExists(
      atPath: tempDir.appendingPathComponent("ca_key.p8").path
    ))
    #expect(!FileManager.default.fileExists(
      atPath: tempDir.appendingPathComponent("ca_cert.der").path
    ))
  }

  @Test
  func `deleteStoredCA followed by re-init produces a fresh CA that passes validation`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let original = try CertificateAuthority(storageDirectory: tempDir)
    let originalFingerprint = try original.caCertificateSHA256Fingerprint

    CertificateAuthority.deleteStoredCA(in: tempDir)

    let rotated = try CertificateAuthority(storageDirectory: tempDir)
    let rotatedFingerprint = try rotated.caCertificateSHA256Fingerprint

    #expect(originalFingerprint != rotatedFingerprint)

    let reloaded = try CertificateAuthority(storageDirectory: tempDir)
    #expect(try reloaded.caCertificateSHA256Fingerprint == rotatedFingerprint)
  }

  @Test
  func `deleteStoredCA removes both key and cert files`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    _ = try CertificateAuthority(storageDirectory: tempDir)
    let keyURL = tempDir.appendingPathComponent("ca_key.p8")
    let certURL = tempDir.appendingPathComponent("ca_cert.der")
    #expect(FileManager.default.fileExists(atPath: keyURL.path))
    #expect(FileManager.default.fileExists(atPath: certURL.path))

    CertificateAuthority.deleteStoredCA(in: tempDir)

    #expect(!FileManager.default.fileExists(atPath: keyURL.path))
    #expect(!FileManager.default.fileExists(atPath: certURL.path))
  }

  @Test
  func `corrupt key file regenerates (parse failure path preserved)`() throws {
    let tempDir = Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    _ = try CertificateAuthority(storageDirectory: tempDir)
    let keyURL = tempDir.appendingPathComponent("ca_key.p8")
    try Data("not a private key".utf8).write(to: keyURL, options: .atomic)

    _ = try CertificateAuthority(storageDirectory: tempDir)
    #expect(FileManager.default.fileExists(atPath: keyURL.path))
  }

  private static func isTrusted(
    _ certificate: X509.Certificate,
    forHost host: String,
    by ca: CertificateAuthority,
  ) throws -> Bool {
    var serializer = DER.Serializer()
    try certificate.serialize(into: &serializer)
    let leaf = try #require(SecCertificateCreateWithData(nil, Data(serializer.serializedBytes) as CFData))
    let root = try #require(SecCertificateCreateWithData(nil, ca.caCertificateDER as CFData))

    var trust: SecTrust?
    let status = SecTrustCreateWithCertificates(leaf, SecPolicyCreateSSL(true, host as CFString), &trust)
    #expect(status == errSecSuccess)
    let created = try #require(trust)
    #expect(SecTrustSetAnchorCertificates(created, [root] as CFArray) == errSecSuccess)
    #expect(SecTrustSetAnchorCertificatesOnly(created, true) == errSecSuccess)
    return SecTrustEvaluateWithError(created, nil)
  }

  private static func makeTempDir() -> URL {
    URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("LensCATest-\(UUID().uuidString)")
  }

  private static func posixPermissions(of url: URL) throws -> Int {
    let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
    guard let perms = attrs[.posixPermissions] as? NSNumber else {
      throw POSIXError(.ENOENT)
    }
    return perms.intValue
  }

  private static func makeCertificate(
    issuer: DistinguishedName,
    subject: DistinguishedName,
    publicKey: P256.Signing.PublicKey,
    signingKey: P256.Signing.PrivateKey,
    isCA: Bool,
  ) throws -> X509.Certificate {
    let now = Date()
    let tenYearsLater = Calendar.current.date(byAdding: .year, value: 10, to: now)!

    let extensions = try X509.Certificate.Extensions {
      Critical(
        isCA
          ? BasicConstraints.isCertificateAuthority(maxPathLength: nil)
          : BasicConstraints.notCertificateAuthority
      )
      KeyUsage(keyCertSign: true, cRLSign: true)
    }

    return try X509.Certificate(
      version: .v3,
      serialNumber: Certificate.SerialNumber(),
      publicKey: Certificate.PublicKey(publicKey),
      notValidBefore: now,
      notValidAfter: tenYearsLater,
      issuer: issuer,
      subject: subject,
      signatureAlgorithm: .ecdsaWithSHA256,
      extensions: extensions,
      issuerPrivateKey: Certificate.PrivateKey(signingKey),
    )
  }
}
