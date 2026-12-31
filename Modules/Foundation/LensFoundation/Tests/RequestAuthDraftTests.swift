import Foundation
import LensFoundation
import ProxyEngine
import Testing

struct RequestAuthDraftTests {
  @Test(arguments: [
    nil,
    RequestAuth.none,
    .bearer(token: "{{token}}"),
    .basic(username: "admin", password: "{{password}}"),
    .apiKey(name: "X-API-Key", value: "{{key}}", placement: .header),
    .apiKey(name: "api_key", value: "{{key}}", placement: .query),
    .oauth2(.init(tokenURL: "https://a.test/token", clientID: "lens", clientSecret: "{{secret}}", tokenVariable: "t")),
  ] as [RequestAuth?])
  func `a stored setting comes back from its draft as it was`(auth: RequestAuth?) {
    #expect(RequestAuthDraft(auth).auth == auth)
  }

  @Test
  func `what was typed under one type is kept while another is picked`() {
    var draft = RequestAuthDraft(.bearer(token: "{{token}}"))
    draft.kind = .basic
    draft.username = "admin"
    #expect(draft.auth == .basic(username: "admin", password: ""))

    draft.kind = .bearer
    #expect(draft.auth == .bearer(token: "{{token}}"))

    draft.kind = .inherit
    #expect(draft.auth == nil)
  }

  @Test
  func `a type with a blank field is incomplete, and still a setting`() {
    var draft = RequestAuthDraft()
    #expect(!draft.isIncomplete)

    draft.kind = .bearer
    #expect(draft.isIncomplete)
    #expect(draft.auth == .bearer(token: ""))

    draft.token = "{{token}}"
    #expect(!draft.isIncomplete)

    draft.kind = .none
    #expect(!draft.isIncomplete)
  }

  @Test
  func `a credential written out is one the Space would share`() {
    var draft = RequestAuthDraft(.bearer(token: "abc123"))
    #expect(draft.sharesCredential)
    draft.token = "{{token}}"
    #expect(!draft.sharesCredential)

    draft = RequestAuthDraft(.basic(username: "admin", password: ""))
    #expect(!draft.sharesCredential)
    draft.password = "pw"
    #expect(draft.sharesCredential)

    draft = RequestAuthDraft(.apiKey(name: "X-API-Key", value: "k", placement: .query))
    #expect(draft.sharesCredential)
    draft.kind = .none
    #expect(!draft.sharesCredential)

    draft = RequestAuthDraft(.oauth2(.init(tokenURL: "https://a.test/token", clientID: "lens")))
    #expect(!draft.sharesCredential)
    draft.oauth2.clientSecret = "s3cret"
    #expect(draft.sharesCredential)
    draft.oauth2.clientSecret = "{{secret}}"
    #expect(!draft.sharesCredential)
  }

  @Test
  func `an OAuth 2_0 setting whose token no variable can hold can't be written`() {
    var setting = RequestAuth.OAuth2(tokenURL: "https://a.test/token", clientID: "lens", tokenVariable: " my token ")
    var draft = RequestAuthDraft(.oauth2(setting))
    #expect(draft.invalidTokenVariable == "my token")
    #expect(draft.writable == nil)

    setting.tokenVariable = "my_token"
    draft.oauth2 = setting
    #expect(draft.invalidTokenVariable == nil)
    #expect(draft.writable == .some(.oauth2(setting)))

    draft.oauth2.tokenVariable = "my token"
    draft.kind = .bearer
    #expect(draft.invalidTokenVariable == nil)
  }

  @Test
  func `a login in the browser starts with the address Lens waits at`() {
    var draft = RequestAuthDraft(.oauth2(.init(tokenURL: "https://a.test/token", clientID: "lens")))
    draft.grant = .authorizationCode
    #expect(draft.oauth2.redirectURL == RequestAuth.OAuth2.defaultRedirectURL)
    #expect(draft.isIncomplete)
    draft.oauth2.authURL = "https://a.test/authorize"
    #expect(!draft.isIncomplete)

    draft.oauth2.redirectURL = "http://localhost:3000/cb"
    draft.grant = .clientCredentials
    #expect(draft.auth == .oauth2(.init(tokenURL: "https://a.test/token", clientID: "lens")))
    draft.grant = .authorizationCode
    #expect(draft.oauth2.redirectURL == "http://localhost:3000/cb")
  }

  @Test
  func `a redirect URL Lens can't wait at is said, and saved all the same`() {
    var draft = RequestAuthDraft(.oauth2(.init(
      grant: .authorizationCode,
      authURL: "https://a.test/authorize",
      tokenURL: "https://a.test/token",
      redirectURL: "https://app.test/callback",
      clientID: "lens",
    )))
    #expect(draft.hasInvalidRedirectURL)
    #expect(draft.writable == .some(.oauth2(draft.oauth2)))
    draft.grant = .clientCredentials
    #expect(!draft.hasInvalidRedirectURL)
    draft.grant = .authorizationCode
    draft.kind = .bearer
    #expect(!draft.hasInvalidRedirectURL)
  }

  @Test
  func `an API key named as a header Lens sets itself can't be written`() {
    var draft = RequestAuthDraft(.apiKey(name: " host ", value: "x", placement: .header))
    #expect(draft.reservedHeaderName == "host")
    #expect(draft.writable == nil)

    draft.placement = .query
    #expect(draft.reservedHeaderName == nil)
    #expect(draft.writable == .some(.apiKey(name: " host ", value: "x", placement: .query)))

    #expect(RequestAuthDraft().writable == .some(nil))
    #expect(EffectiveAuth(auth: .apiKey(name: "Host", value: "x", placement: .header)).header == nil)
  }

