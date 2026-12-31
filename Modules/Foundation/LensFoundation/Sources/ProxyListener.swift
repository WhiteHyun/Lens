import CryptoKit
import Foundation
import ProxyEngine

public struct ProxyListener: Codable, Sendable, Equatable {
  public var bound: ProxyEndpoint?
  public var advertised: ProxyEndpoint?
  public var configuration: ProxyConfiguration?
  public var certificate: ProxyCertificate?
  public var generation: UInt
  public var activity: ListenerActivity?

  public init(
    bound: ProxyEndpoint? = nil,
    advertised: ProxyEndpoint? = nil,
    configuration: ProxyConfiguration? = nil,
    certificate: ProxyCertificate? = nil,
    generation: UInt = 0,
    activity: ListenerActivity? = nil,
  ) {
    self.bound = bound
    self.advertised = advertised
    self.configuration = configuration
    self.certificate = certificate
    self.generation = generation
    self.activity = activity
  }

  public var isRunning: Bool {
    bound != nil
  }
}

public struct ProxyCertificate: Codable, Sendable, Equatable {
  public let der: Data

  public init(der: Data) {
    self.der = der
  }

  public init(_ authority: CertificateAuthority) throws {
    der = try authority.caCertificateDER
  }

  public var pem: String {
    "-----BEGIN CERTIFICATE-----\n\(der.base64EncodedString(options: .lineLength64Characters))\n-----END CERTIFICATE-----\n"
  }

  public var sha256Fingerprint: String {
    SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined()
  }
}
