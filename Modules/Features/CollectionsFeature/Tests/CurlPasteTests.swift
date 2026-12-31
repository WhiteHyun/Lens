import Foundation
import LensFoundation
import Testing
@testable import CollectionsFeature

struct CurlPasteTests {
  @Test
  func `a curl command on the clipboard is the request it describes`() throws {
    let request = try CurlPaste.request(from: "  curl -X POST https://example.com/users -H 'Accept: application/json'\n")
    #expect(request.method == "POST")
    #expect(request.url == "https://example.com/users")
  }

  @Test(arguments: [nil, "", "https://example.com/users", "curlew https://example.com"])
  func `anything else is no command`(text: String?) {
    #expect(throws: CurlPaste.NoCommand()) { try CurlPaste.request(from: text) }
  }

  @Test
  func `a command that can't be read says what is wrong with it`() {
    #expect(throws: CurlCommandParser.ParseError.missingURL) { try CurlPaste.request(from: "curl -X POST") }
  }
}