  private let backoffice: UUID = .init()

  @Test
  func `a request goes with its own setting, or the nearest collection's`() {
    let inherited = InheritedAuth(auth: .bearer(token: "{{token}}"), collectionID: backoffice)

    let own = EffectiveAuth(own: RequestAuth.none, inherited: inherited, ownHeaderNames: [])
    #expect(own == EffectiveAuth(auth: RequestAuth.none))

    let taken = EffectiveAuth(own: nil, inherited: inherited, ownHeaderNames: [])
    #expect(taken == EffectiveAuth(auth: .bearer(token: "{{token}}"), collectionID: backoffice))

    #expect(EffectiveAuth(own: nil, inherited: nil, ownHeaderNames: ["Authorization"]) == nil)
  }

  @Test
  func `a header written nearer is sent instead of the one the setting makes`() {
    let inherited = InheritedAuth(auth: .bearer(token: "{{token}}"), collectionID: backoffice)

    #expect(EffectiveAuth(own: nil, inherited: inherited, ownHeaderNames: ["authorization"])?.isReplacedByHeader == true)
    #expect(EffectiveAuth(own: .basic(username: "a", password: ""), inherited: nil, ownHeaderNames: [" Authorization"])?
      .isReplacedByHeader == true)
    var replaced = inherited
    replaced.isReplacedByHeader = true
    #expect(EffectiveAuth(own: nil, inherited: replaced, ownHeaderNames: [])?.isReplacedByHeader == true)
    let query = EffectiveAuth(
      own: .apiKey(name: "Authorization", value: "k", placement: .query),
      inherited: nil,
      ownHeaderNames: ["Authorization"],
    )
    #expect(query?.isReplacedByHeader == false)
  }

  @Test
  func `the header a setting makes is shown as written`() {
    #expect(EffectiveAuth(auth: .bearer(token: " {{token}} ")).header?.name == "Authorization")
    #expect(EffectiveAuth(auth: .bearer(token: " {{token}} ")).header?.value == "Bearer {{token}}")
    let basic = EffectiveAuth(auth: .basic(username: "{{user}}", password: "{{password}}")).header
    #expect(basic?.name == "Authorization")
    #expect(basic?.value == nil)
    let oauth2 = RequestAuth.OAuth2(tokenURL: "https://a.test/token", clientID: "lens")
    #expect(EffectiveAuth(auth: .oauth2(oauth2)).header?.name == "Authorization")
    #expect(EffectiveAuth(auth: .oauth2(oauth2)).header?.value == "Bearer {{access_token}}")
    let key = EffectiveAuth(auth: .apiKey(name: " X-API-Key ", value: "{{key}}", placement: .header)).header
    #expect(key?.name == "X-API-Key")
    #expect(key?.value == "{{key}}")

    #expect(EffectiveAuth(auth: RequestAuth.none).header == nil)
    #expect(EffectiveAuth(auth: .bearer(token: "")).header == nil)
    #expect(EffectiveAuth(auth: .apiKey(name: "api_key", value: "k", placement: .query)).header == nil)
  }

  @Test
  func `a token is asked for only while the request goes with a complete OAuth 2_0 setting`() {
    let setting = RequestAuth.OAuth2(tokenURL: "https://a.test/token", clientID: "lens")
    #expect(EffectiveAuth(auth: .oauth2(setting)).oauth2 == setting)
    #expect(EffectiveAuth(auth: .oauth2(setting), isReplacedByHeader: true).oauth2 == nil)
    #expect(EffectiveAuth(auth: .oauth2(.init(tokenURL: "https://a.test/token"))).oauth2 == nil)
    #expect(EffectiveAuth(auth: .bearer(token: "{{token}}")).oauth2 == nil)
  }

  @Test
  func `the setting's header replaces a row of that name from further out`() {
    let bearer = EffectiveAuth(auth: .bearer(token: "{{token}}"))
    #expect(bearer.replaces(header: "authorization"))
    #expect(!bearer.replaces(header: "X-Tenant"))

    #expect(!EffectiveAuth(auth: .bearer(token: "{{token}}"), isReplacedByHeader: true).replaces(header: "Authorization"))
    #expect(!EffectiveAuth(auth: .bearer(token: "")).replaces(header: "Authorization"))
    #expect(!EffectiveAuth(auth: RequestAuth.none).replaces(header: "Authorization"))
  }

  @Test
  func `an API key in the query names the item it adds, unless the address has it`() {
    let key = EffectiveAuth(auth: .apiKey(name: "api_key", value: "{{key}}", placement: .query))

    #expect(key.queryName(addedTo: "https://api.example.com/users") == "api_key")
    #expect(key.queryName(addedTo: "https://api.example.com/users?page=2#top") == "api_key")
    #expect(key.queryName(addedTo: "https://api.example.com/users?api_key=mine") == nil)
    #expect(key.queryName(addedTo: "https://api.example.com/users#api_key=x") == "api_key")
    #expect(EffectiveAuth(auth: .apiKey(name: "X-API-Key", value: "k", placement: .header))
      .queryName(addedTo: "https://api.example.com/users") == nil)
    #expect(EffectiveAuth(auth: .apiKey(name: "api_key", value: "", placement: .query))
      .queryName(addedTo: "https://api.example.com/users") == nil)
  }
}
