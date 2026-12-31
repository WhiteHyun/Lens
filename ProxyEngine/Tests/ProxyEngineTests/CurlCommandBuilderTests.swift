import Foundation
import Testing
@testable import ProxyEngine

struct CurlCommandBuilderTests {
  @Test
  func `shell escape handles single quotes`() {
    #expect(CurlCommandBuilder.shellEscape("it's") == "it'\\''s")
  }

  @Test
  func `shell escape normal string unchanged`() {
    #expect(CurlCommandBuilder.shellEscape("hello") == "hello")
  }

  @Test
  func `non accept encoding header returns false`() {
    #expect(!CurlCommandBuilder.shouldUseCompressedResponse(forHeaderNamed: "Content-Type", value: "gzip"))
  }

  @Test
  func `accept encoding with gzip returns true`() {
    #expect(CurlCommandBuilder.shouldUseCompressedResponse(forHeaderNamed: "Accept-Encoding", value: "gzip"))
  }

  @Test
  func `accept encoding identity only returns false`() {
    #expect(!CurlCommandBuilder.shouldUseCompressedResponse(forHeaderNamed: "Accept-Encoding", value: "identity"))
  }

  @Test
  func `binary body is noted instead of inlined`() {
    let command = CurlCommandBuilder.command(
      method: "PUT",
      url: "https://example.com/upload",
      headers: [],
      body: Data([0xFF, 0xFE, 0x00]),
    )

    #expect(command == "curl -X 'PUT' 'https://example.com/upload' \\\n  --data-binary @- # (binary body, 3 bytes)")
  }
}
