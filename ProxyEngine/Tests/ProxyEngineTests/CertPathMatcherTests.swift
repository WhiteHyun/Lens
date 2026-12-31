import Foundation
import Testing
@testable import ProxyEngine

struct CertPathMatcherTests {
  private let proxyPort = 9090

  @Test
  func `relative cert path`() {
    #expect(CertPathMatcher.extractCertPath(from: "/cert", proxyPort: proxyPort) == "/cert")
  }

  @Test
  func `relative ca pem path`() {
    #expect(CertPathMatcher.extractCertPath(from: "/ca.pem", proxyPort: proxyPort) == "/ca.pem")
  }

  @Test
  func `relative ca crt path`() {
    #expect(CertPathMatcher.extractCertPath(from: "/ca.crt", proxyPort: proxyPort) == "/ca.crt")
  }

  @Test
  func `relative path with query string`() {
    #expect(CertPathMatcher.extractCertPath(from: "/cert?foo=bar", proxyPort: proxyPort) == "/cert")
  }

  @Test
  func `relative unrelated path`() {
    #expect(CertPathMatcher.extractCertPath(from: "/api/data", proxyPort: proxyPort) == nil)
  }

  @Test
  func `relative root path`() {
    #expect(CertPathMatcher.extractCertPath(from: "/", proxyPort: proxyPort) == nil)
  }

  @Test
  func `relative empty path`() {
    #expect(CertPathMatcher.extractCertPath(from: "", proxyPort: proxyPort) == nil)
  }

  @Test
  func `absolute URI cert`() {
    #expect(
      CertPathMatcher.extractCertPath(from: "http://192.168.0.1:9090/cert", proxyPort: proxyPort)
        == "/cert"
    )
  }

  @Test
  func `absolute URI ca pem`() {
    #expect(
      CertPathMatcher.extractCertPath(from: "http://10.0.0.5:9090/ca.pem", proxyPort: proxyPort)
        == "/ca.pem"
    )
  }

  @Test
  func `absolute URI ca crt`() {
    #expect(
      CertPathMatcher.extractCertPath(from: "http://localhost:9090/ca.crt", proxyPort: proxyPort)
        == "/ca.crt"
    )
  }

  @Test
  func `absolute URI with query string`() {
    #expect(
      CertPathMatcher.extractCertPath(from: "http://192.168.1.1:9090/cert?download=true", proxyPort: proxyPort)
        == "/cert"
    )
  }

  @Test
  func `absolute URI wrong port`() {
    #expect(
      CertPathMatcher.extractCertPath(from: "http://192.168.0.1:8080/cert", proxyPort: proxyPort)
        == nil
    )
  }

  @Test
  func `absolute URI wrong path`() {
    #expect(
      CertPathMatcher.extractCertPath(from: "http://192.168.0.1:9090/api/data", proxyPort: proxyPort)
        == nil
    )
  }

  @Test
  func `absolute URI no port`() {
    #expect(
      CertPathMatcher.extractCertPath(from: "http://example.com/cert", proxyPort: proxyPort)
        == nil
    )
  }

  @Test
  func `absolute URI https`() {
    #expect(
      CertPathMatcher.extractCertPath(from: "https://192.168.0.1:9090/cert", proxyPort: proxyPort)
        == "/cert"
    )
  }

  @Test
  func `custom proxy port`() {
    #expect(
      CertPathMatcher.extractCertPath(from: "http://192.168.0.1:8888/cert", proxyPort: 8888)
        == "/cert"
    )
    #expect(
      CertPathMatcher.extractCertPath(from: "http://192.168.0.1:9090/cert", proxyPort: 8888)
        == nil
    )
  }

  @Test
  func `similar but not exact path`() {
    #expect(CertPathMatcher.extractCertPath(from: "/certificate", proxyPort: proxyPort) == nil)
    #expect(CertPathMatcher.extractCertPath(from: "/certs", proxyPort: proxyPort) == nil)
    #expect(CertPathMatcher.extractCertPath(from: "/ca.pem.bak", proxyPort: proxyPort) == nil)
  }

  @Test
  func `absolute URI to external site with cert path`() {
    #expect(
      CertPathMatcher.extractCertPath(from: "http://evil.com:443/cert", proxyPort: proxyPort)
        == nil
    )
  }
}
