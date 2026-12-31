import Foundation
import Testing
@testable import ProxyEngine

@Suite(.serialized)
struct CertificateExporterTests {
  @Test
  func `export PEM returns valid format`() throws {
    let ca = try CertificateAuthority()
    let exporter = CertificateExporter(certificateAuthority: ca)

    let pem = try exporter.exportPEM()
    #expect(pem.hasPrefix("-----BEGIN CERTIFICATE-----"))
    #expect(pem.contains("-----END CERTIFICATE-----"))
  }

  @Test
  func `export PEM is non empty`() throws {
    let ca = try CertificateAuthority()
    let exporter = CertificateExporter(certificateAuthority: ca)

    let pem = try exporter.exportPEM()
    #expect(!pem.isEmpty)
  }

  @Test
  func `export PEM is consistent across calls`() throws {
    let ca = try CertificateAuthority()
    let exporter = CertificateExporter(certificateAuthority: ca)

    let pem1 = try exporter.exportPEM()
    let pem2 = try exporter.exportPEM()
    #expect(pem1 == pem2)
  }

  @Test
  func `export PEM matches certificate authority PEM`() throws {
    let ca = try CertificateAuthority()
    let exporter = CertificateExporter(certificateAuthority: ca)

    let exporterPEM = try exporter.exportPEM()
    let caPEM = try ca.caCertificatePEM
    #expect(exporterPEM == caPEM)
  }

  @Test
  func `export DER is non empty`() throws {
    let ca = try CertificateAuthority()
    let exporter = CertificateExporter(certificateAuthority: ca)

    let der = try exporter.exportDER()
    #expect(!der.isEmpty)
  }

  @Test
  func `export DER is consistent across calls`() throws {
    let ca = try CertificateAuthority()
    let exporter = CertificateExporter(certificateAuthority: ca)

    let der1 = try exporter.exportDER()
    let der2 = try exporter.exportDER()
    #expect(der1 == der2)
  }

  @Test
  func `export DER matches certificate authority DER`() throws {
    let ca = try CertificateAuthority()
    let exporter = CertificateExporter(certificateAuthority: ca)

    let exporterDER = try exporter.exportDER()
    let caDER = try ca.caCertificateDER
    #expect(exporterDER == caDER)
  }

  @Test
  func `pem contains base64 encoded DER`() throws {
    let ca = try CertificateAuthority()
    let exporter = CertificateExporter(certificateAuthority: ca)

    let pem = try exporter.exportPEM()
    let der = try exporter.exportDER()

    let lines = pem.components(separatedBy: "\n")
      .filter { !$0.hasPrefix("-----") && !$0.isEmpty }
    let base64Content = lines.joined()
    let decodedData = try #require(Data(base64Encoded: base64Content, options: .ignoreUnknownCharacters))

    #expect(decodedData == der)
  }
}
