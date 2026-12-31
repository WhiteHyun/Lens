import Foundation
import LensFoundation
import ProxyEngine
import Testing

struct OAuth2TokenTests {
  private let id: UUID = .init()

  private func body(_ request: RepeatableRequest) -> String? {
    request.body.map { String(decoding: $0, as: UTF8.self) }
  }

  @Test
  func `the client goes in a Basic header, and the form names the grant and the scope`() {
    let request = OAuth2Token.request(
      .init(
        tokenURL: "https://{{host}}/token",
        clientID: "{{client}}",
        clientSecret: "{{secret}}",
        scope: "orders:read orders:write",
      ),
      exchange: .clientCredentials,
      values: ["host": "auth.acme.test", "client": "lens", "secret": "s3cret"],
      id: id,
    )

    #expect(request == RepeatableRequest(
      id: id,
      source: .new,
      name: "OAuth 2.0",
      method: "POST",
      urlString: "https://auth.acme.test/token",
      headers: [
        .init(name: "Content-Type", value: "application/x-www-form-urlencoded"),
        .init(name: "Accept", value: "application/json"),
        .init(name: "Authorization", value: "Basic \(Data("lens:s3cret".utf8).base64EncodedString())"),
      ],
      body: Data("grant_type=client_credentials&scope=orders%3Aread+orders%3Awrite".utf8),
    ))
  }

  @Test
  func `the client goes in the form when the server wants it there`() {
    let request = OAuth2Token.request(
      .init(
        tokenURL: "https://auth.acme.test/token",
        clientID: "lens",
        clientSecret: "{{secret}}",
        clientAuthentication: .body,
      ),
      exchange: .clientCredentials,
      values: ["secret": "a&b=c+d"],
      id: id,
    )

    #expect(body(request) == "grant_type=client_credentials&client_id=lens&client_secret=a%26b%3Dc%2Bd")
    #expect(!request.headers.contains { $0.name == "Authorization" })
  }

  @Test
  func `a client without a secret sends none`() {
    let request = OAuth2Token.request(
      .init(tokenURL: "https://auth.acme.test/token", clientID: "lens", clientAuthentication: .body),
      exchange: .clientCredentials,
      values: [:],
      id: id,
    )
    #expect(body(request) == "grant_type=client_credentials&client_id=lens")
  }

  @Test
  func `a colon in the client ID doesn't end it in the Basic header`() {
    let request = OAuth2Token.request(
      .init(tokenURL: "https://auth.acme.test/token", clientID: "urn:lens", clientSecret: "s:t"),
      exchange: .clientCredentials,
      values: [:],
      id: id,
    )
    #expect(
      request.headers.first { $0.name == "Authorization" }?.value
        == "Basic \(Data("urn%3Alens:s%3At".utf8).base64EncodedString())"
    )
  }

  private func values(
    _ body: String?,
    status: Int? = 200,
    variable: String = "",
  ) throws(OAuth2TokenError) -> [String: String] {
    try OAuth2Token.values(
      for: .init(tokenVariable: variable),
      exchange: .clientCredentials,
      from: CapturedResponse(statusCode: status, headers: [], body: body.map { Data($0.utf8) }),
    )
  }

  @Test
  func `the token goes in the setting's variable`() throws {
    let json = #"{"access_token":"abc","token_type":"Bearer","expires_in":3600}"#
    #expect(try values(json) == ["access_token": "abc"])
    #expect(try values(json, variable: "orders_token") == ["orders_token": "abc"])
  }

  @Test
  func `a refusal says what the server says, in one line`() {
    #expect(throws: OAuth2TokenError.refused("The secret is wrong")) {
      try values(#"{"error":"invalid_client","error_description":"The secret\nis wrong"}"#, status: 401)
    }
    #expect(throws: OAuth2TokenError.refused("invalid_client")) {
      try values(#"{"error":"invalid_client","error_description":" "}"#, status: 401)
    }
    #expect(throws: OAuth2TokenError.refused("invalid_scope")) {
      try values(#"{"error":"invalid_scope"}"#)
    }
  }

  @Test
  func `a response without a token says so`() {
    #expect(throws: OAuth2TokenError.status(503)) { try values("<html>", status: 503) }
    #expect(throws: OAuth2TokenError.noToken) { try values(#"{"access_token":""}"#) }
    #expect(throws: OAuth2TokenError.noToken) { try values(nil) }
    #expect(throws: OAuth2TokenError.noResponse) {
      try OAuth2Token.values(for: .init(), exchange: .clientCredentials, from: nil)
    }
  }
}
