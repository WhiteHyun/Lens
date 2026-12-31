import Crypto
import Foundation
import NIOSSL
import SwiftASN1
import X509

public actor CertificateStore {
  private let certificateAuthority: CertificateAuthority
  private var cache: [String: CacheEntry] = [:]
  private var accessOrder: [String] = []
  private let maxSize: Int
  private var cachedCACert: NIOSSLCertificate?

  private struct CacheEntry {
    let certificate: NIOSSLCertificate
    let privateKey: NIOSSLPrivateKey
  }

  public init(certificateAuthority: CertificateAuthority, maxSize: Int = 200) {
    self.certificateAuthority = certificateAuthority
    self.maxSize = maxSize
  }

  public func certificateForHost(_ host: String) throws -> (NIOSSLCertificate, NIOSSLPrivateKey) {
    if let entry = cache[host] {
      promoteInAccessOrder(host)
      return (entry.certificate, entry.privateKey)
    }

    let (x509Cert, p256Key) = try certificateAuthority.issueCertificate(forHost: host)

    var certSerializer = DER.Serializer()
    try x509Cert.serialize(into: &certSerializer)
    let certDER = certSerializer.serializedBytes
    let nioSSLCert = try NIOSSLCertificate(bytes: certDER, format: .der)

    let keyPEM = p256Key.pemRepresentation
    let nioSSLKey = try NIOSSLPrivateKey(bytes: Array(keyPEM.utf8), format: .pem)

    if cache.count >= maxSize {
      evictLRU()
    }

    cache[host] = CacheEntry(certificate: nioSSLCert, privateKey: nioSSLKey)
    accessOrder.append(host)

    return (nioSSLCert, nioSSLKey)
  }

  public func clearCache() {
    cache.removeAll()
    accessOrder.removeAll()
  }

  public func caCertificateNIOSSL() throws -> NIOSSLCertificate {
    if let cached = cachedCACert {
      return cached
    }
    let derData = try certificateAuthority.caCertificateDER
    let cert = try NIOSSLCertificate(bytes: Array(derData), format: .der)
    cachedCACert = cert
    return cert
  }

  private func promoteInAccessOrder(_ host: String) {
    if let idx = accessOrder.firstIndex(of: host) {
      accessOrder.remove(at: idx)
    }
    accessOrder.append(host)
  }

  private func evictLRU() {
    guard !accessOrder.isEmpty else { return }
    let oldest = accessOrder.removeFirst()
    cache.removeValue(forKey: oldest)
  }
}
