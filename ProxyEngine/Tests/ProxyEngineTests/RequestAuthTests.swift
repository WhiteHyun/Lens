import Foundation
import Testing
@testable import ProxyEngine

struct RequestAuthTests {
  @Test
  func `each type adds its header or query item`() {
    #expect(RequestAuth.bearer(token: " abc ").addition == .header(name: "Authorization", value: "Bearer abc"))
    #expect(
      RequestAuth.basic(username: "admin", password: "pa:ss").addition
        == .header(name: "Authorization", value: "Basic YWRtaW46cGE6c3M=")
    )
    #expect(
      RequestAuth.basic(username: "관리자", password: "").addition
        == .header(name: "Authorization", value: "Basic \(Data("관리자:".utf8).base64EncodedString())")
    )
    #expect(
      RequestAuth.apiKey(name: " X-API-Key ", value: "k1", placement: .header).addition
        == .header(name: "X-API-Key", value: "k1")
    )
    #expect(
      RequestAuth.apiKey(name: "api_key", value: "k 1", placement: .query).addition
        == .query(name: "api_key", value: "k 1")
    )
    #expect(RequestAuth.none.addition == nil)
  }

  @Test
  func `a blank field adds nothing`() {
    let incomplete: [RequestAuth] = [
      .bearer(token: "  "),
      .basic(username: "", password: "secret"),
      .apiKey(name: "", value: "k1", placement: .header),
      .apiKey(name: "X-API-Key", value: " ", placement: .query),
    ]
    for auth in incomplete {
      #expect(!auth.isComplete)
      #expect(auth.addition == nil)
      #expect(auth.headerName == nil)
    }
    #expect(RequestAuth.basic(username: "admin", password: "").isComplete)
  }

  @Test
  func `the header a setting makes has a name only when it makes a header`() {
    #expect(RequestAuth.bearer(token: "{{token}}").headerName == "Authorization")
    #expect(RequestAuth.basic(username: "u", password: "p").headerName == "Authorization")
    #expect(RequestAuth.apiKey(name: "X-API-Key", value: "k", placement: .header).headerName == "X-API-Key")
    #expect(RequestAuth.apiKey(name: "api_key", value: "k", placement: .query).headerName == nil)
    #expect(RequestAuth.none.headerName == nil)
  }

  @Test
  func `fields are filled before Basic is encoded`() {
    let template = RequestAuth.basic(username: "{{user}}", password: "{{password}}")
    let filled = template.mapFields { $0.replacingOccurrences(of: "{{user}}", with: "admin")
      .replacingOccurrences(of: "{{password}}", with: "s3cret")
    }
    #expect(filled.addition == .header(name: "Authorization", value: "Basic YWRtaW46czNjcmV0"))
    #expect(template.fields == ["{{user}}", "{{password}}"])
  }

  @Test
  func `it is stored by type, and a type this build doesn't know isn't read`() throws {
    let settings: [RequestAuth] = [
      .none,
      .bearer(token: "{{token}}"),
      .basic(username: "{{user}}", password: "{{password}}"),
      .apiKey(name: "X-API-Key", value: "{{key}}", placement: .query),
      .oauth2(.init(
        tokenURL: "https://{{host}}/token",
        clientID: "lens",
        clientSecret: "{{secret}}",
        scope: "read write",
        clientAuthentication: .body,
        tokenVariable: "orders_token",
      )),
      .oauth2(.init(
        grant: .authorizationCode,
        authURL: "https://{{host}}/authorize",
        tokenURL: "https://{{host}}/token",
        redirectURL: "http://127.0.0.1:8080/callback",
        clientID: "lens",
      )),
    ]
    for auth in settings {
      let data = try JSONEncoder().encode(auth)
      #expect(try JSONDecoder().decode(RequestAuth.self, from: data) == auth)
    }
    let json = try #require(
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings[3])) as? [String: String]
    )
    #expect(json == ["type": "api_key", "name": "X-API-Key", "value": "{{key}}", "add_to": "query"])
    #expect(throws: (any Error).self) {
      try JSONDecoder().decode(RequestAuth.self, from: Data(#"{"type":"digest","token":"x"}"#.utf8))
    }
    #expect(throws: (any Error).self) {
      try JSONDecoder().decode(RequestAuth.self, from: Data(#"{"type":"oauth2","grant":"device_code"}"#.utf8))
    }
    #expect(
      try JSONDecoder().decode(RequestAuth.self, from: Data(#"{"type":"api_key","name":"k"}"#.utf8))
        == .apiKey(name: "k", value: "", placement: .header)
    )
    #expect(
      try JSONDecoder().decode(RequestAuth.self, from: Data(#"{"type":"oauth2","token_url":"https://a.test/token"}"#.utf8))
        == .oauth2(.init(tokenURL: "https://a.test/token"))
    )
  }

  @Test
  func `an OAuth 2_0 setting goes out as the bearer token in its variable`() {
    var setting = RequestAuth.OAuth2(tokenURL: "https://a.test/token", clientID: "lens")
    #expect(RequestAuth.oauth2(setting).sent == .bearer(token: "{{access_token}}"))
    #expect(RequestAuth.oauth2(setting).headerName == "Authorization")
    #expect(RequestAuth.oauth2(setting).isComplete)

    setting.tokenVariable = " orders_token "
    #expect(RequestAuth.oauth2(setting).sent.addition == .header(name: "Authorization", value: "Bearer {{orders_token}}"))
  }

  @Test
  func `without a token URL or a client ID nothing is sent, and a secret is optional`() {
    for setting in [
      RequestAuth.OAuth2(tokenURL: " ", clientID: "lens", clientSecret: "s"),
      RequestAuth.OAuth2(tokenURL: "https://a.test/token", clientID: "", clientSecret: "s"),
    ] {
      #expect(!RequestAuth.oauth2(setting).isComplete)
      #expect(RequestAuth.oauth2(setting).headerName == nil)
      #expect(RequestAuth.oauth2(setting).addition == nil)
    }
  }

  @Test
  func `a login needs its page too, and only a login has one`() {
    var setting = RequestAuth.OAuth2(
      grant: .authorizationCode,
      tokenURL: "https://a.test/token",
      redirectURL: "http://127.0.0.1:8080/callback",
      clientID: "lens",
    )
    #expect(!setting.isComplete)
    setting.authURL = "https://{{host}}/authorize"
    #expect(setting.isComplete)
    #expect(setting.fields.contains("https://{{host}}/authorize"))
    #expect(setting.stored == setting)
    #expect(setting.refreshTokenName == "access_token_refresh")

    setting.grant = .clientCredentials
    #expect(!setting.fields.contains("https://{{host}}/authorize"))
    #expect(setting.stored == .init(tokenURL: "https://a.test/token", clientID: "lens"))
  }

  @Test(arguments: [
    ("http://127.0.0.1:8080/callback", UInt16(8080), "/callback"),
    (" http://localhost:3000 ", 3000, "/"),
    ("HTTP://LocalHost:1/a/b", 1, "/a/b"),
  ])
  func `an address of this Mac with a port can be waited at`(text: String, port: UInt16, path: String) throws {
    let redirect = try #require(OAuth2Redirect(text))
    #expect(redirect.port == port)
    #expect(redirect.path == path)
    #expect(RequestAuth.OAuth2(grant: .authorizationCode, redirectURL: text).hasValidRedirectURL)
  }

  @Test(arguments: [
    "",
    "callback",
    "http://127.0.0.1/callback",
    "https://127.0.0.1:8080/callback",
    "http://10.0.0.2:8080/callback",
    "http://127.0.0.1:0/callback",
    "http://127.0.0.1:99999/callback",
    "http://127.0.0.1:8080/callback?a=b",
    "http://user@127.0.0.1:8080/callback",
    "http://127.0.0.1:8080/callback#a",
    "lens://callback",
  ])
  func `any other address can't`(text: String) {
    #expect(OAuth2Redirect(text) == nil)
  }

  @Test
  func `a blank redirect URL is the default one, and one with a variable is known when it is filled`() {
    #expect(RequestAuth.OAuth2(grant: .authorizationCode).hasValidRedirectURL)
    #expect(RequestAuth.OAuth2(grant: .authorizationCode).sentRedirectURL == RequestAuth.OAuth2.defaultRedirectURL)
    #expect(RequestAuth.OAuth2(grant: .authorizationCode, redirectURL: "{{redirect}}").hasValidRedirectURL)
    #expect(!RequestAuth.OAuth2(grant: .authorizationCode, redirectURL: "lens://callback").hasValidRedirectURL)
    #expect(RequestAuth.OAuth2(redirectURL: "lens://callback").hasValidRedirectURL)
  }

  @Test
  func `a token variable has letters, numbers, _, - and . only`() {
    #expect(RequestAuth.OAuth2(tokenVariable: "").hasValidTokenName)
    #expect(RequestAuth.OAuth2(tokenVariable: "orders.token-2_a").hasValidTokenName)
    #expect(RequestAuth.OAuth2(tokenVariable: "토큰").hasValidTokenName)
    #expect(!RequestAuth.OAuth2(tokenVariable: "my token").hasValidTokenName)
    #expect(!RequestAuth.OAuth2(tokenVariable: "{{token}}").hasValidTokenName)
  }
}
