import CustomDump
import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine
import SQLiteData
import Testing
import WorkspaceStoreClient
@testable import Lens

struct CollectionRequestImportTests {
  private func postman(_ items: String) throws -> CollectionImport {
    try CollectionImport(Data(#"{"info":{"name":"Shop"},"item":[\#(items)]}"#.utf8))
  }

  @Test
  func `structured URL and form`() throws {
    let file = try postman(#"""
      {"name":"Search","request":{"method":"post",
        "url":{"protocol":"https","host":["qa","lens","test"],"port":"8443","path":["orders",":id"],
          "query":[{"key":"q","value":"a&b"},{"key":"q","value":"{{q}}"},{"key":"debug","value":null},
                   {"key":"secret","value":"hidden","disabled":true}],"hash":"results"},
        "body":{"mode":"urlencoded","urlencoded":[{"key":"name","value":"A+B & C"},{"key":"name","value":"{{name}}"},
          {"key":"flag"},{"key":"off","value":"secret","disabled":true}]}}}
      """#)
    let row = try #require(file.plan.folders.first?.requests.first)
    #expect(row.urlString == "https://qa.lens.test:8443/orders/{{id}}?q=a%26b&q={{q}}&debug#results")
    #expect(row.headers.map(\.value) == ["application/x-www-form-urlencoded"])
    #expect(row.body == Data("name=A%2BB+%26+C&name={{name}}&flag=".utf8))
    expectNoDifference(row.unchecked, UncheckedRows(
      parameters: [UncheckedRows.Pair(position: 3, text: "secret=hidden")],
      fields: [UncheckedRows.Pair(position: 3, text: "off=secret")],
    ))
    let resolved = row.resolvingVariables(["id": "42", "q": "red", "name": "Lens"])
    #expect(resolved.urlString == "https://qa.lens.test:8443/orders/42?q=a%26b&q=red&debug#results")
    #expect(resolved.body == Data("name=A%2BB+%26+C&name=Lens&flag=".utf8))
  }

  @Test
  func `raw URL and disabled fields`() throws {
    let file = try postman(#"""
      {"request":{"url":{"raw":"{{base}}/users/:id?q=a%20b#top","variable":[{"key":"id","value":"a/b"}]}}},
      {"request":{"url":{"raw":"https://host/path?token=old&x=y","query":[{"key":"token","disabled":true},{"key":"x","value":"y"}]},
        "body":{"mode":"file","disabled":true}}},
      {"request":{"url":"https://host/path","body":{"mode":"none","raw":"stale"}}}
      """#)
    let rows = try #require(file.plan.folders.first?.requests)
    #expect(rows.map(\.urlString) == ["{{base}}/users/a%2Fb?q=a%20b#top", "https://host/path?x=y", "https://host/path"])
    #expect(rows.allSatisfy { $0.body == nil })
    expectNoDifference(rows.map(\.unchecked), [
      UncheckedRows(),
      UncheckedRows(parameters: [UncheckedRows.Pair(position: 0, text: "token")]),
      UncheckedRows(),
    ])
  }

  @Test
  func `rows switched off keep their places, and empty ones are left out`() throws {
    let file = try postman(#"""
      {"request":{"method":"POST",
        "url":{"raw":"https://host/path","query":[{"key":"","value":"","disabled":true},
          {"key":"q","value":"a b&{{term}}","disabled":true},{"key":"page","value":"1"},{"key":"flag","value":null,"disabled":true}]},
        "header":[{"key":"X-Debug","value":"1","disabled":true},{"key":"","value":"","disabled":true},
          {"key":"Accept","value":"*/*"},{"key":"Content-Type","value":"text/plain","disabled":true}],
        "body":{"mode":"urlencoded","urlencoded":[{"key":"a","value":"x y","enabled":false},{"key":"b","value":"2"}]}}}
      """#)
    let row = try #require(file.plan.folders.first?.requests.first)
    #expect(row.urlString == "https://host/path?page=1")
    #expect(row.headers.map(\.name) == ["Accept", "Content-Type"])
    #expect(row.headers.last?.value == "application/x-www-form-urlencoded")
    #expect(row.body == Data("b=2".utf8))
    expectNoDifference(row.unchecked, UncheckedRows(
      parameters: [
        UncheckedRows.Pair(position: 0, text: "q=a%20b%26{{term}}"),
        UncheckedRows.Pair(position: 2, text: "flag"),
      ],
      headers: [
        UncheckedRows.Header(position: 0, name: "X-Debug", value: "1"),
        UncheckedRows.Header(position: 2, name: "Content-Type", value: "text/plain"),
      ],
      fields: [UncheckedRows.Pair(position: 0, text: "a=x+y")],
    ))
  }

  @Test
  func `multipart skips whole requests with uploads`() throws {
    let file = try postman(#"""
      {"request":{"url":"https://host","body":{"mode":"formdata","formdata":[
        {"key":"title","value":"Hello"},{"key":"unused","type":"file","disabled":true}]}}},
      {"request":{"url":"https://host","body":{"mode":"formdata","formdata":[
        {"key":"title","value":"Hello"},{"key":"image","type":"file","src":"/not/read"}]}}},
      {"request":{"url":"https://host","body":{"mode":"formdata","formdata":[{"key":"bad\r\nkey","value":"x"}]}}}
      """#)
    #expect(file.count == 1)
    #expect(file.skipped == 2)
    let row = try #require(file.plan.folders.first?.requests.first)
    let header = try #require(row.headers.first?.value)
    #expect(header.hasPrefix("multipart/form-data; boundary="))
    let boundary = String(header.dropFirst("multipart/form-data; boundary=".count))
    let text = "--\(boundary)\r\nContent-Disposition: form-data; name=\"title\"\r\n\r\nHello\r\n--\(boundary)--\r\n"
    #expect(row.body == Data(text.utf8))
  }

  @Test
  func `graph QL variables and explicit content type`() throws {
    let file = try postman(#"""
      {"request":{"url":"https://host","header":[{"key":"content-type","value":"application/custom+json"}],
        "body":{"mode":"graphql","graphql":{"query":"query Order { order }","variables":"{\"id\":42}"}}}},
      {"request":{"url":"https://host","body":{"mode":"graphql","graphql":{"query":"query","variables":"{"}}}}
      """#)
    #expect(file.skipped == 1)
    let row = try #require(file.plan.folders.first?.requests.first)
    #expect(row.headers.map(\.value) == ["application/custom+json"])
    let data = try #require(row.body)
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(json["query"] as? String == "query Order { order }")
    #expect(json["variables"] as? [String: Int] == ["id": 42])
  }

  @Test
  func `a number in the variables of graph QL is sent as it is written`() throws {
    let file = try postman(#"""
      {"request":{"url":"https://host","body":{"mode":"graphql","graphql":{"query":"q","variables":"{\"price\":19.99}"}}}}
      """#)
    let body = try #require(file.plan.folders.first?.requests.first?.body)
    #expect(String(decoding: body, as: UTF8.self) == #"{"query":"q","variables":{"price":19.99}}"#)
  }

  @Test
  func `environment scalar values`() throws {
    let file = try CollectionImport(Data(#"""
      {"name":"test","values":[{"key":"page","value":1},{"key":"enabled","value":true},{"key":"off","enabled":false,"value":false},
        {"key":"invalid key","value":"skip"},{"key":"unknown","value":{}},{"id":"other","value":false}]}
      """#.utf8))
    #expect(file.plan.values == ["page": "1", "enabled": "true", "other": "false"])
    #expect(file.skipped == 2)
  }

  @Test
  func `apidog open API request with local references and overrides`() throws {
    let file = try CollectionImport(Data("""
      openapi: 3.1.0
      info: {title: Shop}
      servers: [{url: 'https://qa.lens.test'}]
      paths:
        /orders/{id}:
          parameters:
            - {in: query, name: page, example: 1}
            - {in: header, name: X-Space, required: true}
          post:
            summary: Add order
            servers: [{url: 'https://api.lens.test/v2/'}]
            parameters:
              - {in: query, name: page, schema: {default: 2}}
              - {$ref: '#/components/parameters/Search'}
              - {in: query, name: optional}
              - {in: query, name: enabled, example: false}
            requestBody: {$ref: '#/components/requestBodies/Order'}
      components:
        parameters:
          Search: {in: query, name: q, example: 'a & b'}
        requestBodies:
          Order:
            content:
              application/json:
                examples:
                  sample: {$ref: '#/components/examples/Order'}
        examples:
          Order: {value: {quantity: 3}}
      """.utf8))
    let row = try #require(file.plan.folders.first?.requests.first)
    #expect(file.skipped == 0)
    #expect(row.urlString == "https://api.lens.test/v2/orders/{{id}}?page=2&q=a%20%26%20b&enabled=false")
    #expect(row.headers.map(\.name) == ["X-Space", "Content-Type"])
    #expect(row.headers.map(\.value) == ["{{X-Space}}", "application/json"])
    #expect(row.method == "POST")
    #expect(row.name == "Add order")
    let data = try #require(row.body)
    #expect(try JSONDecoder().decode([String: Int].self, from: data) == ["quantity": 3])
  }

  @Test
  func `relative server and unsupported references`() throws {
    let file = try CollectionImport(Data(#"""
      {"openapi":"3.0.3","paths":{"/orders":{"servers":[{"url":"/v1/"}],"post":{
        "parameters":[{"$ref":"https://qa.lens.test/external"},{"in":"header","name":"X-Test","example":"a\nb"}],
        "requestBody":{"$ref":"#/components/requestBodies/Loop"},
        "responses":{"200":{"content":{"application/json":{"example":{"notARequest":true}}}}}
      }}},"components":{"requestBodies":{"Loop":{"$ref":"#/components/requestBodies/Loop"}}}}
      """#.utf8))
    let row = try #require(file.plan.folders.first?.requests.first)
    #expect(row.urlString == "{{baseURL}}/v1/orders")
    #expect(row.headers.isEmpty)
    #expect(row.body == nil)
    #expect(file.skipped == 3)
  }

  @Test
  func `library round trip preserves auth and leaves environment inactive`() throws {
    let file = try CollectionImport(Data(#"""
      {"info":{"name":"Shop"},"variable":[{"key":"base","value":"https://api.lens.test"},{"key":"token","value":"local"}],
       "auth":{"type":"bearer","bearer":[{"key":"token","value":"{{token}}"}]},
       "item":[{"name":"Users","item":[{"name":"Create","request":{"method":"POST","url":"{{base}}/users",
         "body":{"mode":"urlencoded","urlencoded":[{"key":"user","value":"test"},{"key":"role","value":"admin","disabled":true}]}}}]}]}
      """#.utf8))
    let database = try LensDatabase.makeTemporary()
    let space = Space.defaultID
    let original = try #require(file.plan.folders.last?.requests.first)
    _ = try database.write { db in
      try WorkspaceWrites.apply(.importRequests(file.plan, spaceID: space), db: db)
    }
    try database.read { db in
      let row = try #require(try SavedRequest.find(original.id).fetchOne(db))
      let saved = try RepeatableRequest.saved(row, db: db)
      #expect(row.collectionId == file.plan.folders.last?.id)
      #expect(saved.auth == .bearer(token: "{{token}}"))
      #expect(saved.headers == original.headers)
      #expect(saved.body == Data("user=test".utf8))
      expectNoDifference(
        saved.unchecked,
        UncheckedRows(fields: [UncheckedRows.Pair(position: 1, text: "role=admin")]),
      )
      #expect(saved.urlString == "{{base}}/users")
      #expect(try RequestEnvironmentStore.selected(inSpace: space, db: db) == nil)
      let variables = try RequestVariableStore.allVariables(inSpace: space, db: db)
      #expect(variables.count == 2)
      #expect(variables.allSatisfy { $0.isSecret && $0.environmentId != nil })
    }
  }

  @Test
  func `preserves escapes and repeated headers`() throws {
    let file = try postman(#"""
      {"request":{"url":{"raw":"https://host/users/:id?x=a%2Fb&private=1#part",
        "query":[{"key":"x","value":"a%2Fb"},{"key":"private","disabled":true}]},
        "header":"X-Source: https://qa.lens.test\r\nX-Source: two\r\nContent-Type: text/custom",
        "body":{"mode":"raw","raw":"{}","options":{"raw":{"language":"json"}}}}},
      {"request":"https://host/users/:user_id"}
      """#)
    let row = try #require(file.plan.folders.first?.requests.first)
    #expect(row.urlString == "https://host/users/{{id}}?x=a%2Fb#part")
    #expect(row.headers.map(\.value) == ["https://qa.lens.test", "two", "text/custom"])
    #expect(file.plan.folders.first?.requests.last?.urlString == "https://host/users/{{user_id}}")
  }

  @Test
  func `imported templates resolve reserved characters once`() throws {
    let file = try postman(#"""
      {"request":{"method":"POST","url":{"host":"{{base}}","path":["search"],
        "query":[{"key":"q","value":"a%2Fb {{ term }}"},{"key":"q","value":"{{term}}"}]},
        "body":{"mode":"urlencoded","urlencoded":[{"key":"text","value":"a/b {{ term }}"}]}}}
      """#)
    let row = try #require(file.plan.folders.first?.requests.first)
    #expect(row.variableNames == ["base", "term"])
    let sent = row.resolvingVariables(["base": "https://qa.lens.test", "term": "A&B + #"])
    #expect(sent.urlString == "https://qa.lens.test/search?q=a%2Fb%20A%26B%20%2B%20%23&q=A%26B%20%2B%20%23")
    #expect(sent.body == Data("text=a%2Fb+A%26B+%2B+%23".utf8))
    let url = try #require(sent.url)
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
    #expect(items?.map(\.value) == ["a/b A&B + #", "A&B + #"])
    #expect(url.fragment == nil)
  }

  @Test
  func `environment preview only describes local values`() throws {
    let file = try CollectionImport(Data(#"""
      {"name":"Local","values":[{"key":"token","value":"never-display-this"},{"key":"invalid key","value":"skip"}]}
      """#.utf8))
    #expect(file.confirmationTitle == String(localized: "Import environment?"))
    #expect(file.skippedVariables == 1)
    #expect(file.summary
      .contains(
        String(
          localized: "The environment name syncs with this Space. Values stay on this Mac. Select the new environment to use them."
        )
      ))
    #expect(!file.summary.contains(String(localized: "Requests, including credentials in them, sync with this Space.")))
    #expect(!file.summary.contains("never-display-this"))
  }

  @Test
  func `preview distinguishes skipped requests from auth settings`() throws {
    let file = try postman(#"""
      {"request":{"method":"GET","url":"https://qa.lens.test/private","auth":{"type":"oauth2"}}},
      {"request":{"url":"https://qa.lens.test/upload","body":{"mode":"file"}}}
      """#)
    #expect(file.count == 1)
    #expect(file.skippedRequests == 1)
    #expect(file.skippedAuth == 1)
    #expect(file.skipped == 2)
    #expect(file.summary.contains(String(localized: "Requests, including credentials in them, sync with this Space.")))
    #expect(!file.summary.contains("qa.lens.test"))
    #expect(!file.summary
      .contains(
        String(
          localized: "The environment name syncs with this Space. Values stay on this Mac. Select the new environment to use them."
        )
      ))
  }

  @Test
  func `the OAuth 2_0 grants Lens has come in, and another one is skipped`() throws {
    let file = try postman(#"""
      {"request":{"method":"GET","url":"https://qa.lens.test/a","auth":{"type":"oauth2","oauth2":[
        {"key":"grant_type","value":"client_credentials"},{"key":"accessTokenUrl","value":"https://auth.lens.test/token"},
        {"key":"clientId","value":"lens"},{"key":"clientSecret","value":"{{secret}}"},{"key":"scope","value":"read"},
        {"key":"client_authentication","value":"body"}]}}},
      {"request":{"method":"GET","url":"https://qa.lens.test/b","auth":{"type":"oauth2","oauth2":[
        {"key":"grant_type","value":"authorization_code_with_pkce"},{"key":"authUrl","value":"https://auth.lens.test/login"},
        {"key":"accessTokenUrl","value":"https://auth.lens.test/token"},{"key":"clientId","value":"lens"},
        {"key":"redirect_uri","value":"https://oauth.pstmn.io/v1/callback"}]}}},
      {"request":{"method":"GET","url":"https://qa.lens.test/c","auth":{"type":"oauth2","oauth2":[
        {"key":"grant_type","value":"authorization_code"},{"key":"authUrl","value":"https://auth.lens.test/login"},
        {"key":"accessTokenUrl","value":"https://auth.lens.test/token"},{"key":"clientId","value":"lens"},
        {"key":"redirect_uri","value":"http://localhost:3000/cb"}]}}},
      {"request":{"method":"GET","url":"https://qa.lens.test/d","auth":{"type":"oauth2","oauth2":[
        {"key":"grant_type","value":"implicit"},{"key":"clientId","value":"lens"}]}}}
      """#)
    #expect(file.count == 4)
    #expect(file.skippedAuth == 1)
    #expect(file.plan.folders.flatMap(\.requests).map(\.auth) == [
      .oauth2(.init(
        tokenURL: "https://auth.lens.test/token",
        clientID: "lens",
        clientSecret: "{{secret}}",
        scope: "read",
        clientAuthentication: .body,
      )),
      .oauth2(.init(
        grant: .authorizationCode,
        authURL: "https://auth.lens.test/login",
        tokenURL: "https://auth.lens.test/token",
        redirectURL: RequestAuth.OAuth2.defaultRedirectURL,
        clientID: "lens",
      )),
      .oauth2(.init(
        grant: .authorizationCode,
        authURL: "https://auth.lens.test/login",
        tokenURL: "https://auth.lens.test/token",
        redirectURL: "http://localhost:3000/cb",
        clientID: "lens",
      )),
      RequestAuth.none,
    ])
  }

  @Test
  func `skipped paths and fields are not counted as requests`() throws {
    let file = try CollectionImport(Data(#"""
      {"openapi":"3.1.0","paths":{"/missing":{"$ref":"#/unknown"},"/ok":{"get":{"parameters":[{"$ref":"#/unknown"}]}}}}
      """#.utf8))
    #expect(file.count == 1)
    #expect(file.skippedPaths == 1)
    #expect(file.skippedFields == 1)
    #expect(file.skippedRequests == 0)
  }

  @Test
  func `an upload only collection explains why there are no requests`() {
    #expect(throws: CollectionImport.Failure.noUsableRequests) {
      try postman(#"{"request":{"url":"https://qa.lens.test","body":{"mode":"file"}}}"#)
    }
  }
}
