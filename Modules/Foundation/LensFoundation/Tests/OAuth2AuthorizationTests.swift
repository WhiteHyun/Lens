import Foundation
import LensFoundation
import ProxyEngine
import Testing

struct OAuth2AuthorizationTests {
  private let setting: RequestAuth.OAuth2 = .init(
    grant: .authorizationCode,
    authURL: "https://{{host}}/authorize?audience=orders",
    tokenURL: "https://{{host}}/token",
    redirectURL: "http://127.0.0.1:8080/callback",
    clientID: "lens",
    scope: "openid orders:read",
  )

  private func login(_ setting: RequestAuth.OAuth2? = nil) throws -> OAuth2Authorization {
    var byte: UInt8 = 0
    return try OAuth2Authorization(setting ?? self.setting, values: ["host": "auth.acme.test"]) { count in
      defer { byte += 1 }
      return Data(repeating: byte, count: count)
    }
  }

  private let state: String = .init(repeating: "A", count: 43)
  private let verifier = "AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE"

  @Test
  func `the page is asked for a code, for this client and this Mac's address`() throws {
    let login = try login()
    let page = try #require(URLComponents(url: login.url, resolvingAgainstBaseURL: false))
    #expect(page.host == "auth.acme.test")
    #expect(page.path == "/authorize")
    #expect(page.queryItems == [
      .init(name: "audience", value: "orders"),
      .init(name: "response_type", value: "code"),
      .init(name: "client_id", value: "lens"),
      .init(name: "redirect_uri", value: "http://127.0.0.1:8080/callback"),
      .init(name: "state", value: state),
      .init(name: "code_challenge", value: "VtX6czP210fbQsI5QH5dpMMvTHnzXQkrE0_TWkAtnFw"),
      .init(name: "code_challenge_method", value: "S256"),
      .init(name: "scope", value: "openid orders:read"),
    ])
    #expect(!login.url.absoluteString.contains(verifier))
    #expect(login.redirect.port == 8080)
    #expect(login.redirect.path == "/callback")
  }

  @Test
  func `a blank redirect URL is the default one`() throws {
    var setting = setting
    setting.redirectURL = " "
    let page = try URLComponents(url: login(setting).url, resolvingAgainstBaseURL: false)
    #expect(page?.queryItems?.first { $0.name == "redirect_uri" }?.value == RequestAuth.OAuth2.defaultRedirectURL)
  }

  @Test
  func `an address that can't be opened or waited at says so`() {
    var setting = setting
    for address in ["", "auth.acme.test/authorize", "file:///etc/hosts", "https://"] {
      setting.authURL = address
      #expect(throws: OAuth2TokenError.authURL) { try login(setting) }
    }
    setting = self.setting
    setting.redirectURL = "https://oauth.pstmn.io/v1/callback"
    #expect(throws: OAuth2TokenError.redirectURL) { try login(setting) }
  }

  @Test
  func `only an answer with this login's state is its answer`() throws {
    let login = try login()
    #expect(login.accepts("code=abc&state=\(state)"))
    #expect(login.accepts("error=access_denied&state=\(state)"))
    #expect(!login.accepts("code=abc"))
    #expect(!login.accepts("code=abc&state=other"))
    #expect(!login.accepts(""))
    #expect(!login.accepts("%zz"))
  }

  @Test
  func `the answer has the code, or why there is none`() throws {
    let login = try login()
    #expect(try login.code(from: "state=\(state)&code=a%2Fb") == "a/b")
    #expect(throws: OAuth2TokenError.refused("The user said no")) {
      try login.code(from: "error=access_denied&error_description=The+user%20said+no&state=\(state)")
    }
    #expect(throws: OAuth2TokenError.refused("access_denied")) {
      try login.code(from: "error=access_denied&state=\(state)")
    }
    #expect(throws: OAuth2TokenError.noCode) { try login.code(from: "state=\(state)&code=") }
    #expect(throws: OAuth2TokenError.noCode) { try login.code(from: "code=abc&state=other") }
  }

  private func form(_ exchange: OAuth2Token.Exchange, _ setting: RequestAuth.OAuth2) -> [String] {
    let request = OAuth2Token.request(setting, exchange: exchange, values: ["host": "auth.acme.test"], id: UUID())
    let body = String(decoding: request.body ?? Data(), as: UTF8.self).split(separator: "&").map(String.init)
    return body + request.headers.filter { $0.name == "Authorization" }.map(\.value)
  }

  @Test
  func `the code goes with the address it came to and the login's verifier`() throws {
    #expect(try form(.code("a/b", of: login()), setting) == [
      "grant_type=authorization_code",
      "code=a%2Fb",
      "redirect_uri=http%3A%2F%2F127.0.0.1%3A8080%2Fcallback",
      "code_verifier=\(verifier)",
      "client_id=lens",
    ])
  }

  @Test
  func `a client with a secret proves itself as the setting says`() {
    var setting = setting
    setting.clientSecret = "s"
    #expect(form(.refreshToken("r+1"), setting) == [
      "grant_type=refresh_token",
      "refresh_token=r%2B1",
      "Basic \(Data("lens:s".utf8).base64EncodedString())",
    ])
    setting.clientAuthentication = .body
    #expect(form(.refreshToken("r+1"), setting) == [
      "grant_type=refresh_token",
      "refresh_token=r%2B1",
      "client_id=lens",
      "client_secret=s",
    ])
  }

  private func values(_ body: String, status: Int = 200, exchange: OAuth2Token.Exchange) throws -> [String: String] {
    try OAuth2Token.values(
      for: setting,
      exchange: exchange,
      from: CapturedResponse(statusCode: status, headers: [], body: Data(body.utf8)),
    )
  }

  @Test
  func `the refresh token goes in a variable of its own`() throws {
    let both = #"{"access_token":"a","refresh_token":"r"}"#
    #expect(try values(both, exchange: .refreshToken("old")) == ["access_token": "a", "access_token_refresh": "r"])
    #expect(try values(#"{"access_token":"a"}"#, exchange: .refreshToken("old")) == ["access_token": "a"])

    let machine = RequestAuth.OAuth2(tokenURL: "https://a.test/token", clientID: "lens")
    let response = CapturedResponse(statusCode: 200, headers: [], body: Data(both.utf8))
    #expect(
      try OAuth2Token.values(for: machine, exchange: .clientCredentials, from: response) == ["access_token": "a"]
    )
  }

  @Test
  func `a refresh token that ran out needs a login, and any other refusal is the server's`() throws {
    let ended = #"{"error":"invalid_grant","error_description":"Token expired"}"#
    #expect(throws: OAuth2TokenError.loginNeeded) { try values(ended, status: 400, exchange: .refreshToken("r")) }
    #expect(throws: OAuth2TokenError.refused("Token expired")) {
      try values(ended, status: 400, exchange: .code("c", of: login()))
    }
    #expect(throws: OAuth2TokenError.refused("invalid_client")) {
      try values(#"{"error":"invalid_client"}"#, status: 401, exchange: .refreshToken("r"))
    }
  }
}
