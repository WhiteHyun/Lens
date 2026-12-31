import Testing
@testable import ProxyEngine

struct SensitiveHeaderClassifierTests {
  @Test
  func `Authorization is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "Authorization"))
  }

  @Test
  func `lowercase authorization is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "authorization"))
  }

  @Test
  func `mixed case AUTHorization is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "AUTHorization"))
  }

  @Test
  func `Proxy-Authorization is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "Proxy-Authorization"))
  }

  @Test
  func `Cookie is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "Cookie"))
  }

  @Test
  func `Set-Cookie is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "Set-Cookie"))
  }

  @Test
  func `X-Api-Key is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "X-Api-Key"))
  }

  @Test
  func `apikey alias is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "ApiKey"))
  }

  @Test
  func `custom header ending in -token is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "X-Internal-Token"))
  }

  @Test
  func `custom header ending in -secret is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "X-Client-Secret"))
  }

  @Test
  func `custom header ending in -key is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "X-Encryption-Key"))
  }

  @Test
  func `custom header ending in -credentials is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "X-Service-Credentials"))
  }

  @Test
  func `custom header ending in -password is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "X-User-Password"))
  }

  @Test
  func `custom header ending in -signature is sensitive`() {
    #expect(SensitiveHeaderClassifier.isSensitive(headerName: "X-Hub-Signature"))
  }

  @Test
  func `Content-Type is not sensitive`() {
    #expect(!SensitiveHeaderClassifier.isSensitive(headerName: "Content-Type"))
  }

  @Test
  func `User-Agent is not sensitive`() {
    #expect(!SensitiveHeaderClassifier.isSensitive(headerName: "User-Agent"))
  }

  @Test
  func `Accept is not sensitive`() {
    #expect(!SensitiveHeaderClassifier.isSensitive(headerName: "Accept"))
  }

  @Test
  func `Host is not sensitive`() {
    #expect(!SensitiveHeaderClassifier.isSensitive(headerName: "Host"))
  }

  @Test
  func `Cache-Control is not sensitive`() {
    #expect(!SensitiveHeaderClassifier.isSensitive(headerName: "Cache-Control"))
  }

  @Test
  func `empty header name is not sensitive`() {
    #expect(!SensitiveHeaderClassifier.isSensitive(headerName: ""))
  }

  @Test
  func `empty value masks to empty placeholder`() {
    #expect(SensitiveHeaderClassifier.maskedValue("") == "(empty)")
  }

  @Test
  func `short value masks to four dots and length`() {
    let masked = SensitiveHeaderClassifier.maskedValue("abc")
    #expect(masked.contains("•"))
    #expect(masked.contains("3 chars"))
  }

  @Test
  func `long value masks to capped dots`() {
    let value = String(repeating: "x", count: 200)
    let masked = SensitiveHeaderClassifier.maskedValue(value)
    let dotCount = masked.count(where: { $0 == "•" })
    #expect(dotCount == 8)
    #expect(masked.contains("200 chars"))
  }

  @Test
  func `masked value never contains the original value`() {
    let secret = "Bearer abc123def456"
    let masked = SensitiveHeaderClassifier.maskedValue(secret)
    #expect(!masked.contains("abc123"))
    #expect(!masked.contains("Bearer"))
  }
}
