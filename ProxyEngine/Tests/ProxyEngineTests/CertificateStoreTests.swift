import Foundation
import NIOSSL
import Testing
@testable import ProxyEngine

@Suite(.serialized)
struct CertificateStoreTests {
  private func makeStore() throws -> CertificateStore {
    let ca = try CertificateAuthority()
    return CertificateStore(certificateAuthority: ca)
  }

  @Test
  func `certificate for host returns valid`() async throws {
    let store = try makeStore()
    let (cert, key) = try await store.certificateForHost("test.example.com")
    let derBytes = try cert.toDERBytes()
    #expect(!derBytes.isEmpty)
    _ = key
  }

  @Test
  func `certificate for host returns cached result`() async throws {
    let store = try makeStore()

    let (cert1, _) = try await store.certificateForHost("cached.example.com")
    let (cert2, _) = try await store.certificateForHost("cached.example.com")

    let bytes1 = try cert1.toDERBytes()
    let bytes2 = try cert2.toDERBytes()
    #expect(bytes1 == bytes2)
  }

  @Test
  func `clear cache empties cache`() async throws {
    let store = try makeStore()

    _ = try await store.certificateForHost("clear-test.example.com")

    await store.clearCache()

    let (cert, key) = try await store.certificateForHost("clear-test.example.com")
    let derBytes = try cert.toDERBytes()
    #expect(!derBytes.isEmpty)
    _ = key
  }
}
