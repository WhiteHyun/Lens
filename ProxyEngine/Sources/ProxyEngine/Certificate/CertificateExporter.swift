import Foundation

public final class CertificateExporter: Sendable {
  private let certificateAuthority: CertificateAuthority

  public init(certificateAuthority: CertificateAuthority) {
    self.certificateAuthority = certificateAuthority
  }

  public func exportPEM() throws -> String {
    try certificateAuthority.caCertificatePEM
  }

  public func exportDER() throws -> Data {
    try certificateAuthority.caCertificateDER
  }
}
