import CustomDump
import Dispatch
import Foundation
import Testing
@testable import Lens

struct GoogleSignInClientTests {
  @Test
  func `PKCE challenge matches RFC 7636 S256 example`() throws {
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"

    try expectNoDifference(
      GoogleOAuthPKCE.challenge(for: verifier),
      "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
    )
  }

  @Test
  func `generated verifier and state are URL safe and sufficiently random`() throws {
    let verifier = try GoogleOAuthPKCE.generateCodeVerifier()
    let state = try GoogleOAuthPKCE.generateState()
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

    #expect(43 ... 128 ~= verifier.utf8.count)
    #expect(state.utf8.count >= 43)
    #expect(verifier.unicodeScalars.allSatisfy(allowed.contains))
    #expect(state.unicodeScalars.allSatisfy(allowed.contains))
    #expect(verifier != state)
  }

  @Test
  func `short or non URL safe verifier is rejected`() {
    #expect(throws: GoogleSignInError.invalidPKCE) {
      try GoogleOAuthPKCE.challenge(for: "too-short")
    }
    #expect(throws: GoogleSignInError.invalidPKCE) {
      try GoogleOAuthPKCE.challenge(for: String(repeating: "+", count: 43))
    }
  }

  @Test @MainActor
  func `web authentication callback from background queue delivers on main actor`() async throws {
    let expectedURL = try #require(URL(string: "lens://auth/callback?code=authorization-code"))

    let result = await withCheckedContinuation { continuation in
      let callback = GoogleWebAuthenticationCallback.makeHandler { result in
        MainActor.preconditionIsolated()
        continuation.resume(returning: result)
      }

      DispatchQueue.global().async {
        callback(expectedURL, nil)
      }
    }

    try expectNoDifference(result.get(), expectedURL)
  }
}
