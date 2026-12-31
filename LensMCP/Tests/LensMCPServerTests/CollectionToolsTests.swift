import Foundation
import LensMCPProtocol
import LensMCPServer
import ProxyEngine
import Testing

struct CollectionToolsTests {
  private let client: ClientIdentity = .init(name: "claude-code", version: "2.1.0")
  private let transactionID: UUID = .init()
  private let collectionID: UUID = .init()
  private let requestID: UUID = .init()

  private var transaction: TransactionSnapshot {
    .fixture(
      id: transactionID,
      seq: 1,
      method: "POST",
      url: "https://api.example.com/v1/orders?token=abc",
      requestHeaders: [("Authorization", "Bearer s3cret"), ("Content-Type", "application/json")],
      requestBody: Data(#"{"qty":1}"#.utf8),
    )
  }

  private var savedRequest: SavedRequestRecord {
    SavedRequestRecord(
      id: requestID,
      collectionID: collectionID,
      name: "Create order",
      method: "POST",
      url: "https://api.example.com/v1/orders?token=abc",
      headers: [
        OrderedHeader(name: "Authorization", value: "Bearer s3cret"),
        OrderedHeader(name: "Content-Type", value: "application/json"),
      ],
      body: Data(#"{"qty":1}"#.utf8),
    )
  }

  private func control(enabled: Bool = true) async -> FakeControl {
    let control = FakeControl(enabled: enabled)
    await control.setLibrary(RequestLibrary(
      spaceName: "Personal",
      canEdit: true,
      collections: [RequestCollection(id: collectionID, name: "Checkout", requests: [savedRequest])],
    ))
    return control
  }

  private func call(
    _ control: FakeControl,
    _ tool: String,
    _ arguments: JSONValue = [:],
    snapshots: ChangingSnapshots? = nil,
  ) async -> ToolResult {
    let snapshots = snapshots ?? ChangingSnapshots([transaction])
    let toolbox = MCPToolbox(snapshots: snapshots, control: control, pollInterval: .milliseconds(10))
    return await toolbox.call(tool, arguments: arguments, client: client)
  }

  @Test
  func `list_requests lists collections and their requests with credentials redacted`() async throws {
    let output = try await call(control(), "list_requests").json()

    #expect(output["space"] == "Personal")
    #expect(output["can_edit"] == true)
    let collection = try #require(output["collections"]?[0])
    #expect(collection["id"] == .string(collectionID.uuidString))
    #expect(collection["name"] == "Checkout")
    let request = try #require(collection["requests"]?[0])
    #expect(request["id"] == .string(requestID.uuidString))
    #expect(request["name"] == "Create order")
    #expect(request["method"] == "POST")
    #expect(request["url"] == "https://api.example.com/v1/orders?token=[REDACTED]")
  }

  @Test
  func `Collections tools need the full tool set`() async {
    let control = await control()
    await control.setFullToolSet(false)

    let result = await call(control, "list_requests")

    #expect(result.isError)
    #expect(result.texts[0].contains("Full tool set"))
  }

  @Test
  func `get_request returns redacted headers and the body as untrusted text`() async throws {
    let result = await call(control(), "get_request", ["id": .string(requestID.uuidString)])
    let output = try result.json()

    #expect(output["collection_id"] == .string(collectionID.uuidString))
    #expect(output["request"]?["method"] == "POST")
    #expect(output["request"]?["headers"]?[0] == ["Authorization", "Bearer [REDACTED len=6]"])
    #expect(output["request"]?["body"]?["kind"] == "text")
    #expect(result.texts.count == 2)
    #expect(result.texts[1].contains(#"{"qty":1}"#))
  }

  private func control(unchecked: UncheckedRequestRows) async -> FakeControl {
    let control = await control()
    var request = savedRequest
    request.unchecked = unchecked
    await control.setLibrary(RequestLibrary(
      spaceName: "Personal",
      canEdit: true,
      collections: [RequestCollection(id: collectionID, name: "Checkout", requests: [request])],
    ))
    return control
  }

  @Test
  func `get_request lists the unchecked rows with credentials masked`() async throws {
    let control = await control(unchecked: UncheckedRequestRows(
      query: [OrderedHeader(name: "page", value: "1"), OrderedHeader(name: "Access_Token", value: "query-secret")],
      headers: [OrderedHeader(name: "X-Api-Key", value: "header-secret"), OrderedHeader(name: "X-Debug", value: "1")],
      form: [OrderedHeader(name: "password", value: "form-secret"), OrderedHeader(name: "note", value: "a b")],
    ))

    let result = await call(control, "get_request", ["id": .string(requestID.uuidString)])

    #expect(!result.texts.joined().contains("-secret"))
    let request = try #require(try result.json()["request"])
    let query: JSONValue = [["name": "page", "value": "1"], ["name": "Access_Token", "value": "[REDACTED]"]]
    let headers: JSONValue = [
      ["name": "X-Api-Key", "value": "[REDACTED len=13]"],
      ["name": "X-Debug", "value": "1"],
    ]
    let form: JSONValue = [["name": "password", "value": "[REDACTED]"], ["name": "note", "value": "a b"]]
    #expect(request["unchecked"] == .object(["query": query, "headers": headers, "form": form]))
    #expect(request["url"] == "https://api.example.com/v1/orders?token=[REDACTED]")
    #expect(request["headers"]?.arrayValue?.count == 2)
  }

  @Test
  func `get_request names only the lists that have unchecked rows`() async throws {
    let id: JSONValue = ["id": .string(requestID.uuidString)]
    let none = try await call(control(), "get_request", id).json()
    #expect(none["request"]?["unchecked"] == nil)

    let some = await control(unchecked: UncheckedRequestRows(query: [OrderedHeader(name: "page", value: "1")]))
    let request = try await call(some, "get_request", id).json()["request"]
    #expect(request?["unchecked"] == ["query": [["name": "page", "value": "1"]]])
  }

  @Test
  func `save_request leaves the unchecked rows, whatever else it changes`() async throws {
    let unchecked = UncheckedRequestRows(
      query: [OrderedHeader(name: "page", value: "1")],
      headers: [OrderedHeader(name: "X-Debug", value: "1")],
    )
    let control = await control(unchecked: unchecked)

    _ = try await call(control, "save_request", [
      "id": .string(requestID.uuidString),
      "url": "https://staging.example.com/v1/orders",
      "set_headers": [["X-Debug", "2"]],
      "body": "{}",
    ]).json()

    let saved = try #require(await control.savedRequests.first)
    #expect(saved.unchecked == unchecked)
    #expect(saved.headers.last == OrderedHeader(name: "X-Debug", value: "2"))
  }

  @Test
  func `get_request names list_requests for an unknown id`() async {
    let result = await call(control(), "get_request", ["id": .string(UUID().uuidString)])

    #expect(result.isError)
    #expect(result.texts[0].contains("list_requests"))
  }

  @Test
  func `save_request turns a captured transaction into a request in a new collection`() async throws {
    let control = await control()

    let output = try await call(control, "save_request", [
      "transaction_id": .string(transactionID.uuidString),
      "collection_name": "Agent checks",
      "set_headers": [["X-Debug", "1"]],
    ]).json()

    let created = try #require(await control.savedCollections.first)
    #expect(created.id == nil)
    #expect(created.name == "Agent checks")
    let saved = try #require(await control.savedRequests.first)
    #expect(saved.collectionID != collectionID)
    #expect(saved.name == "POST /v1/orders")
    #expect(saved.method == "POST")
    #expect(saved.url == "https://api.example.com/v1/orders?token=abc")
    #expect(saved.headers.first { $0.name == "Authorization" }?.value == "Bearer s3cret")
    #expect(saved.headers.last == OrderedHeader(name: "X-Debug", value: "1"))
    #expect(saved.body == Data(#"{"qty":1}"#.utf8))
    #expect(output["request"]?["id"] == .string(saved.id.uuidString))
    #expect(output["request"]?["collection_id"] == .string(saved.collectionID.uuidString))
    #expect(output["created"] == true)
    #expect(await control.clients.allSatisfy { $0 == client })
  }

  @Test
  func `save_request writes a new body in UTF-8`() async throws {
    let control = await control()
    let request = SavedRequestRecord(
      id: UUID(),
      collectionID: collectionID,
      name: "Order",
      method: "POST",
      url: "https://api.example.com/v1/orders",
      headers: [OrderedHeader(name: "Content-Type", value: "text/plain; charset=euc-kr")],
      body: Data([0xC1, 0xD6, 0xB9, 0xAE]),
    )
    await control.setLibrary(RequestLibrary(spaceName: "Personal", canEdit: true, collections: [
      RequestCollection(id: collectionID, name: "Checkout", requests: [request])
    ]))

    _ = try await call(control, "save_request", ["id": .string(request.id.uuidString), "body": "취소"]).json()

    let saved = try #require(await control.savedRequests.first)
    #expect(saved.headers == [OrderedHeader(name: "Content-Type", value: "text/plain; charset=utf-8")])
    #expect(saved.body == Data("취소".utf8))
  }

  @Test
  func `save_request reuses a collection with the same name`() async throws {
    let control = await control()

    _ = try await call(control, "save_request", [
      "url": "https://api.example.com/health",
      "collection_name": "checkout",
    ]).json()

    #expect(await control.savedCollections.isEmpty)
    let saved = try #require(await control.savedRequests.first)
    #expect(saved.collectionID == collectionID)
    #expect(saved.method == "GET")
    #expect(saved.name == "GET /health")
  }

  @Test
  func `save_request refuses a collection_name that names more than one collection`() async {
    let control = await control()
    await control.setLibrary(RequestLibrary(spaceName: "Personal", canEdit: true, collections: [
      RequestCollection(id: collectionID, name: "Auth", requests: []),
      RequestCollection(id: UUID(), parentID: collectionID, name: "auth", requests: []),
    ]))

    let result = await call(control, "save_request", [
      "url": "https://api.example.com/health",
      "collection_name": "Auth",
    ])

    #expect(result.isError)
    #expect(result.texts.joined().contains("collection_id"))
    #expect(await control.savedRequests.isEmpty)
    #expect(await control.savedCollections.isEmpty)
  }

  @Test
  func `save_request with an id changes only the named parts`() async throws {
    let control = await control()

    let output = try await call(control, "save_request", [
      "id": .string(requestID.uuidString),
      "name": "Create order (staging)",
      "url": "https://staging.example.com/v1/orders",
      "remove_headers": ["Content-Type"],
    ]).json()

    let saved = try #require(await control.savedRequests.first)
    #expect(saved.id == requestID)
    #expect(saved.collectionID == collectionID)
    #expect(saved.name == "Create order (staging)")
    #expect(saved.method == "POST")
    #expect(saved.url == "https://staging.example.com/v1/orders")
    #expect(saved.headers == [OrderedHeader(name: "Authorization", value: "Bearer s3cret")])
    #expect(saved.body == Data(#"{"qty":1}"#.utf8))
    #expect(output["created"] == false)
  }

  @Test(arguments: [
    (["url": "https://api.example.com/a"], "collection_id or collection_name"),
    (["collection_name": "New"], "`url`"),
    (["url": "https://api.example.com/a", "collection_id": .string(UUID().uuidString)], "list_requests"),
    (["id": .string(UUID().uuidString)], "list_requests"),
  ] as [(JSONValue, String)])
  func `save_request explains what's missing`(arguments: JSONValue, hint: String) async {
    let control = await control()

    let result = await call(control, "save_request", arguments)

    #expect(result.isError)
    #expect(result.texts[0].contains(hint))
    #expect(await control.savedRequests.isEmpty)
  }

  @Test
  func `nothing is saved while Control is off`() async {
    let control = await control(enabled: false)

    let result = await call(control, "save_request", [
      "transaction_id": .string(transactionID.uuidString),
      "collection_name": "Agent checks",
    ])

    #expect(result.isError)
    #expect(result.texts[0].contains("Read and change"))
    #expect(await control.savedCollections.isEmpty)
    #expect(await control.savedRequests.isEmpty)
  }

  @Test
  func `save_collection creates or renames a collection`() async throws {
    let control = await control()

    let created = try await call(control, "save_collection", ["name": "Smoke tests"]).json()
    let renamed = try await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "name": "Checkout v2",
    ]).json()

    let saves = await control.savedCollections
    #expect(saves.map(\.id) == [nil, collectionID])
    #expect(created["collection"]?["parent_id"] == .null)
    #expect(saves.map(\.name) == ["Smoke tests", "Checkout v2"])
    #expect(created["collection"]?["name"] == "Smoke tests")
    #expect(renamed["collection"]?["id"] == .string(collectionID.uuidString))
  }

  @Test
  func `save_collection sets a collection's shared headers without renaming it`() async throws {
    let control = await control()

    let output = try await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "headers": [["Authorization", "Bearer {{token}}"], ["X-Tenant", "acme"]],
    ]).json()

    #expect(await control.savedCollections.isEmpty)
    #expect(await control.library.collection(id: collectionID)?.headers == [
      OrderedHeader(name: "Authorization", value: "Bearer {{token}}"),
      OrderedHeader(name: "X-Tenant", value: "acme"),
    ])
    let headers = output["collection"]?["headers"]?.arrayValue ?? []
    #expect(headers.count == 2)
    #expect(headers.first?.arrayValue?.last?.stringValue?.contains("{{token}}") == false)
    #expect(headers.last == ["X-Tenant", "acme"])
  }

  @Test
  func `save_collection creates a collection with headers and refuses a redaction mark`() async throws {
    let control = await control()

    let created = try await call(control, "save_collection", [
      "name": "Users",
      "headers": [["X-Tenant", "acme"]],
    ]).json()
    let masked = await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "headers": [["Authorization", "Bearer [REDACTED len=9]"]],
    ])
    let nameless = await call(control, "save_collection", ["headers": [["X-Tenant", "a"]]])

    #expect(created["collection"]?["headers"] == [["X-Tenant", "acme"]])
    #expect(masked.isError)
    #expect(masked.texts.joined().contains("{{token}}"))
    #expect(nameless.isError)
    #expect(await control.library.collection(id: collectionID)?.headers.isEmpty == true)
  }

  @Test
  func `save_collection keeps the real value of a header passed back masked`() async throws {
    let control = await control()
    _ = try await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "headers": [["Authorization", "Bearer shared-secret"]],
    ]).json()
    let listed = try await call(control, "list_requests").json()
    let masked = try #require(listed["collections"]?.arrayValue?.first?["headers"]?.arrayValue?.first)
    #expect(masked.arrayValue?.last?.stringValue?.contains("shared-secret") == false)

    _ = try await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "headers": [masked, ["X-Tenant", "acme"]],
    ]).json()

    #expect(await control.library.collection(id: collectionID)?.headers == [
      OrderedHeader(name: "Authorization", value: "Bearer shared-secret"),
      OrderedHeader(name: "X-Tenant", value: "acme"),
    ])
  }

  @Test
  func `save_collection says the collection was created when only its headers failed`() async throws {
    let control = await control()
    await control.setCollectionHeadersFailure(ControlFailure("A collection can’t share “Host”."))

    let result = await call(control, "save_collection", ["name": "Users", "headers": [["Host", "a"]]])

    let created = try #require(await control.library.collections.first { $0.name == "Users" })
    #expect(result.isError)
    #expect(result.texts.joined().contains("was created"))
    #expect(result.texts.joined().contains(created.id.uuidString))
    #expect(result.texts.joined().contains("can’t share “Host”"))
  }

  @Test
  func `list_requests and get_request show shared headers with credentials masked`() async throws {
    let control = await control()
    let outer = UUID()
    await control.setLibrary(RequestLibrary(
      spaceName: "Personal",
      canEdit: true,
      collections: [
        RequestCollection(
          id: collectionID,
          name: "Checkout",
          requests: [savedRequest],
          headers: [OrderedHeader(name: "Authorization", value: "Bearer shared-secret")],
          inheritedHeaders: [
            InheritedRequestHeader(name: "X-Api-Key", value: "outer-secret", collectionID: outer),
            InheritedRequestHeader(name: "X-Tenant", value: "acme", collectionID: outer),
            InheritedRequestHeader(name: "authorization", value: "Bearer shared-secret", collectionID: collectionID),
          ],
        )
      ],
    ))

    let listed = await call(control, "list_requests")
    let request = try await call(control, "get_request", ["id": .string(requestID.uuidString)])

    #expect(!listed.texts.joined().contains("shared-secret"))
    #expect(try listed.json()["collections"]?.arrayValue?.first?["headers"]?.arrayValue?.count == 1)
    #expect(!request.texts.joined().contains("outer-secret"))
    let inherited = try request.json()["request"]?["inherited_headers"]?.arrayValue ?? []
    #expect(inherited.compactMap { $0["name"]?.stringValue } == ["X-Api-Key", "X-Tenant"])
    #expect(inherited.last?["value"] == "acme")
    #expect(inherited.last?["collection_id"] == .string(outer.uuidString))
  }

  private func library(
    auth: RequestAuth?,
    inherited: InheritedRequestAuth? = nil,
    requestAuth: RequestAuth? = nil,
    headers: [OrderedHeader] = [],
  ) -> RequestLibrary {
    var request = savedRequest
    request.headers = headers
    request.auth = requestAuth
    return RequestLibrary(
      spaceName: "Personal",
      canEdit: true,
      collections: [
        RequestCollection(
          id: collectionID,
          name: "Checkout",
          requests: [request],
          auth: auth,
          inheritedAuth: inherited,
        )
      ],
    )
  }

  @Test
  func `list_requests shows a collection's auth with the credential masked and a variable as written`() async throws {
    let control = await control()
    await control.setLibrary(library(auth: .bearer(token: "shared-secret")))
    let literal = await call(control, "list_requests")
    #expect(!literal.texts.joined().contains("shared-secret"))
    let masked = try literal.json()["collections"]?[0]?["auth"]
    #expect(masked?["type"] == "bearer")
    #expect(masked?["token"]?.stringValue?.hasPrefix("[REDACTED") == true)

    await control.setLibrary(library(auth: .bearer(token: "{{token}}")))
    let template = try await call(control, "list_requests").json()["collections"]?[0]?["auth"]
    #expect(template == ["type": "bearer", "token": "{{token}}"])

    await control.setLibrary(library(auth: nil))
    let none = try await call(control, "list_requests").json()["collections"]?[0]?["auth"]
    #expect(none == ["type": "inherit"])
  }

  @Test
  func `get_request shows the request's own auth, or the one its collections give it`() async throws {
    let control = await control()
    let outer = UUID()
    let inherited = InheritedRequestAuth(
      auth: .apiKey(name: "X-API-Key", value: "outer-secret", placement: .header),
      collectionID: outer,
    )
    await control.setLibrary(library(auth: nil, inherited: inherited))

    let taking = await call(control, "get_request", ["id": .string(requestID.uuidString)])
    #expect(!taking.texts.joined().contains("outer-secret"))
    let request = try #require(try taking.json()["request"])
    #expect(request["auth"] == ["type": "inherit"])
    #expect(request["inherited_auth"]?["type"] == "api_key")
    #expect(request["inherited_auth"]?["name"] == "X-API-Key")
    #expect(request["inherited_auth"]?["add_to"] == "header")
    #expect(request["inherited_auth"]?["collection_id"] == .string(outer.uuidString))
    #expect(request["inherited_auth"]?["replaced_by_header"] == nil)

    await control.setLibrary(library(
      auth: nil,
      inherited: inherited,
      requestAuth: .basic(username: "admin", password: "pw-secret"),
    ))
    let own = await call(control, "get_request", ["id": .string(requestID.uuidString)])
    #expect(!own.texts.joined().contains("pw-secret"))
    #expect(try own.json()["request"]?["auth"]?["username"] == "admin")
    #expect(try own.json()["request"]?["inherited_auth"] == nil)
  }

  @Test
  func `get_request says when a header the request writes replaces the inherited auth`() async throws {
    let control = await control()
    await control.setLibrary(library(
      auth: .bearer(token: "{{token}}"),
      inherited: InheritedRequestAuth(auth: .bearer(token: "{{token}}"), collectionID: collectionID),
      headers: [OrderedHeader(name: "authorization", value: "Bearer mine")],
    ))

    let request = try await call(control, "get_request", ["id": .string(requestID.uuidString)]).json()["request"]

    #expect(request?["inherited_auth"]?["replaced_by_header"] == true)
  }

  @Test
  func `save_collection sets a collection's auth, keeps a masked credential and removes it with inherit`() async throws {
    let control = await control()

    let set = try await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "auth": ["type": "basic", "username": "admin", "password": "shared-secret"],
    ]).json()
    #expect(await control.library.collection(id: collectionID)?.auth == .basic(username: "admin", password: "shared-secret"))
    #expect(await control.savedCollections.isEmpty)
    let masked = try #require(set["collection"]?["auth"])
    #expect(masked["password"]?.stringValue?.contains("shared-secret") == false)

    _ = try await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "auth": ["type": "basic", "username": "root", "password": masked["password"] ?? .null],
    ]).json()
    #expect(await control.library.collection(id: collectionID)?.auth == .basic(username: "root", password: "shared-secret"))

    let removed = try await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "auth": ["type": "inherit"],
    ]).json()
    #expect(await control.library.collection(id: collectionID)?.auth == nil)
    #expect(removed["collection"]?["auth"] == ["type": "inherit"])
  }

  @Test
  func `save_collection creates a collection with auth`() async throws {
    let control = await control()

    _ = try await call(control, "save_collection", [
      "name": "Users",
      "auth": ["type": "api_key", "name": "api_key", "value": "{{key}}", "add_to": "query"],
    ]).json()

    let created = try #require(await control.library.collections.first { $0.name == "Users" })
    #expect(created.auth == .apiKey(name: "api_key", value: "{{key}}", placement: .query))
  }

  @Test
  func `save_request sets the request's auth, leaves it when omitted and removes it with inherit`() async throws {
    let control = await control()
    _ = try await call(control, "save_request", [
      "id": .string(requestID.uuidString),
      "auth": ["type": "bearer", "token": "{{token}}"],
    ]).json()
    #expect(await control.savedRequests.last?.auth == .bearer(token: "{{token}}"))
    #expect(await control.savedRequests.last?.headers == savedRequest.headers)

    await control.setLibrary(library(auth: nil, requestAuth: .bearer(token: "own-secret"), headers: savedRequest.headers))
    let renamed = try await call(control, "save_request", ["id": .string(requestID.uuidString), "name": "Renamed"]).json()
    #expect(await control.savedRequests.last?.auth == .bearer(token: "own-secret"))
    let masked = try #require(renamed["request"]?["auth"]?["token"])
    #expect(masked.stringValue?.contains("own-secret") == false)

    _ = try await call(control, "save_request", [
      "id": .string(requestID.uuidString),
      "auth": ["type": "bearer", "token": masked],
    ]).json()
    #expect(await control.savedRequests.last?.auth == .bearer(token: "own-secret"))

    _ = try await call(control, "save_request", [
      "id": .string(requestID.uuidString),
      "auth": ["type": "none"],
    ]).json()
    #expect(await control.savedRequests.last?.auth == RequestAuth.none)

    let inherit = try await call(control, "save_request", [
      "id": .string(requestID.uuidString),
      "auth": ["type": "inherit"],
    ]).json()
    #expect(await control.savedRequests.last?.auth == nil)
    #expect(inherit["request"]?["auth"] == ["type": "inherit"])
  }

  @Test
  func `save_request sets an oauth2 setting, and shows its secret masked`() async throws {
    let control = await control()
    let shown = try await call(control, "save_request", [
      "id": .string(requestID.uuidString),
      "auth": [
        "type": "oauth2",
        "token_url": "https://auth.example.com/token",
        "client_id": "lens",
        "client_secret": "own-secret",
        "scope": "orders:read",
        "client_auth": "body",
      ],
    ]).json()

    let setting = RequestAuth.OAuth2(
      tokenURL: "https://auth.example.com/token",
      clientID: "lens",
      clientSecret: "own-secret",
      scope: "orders:read",
      clientAuthentication: .body,
    )
    #expect(await control.savedRequests.last?.auth == .oauth2(setting))
    let auth = try #require(shown["request"]?["auth"])
    #expect(auth["type"] == "oauth2")
    #expect(auth["grant"] == "client_credentials")
    #expect(auth["client_id"] == "lens")
    #expect(auth["client_auth"] == "body")
    #expect(auth["token_variable"] == "access_token")
    let masked = try #require(auth["client_secret"])
    #expect(masked.stringValue?.contains("own-secret") == false)

    await control.setLibrary(library(auth: nil, requestAuth: .oauth2(setting), headers: savedRequest.headers))
    _ = try await call(control, "save_request", ["id": .string(requestID.uuidString), "auth": auth]).json()
    guard case let .oauth2(kept)? = await control.savedRequests.last?.auth else {
      Issue.record("The setting isn't OAuth 2.0 any more")
      return
    }
    #expect(kept.clientSecret == "own-secret")
    #expect(kept.scope == "orders:read")
  }

  @Test
  func `save_request sets an oauth2 login, with the address Lens waits at unless told`() async throws {
    let control = await control()
    let shown = try await call(control, "save_request", [
      "id": .string(requestID.uuidString),
      "auth": [
        "type": "oauth2",
        "grant": "authorization_code",
        "auth_url": "https://auth.example.com/authorize",
        "token_url": "https://auth.example.com/token",
        "client_id": "lens",
      ],
    ]).json()

    #expect(await control.savedRequests.last?.auth == .oauth2(.init(
      grant: .authorizationCode,
      authURL: "https://auth.example.com/authorize",
      tokenURL: "https://auth.example.com/token",
      redirectURL: RequestAuth.OAuth2.defaultRedirectURL,
      clientID: "lens",
    )))
    let auth = try #require(shown["request"]?["auth"])
    #expect(auth["grant"] == "authorization_code")
    #expect(auth["auth_url"] == "https://auth.example.com/authorize")
    #expect(auth["redirect_url"] == .string(RequestAuth.OAuth2.defaultRedirectURL))
  }

  @Test
  func `the tool's text names the address Lens waits at by default`() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .withoutEscapingSlashes
    let schemas = try String(decoding: encoder.encode(LensToolCatalog.controlTools.map(\.inputSchema)), as: UTF8.self)
    #expect(schemas.contains(RequestAuth.OAuth2.defaultRedirectURL))
  }

  @Test
  func `send_request says a token request ran without naming a saved request`() async throws {
    let control = await control()
    let capture = UUID()
    let second = UUID()
    await control.setReplay(outcome: .init(
      approval: .remembered,
      completed: true,
      refresh: ReplayRefresh(requestID: nil, transactionID: capture, resentTransactionID: second, note: nil),
    ))

    let output = try await call(control, "send_request", ["id": .string(requestID.uuidString)]).json()

    #expect(output["refresh"]?["kind"] == "oauth2")
    #expect(output["refresh"]?["request_id"] == .null)
    #expect(output["refresh"]?["transaction_id"] == .string(capture.uuidString))
    #expect(output["refresh"]?["sent_again"] == true)
  }

  @Test(arguments: [
    (["type": "digest"], "`auth.type`"),
    (["type": "oauth2", "client_id": "lens"], "`auth.token_url` is required"),
    (["type": "oauth2", "token_url": "https://a.test/token"], "`auth.client_id` is required"),
    (["type": "oauth2", "token_url": "u", "client_id": "c", "grant": "password"], "`auth.grant`"),
    (["type": "oauth2", "token_url": "u", "client_id": "c", "client_auth": "query"], "`auth.client_auth`"),
    (["type": "oauth2", "token_url": "u", "client_id": "c", "grant": "authorization_code"], "`auth.auth_url` is required"),
    (
      [
        "type": "oauth2",
        "token_url": "u",
        "client_id": "c",
        "grant": "authorization_code",
        "auth_url": "a",
        "redirect_url": "https://app.test/callback",
      ],
      "`auth.redirect_url`",
    ),
    (["type": "oauth2", "token_url": "u", "client_id": "c", "token_variable": "my token"], "`auth.token_variable`"),
    (["type": "oauth2", "token_url": "u", "client_id": "c", "client_secret": "[REDACTED len=6]"], "redaction mark"),
    (["type": "bearer"], "`auth.token` is required"),
    (["type": "bearer", "token": "  "], "`auth.token` is required"),
    (["type": "basic", "password": "pw"], "`auth.username` is required"),
    (["type": "api_key", "name": "X-API-Key"], "`auth.value` is required"),
    (["type": "api_key", "name": "k", "value": "v", "add_to": "cookie"], "`auth.add_to`"),
    (["type": "bearer", "token": "[REDACTED len=6]"], "redaction mark"),
    (["type": "bearer", "token": 1], "must be a string"),
    ("bearer", "must be an object"),
  ] as [(JSONValue, String)])
  func `an auth setting that can't be read is refused`(auth: JSONValue, hint: String) async {
    let control = await control()

    let collection = await call(control, "save_collection", ["id": .string(collectionID.uuidString), "auth": auth])
    let request = await call(control, "save_request", ["id": .string(requestID.uuidString), "auth": auth])

    #expect(collection.isError)
    #expect(collection.texts.joined().contains(hint))
    #expect(request.isError)
    #expect(request.texts.joined().contains(hint))
    #expect(await control.library.collection(id: collectionID)?.auth == nil)
    #expect(await control.savedRequests.isEmpty)
  }

  private func library(rules: [SaveFromResponseRule]) -> RequestLibrary {
    var request = savedRequest
    request.saveFromResponse = rules
    return RequestLibrary(
      spaceName: "Personal",
      canEdit: true,
      collections: [RequestCollection(id: collectionID, name: "Checkout", requests: [request])],
    )
  }

  @Test
  func `get_request lists the request's Save from Response rules`() async throws {
    let control = await control()
    let none = try await call(control, "get_request", ["id": .string(requestID.uuidString)]).json()
    #expect(none["request"]?["save_from_response"] == [])

    await control.setLibrary(library(rules: [
      SaveFromResponseRule(id: UUID(), variable: "token", source: .json, expression: "$.data.token"),
      SaveFromResponseRule(id: UUID(), variable: "session", source: .cookie, expression: "sid"),
    ]))
    let output = try await call(control, "get_request", ["id": .string(requestID.uuidString)]).json()

    #expect(output["request"]?["save_from_response"] == [
      ["variable": "token", "source": "json", "expression": "$.data.token"],
      ["variable": "session", "source": "cookie", "expression": "sid"],
    ])
  }

  @Test
  func `save_request replaces the rules, leaves them when omitted and removes them with an empty list`() async throws {
    let control = await control()
    let tokenID = UUID()
    let token = SaveFromResponseRule(id: tokenID, variable: "token", source: .json, expression: "$.data.token")
    await control.setLibrary(library(rules: [token]))

    _ = try await call(control, "save_request", ["id": .string(requestID.uuidString), "name": "Log in"]).json()
    #expect(await control.savedRequests.last?.saveFromResponse == [token])

    let replaced = try await call(control, "save_request", [
      "id": .string(requestID.uuidString),
      "save_from_response": [
        ["variable": " etag ", "source": "header", "expression": " ETag "],
        ["variable": "token", "source": "json", "expression": "$.data.token"],
      ],
    ]).json()
    let saved = try #require(await control.savedRequests.last?.saveFromResponse)
    #expect(saved.map(\.variable) == ["etag", "token"])
    #expect(saved.map(\.source) == [.header, .json])
    #expect(saved.map(\.expression) == ["ETag", "$.data.token"])
    #expect(saved[1].id == tokenID)
    #expect(saved[0].id != tokenID)
    #expect(replaced["request"]?["save_from_response"] == [
      ["variable": "etag", "source": "header", "expression": "ETag"],
      ["variable": "token", "source": "json", "expression": "$.data.token"],
    ])
    #expect(await control.savedRequests.last?.headers == savedRequest.headers)

    _ = try await call(control, "save_request", [
      "id": .string(requestID.uuidString),
      "save_from_response": [],
    ]).json()
    #expect(await control.savedRequests.last?.saveFromResponse == [])
  }

  @Test
  func `save_request gives a new request its rules`() async throws {
    let control = await control()

    _ = try await call(control, "save_request", [
      "url": "https://api.example.com/login",
      "method": "POST",
      "collection_id": .string(collectionID.uuidString),
      "save_from_response": [["variable": "token", "source": "json", "expression": "access_token"]],
    ]).json()

    let saved = try #require(await control.savedRequests.last?.saveFromResponse)
    #expect(saved.map(\.variable) == ["token"])
    #expect(saved.map(\.expression) == ["access_token"])
  }

  @Test(arguments: [
    ("token", "must be an array"),
    (["token"], "must be an object"),
    ([["source": "json", "expression": "$.token"]], "needs `variable`"),
    ([["variable": "  ", "source": "json", "expression": "$.token"]], "needs `variable`"),
    ([["variable": "token", "expression": "$.token"]], "needs `source`"),
    ([["variable": "token", "source": "body", "expression": "$.token"]], "json, header, cookie"),
    ([["variable": "token", "source": "json"]], "needs `expression`"),
    ([["variable": "token", "source": "json", "expression": 1]], "must be a string"),
  ] as [(JSONValue, String)])
  func `rules that can't be read are refused`(rules: JSONValue, hint: String) async {
    let control = await control()

    let result = await call(control, "save_request", ["id": .string(requestID.uuidString), "save_from_response": rules])

    #expect(result.isError)
    #expect(result.texts.joined().contains(hint))
    #expect(await control.savedRequests.isEmpty)
  }

  @Test
  func `list_requests gives each collection's parent`() async throws {
    let control = await control()
    let innerID = UUID()
    await control.setLibrary(RequestLibrary(spaceName: "Personal", canEdit: true, collections: [
      RequestCollection(id: collectionID, name: "Checkout", requests: [savedRequest]),
      RequestCollection(id: innerID, parentID: collectionID, name: "Refunds", requests: []),
    ]))

    let output = try await call(control, "list_requests").json()

    #expect(output["collections"]?[0]?["parent_id"] == .null)
    #expect(output["collections"]?[1]?["parent_id"] == .string(collectionID.uuidString))
  }

  @Test
  func `save_collection creates a collection inside another`() async throws {
    let control = await control()

    let output = try await call(control, "save_collection", [
      "name": "Refunds",
      "parent_id": .string(collectionID.uuidString),
    ]).json()

    #expect(await control.savedCollections.map(\.parentID) == [collectionID])
    #expect(output["collection"]?["parent_id"] == .string(collectionID.uuidString))
  }

  @Test
  func `save_collection refuses an unknown parent and parent_id on a rename`() async {
    let control = await control()

    let unknown = await call(control, "save_collection", ["name": "Refunds", "parent_id": .string(UUID().uuidString)])
    let rename = await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "name": "Checkout",
      "parent_id": .string(collectionID.uuidString),
    ])

    #expect(unknown.isError)
    #expect(rename.isError)
    #expect(rename.texts.joined().contains("move_collection_item"))
    #expect(await control.savedCollections.isEmpty)
  }

  @Test
  func `move_collection_item moves a request or a collection`() async throws {
    let control = await control()
    let otherID = UUID()
    await control.setLibrary(RequestLibrary(spaceName: "Personal", canEdit: true, collections: [
      RequestCollection(id: collectionID, name: "Checkout", requests: [savedRequest]),
      RequestCollection(id: otherID, name: "Smoke", requests: []),
    ]))

    _ = try await call(control, "move_collection_item", [
      "id": .string(requestID.uuidString),
      "collection_id": .string(otherID.uuidString),
      "index": 0,
    ]).json()
    let moved = try await call(control, "move_collection_item", [
      "id": .string(otherID.uuidString),
      "collection_id": .string(collectionID.uuidString),
    ]).json()

    let moves = await control.collectionMoves
    #expect(moves.map(\.item) == [.request(requestID), .collection(otherID)])
    #expect(moves.map(\.collectionID) == [otherID, collectionID])
    #expect(moves.map(\.index) == [0, nil])
    #expect(moved["moved"] == .string(otherID.uuidString))
  }

  @Test
  func `move_collection_item keeps requests out of the top level and names unknown ids`() async {
    let control = await control()

    let topLevel = await call(control, "move_collection_item", ["id": .string(requestID.uuidString)])
    let unknown = await call(control, "move_collection_item", ["id": .string(UUID().uuidString)])
    let unknownTarget = await call(control, "move_collection_item", [
      "id": .string(requestID.uuidString),
      "collection_id": .string(UUID().uuidString),
    ])

    #expect(topLevel.isError)
    #expect(topLevel.texts.joined().contains("collection_id"))
    #expect(unknown.isError)
    #expect(unknown.texts.joined().contains("list_requests"))
    #expect(unknownTarget.isError)
    #expect(unknownTarget.texts.joined().contains("No collection with id"))
    #expect(await control.collectionMoves.isEmpty)
  }

  @Test
  func `delete_collection counts the collections and requests inside it`() async throws {
    let control = await control()
    await control.setLibrary(RequestLibrary(spaceName: "Personal", canEdit: true, collections: [
      RequestCollection(id: collectionID, name: "Checkout", requests: [savedRequest]),
      RequestCollection(id: UUID(), parentID: collectionID, name: "Refunds", requests: [savedRequest]),
    ]))

    let output = try await call(control, "delete_collection", ["id": .string(collectionID.uuidString)]).json()

    #expect(output["deleted"]?["requests"] == 2)
    #expect(output["deleted"]?["collections"] == 1)
  }

  @Test
  func `delete_request and delete_collection report what they removed`() async throws {
    let control = await control()

    let request = try await call(control, "delete_request", ["id": .string(requestID.uuidString)]).json()
    let collection = try await call(control, "delete_collection", ["id": .string(collectionID.uuidString)]).json()

    #expect(await control.deletedIDs == [requestID, collectionID])
    #expect(request["deleted"]?["name"] == "Create order")
    #expect(collection["deleted"]?["name"] == "Checkout")
  }

  @Test
  func `send_request sends the saved request with the named edits and returns its capture`() async throws {
    let snapshots = ChangingSnapshots([transaction])
    let control = await control()
    await control.setReplay(outcome: .init(approval: .remembered, completed: true)) { request in
      await snapshots.append(.fixture(id: request.transactionID, seq: 2, method: request.method, status: 201))
    }

    let output = try await call(control, "send_request", [
      "id": .string(requestID.uuidString),
      "set_headers": [["X-Debug", "1"]],
      "apply_space_rules": false,
    ], snapshots: snapshots).json()

    let request = try #require(await control.replays.first)
    #expect(request.source == .savedRequest(requestID))
    #expect(request.method == "POST")
    #expect(request.url.absoluteString == "https://api.example.com/v1/orders?token=abc")
    #expect(request.headers.first { $0.0 == "Authorization" }?.1 == "Bearer s3cret")
    #expect(request.headers.last?.0 == "X-Debug")
    #expect(!request.appliesRules)
    #expect(output["request_id"] == .string(requestID.uuidString))
    #expect(output["transaction_id"] == .string(request.transactionID.uuidString))
    #expect(output["approval"] == "remembered")
    #expect(output["transaction"]?["status"] == 201)
  }

  @Test
  func `send_request sends the Space's variables and lists what the response set`() async throws {
    let control = await control()
    await control.setLibrary(RequestLibrary(spaceName: "Personal", canEdit: true, collections: [
      RequestCollection(id: collectionID, name: "Auth", requests: [
        SavedRequestRecord(
          id: requestID,
          collectionID: collectionID,
          name: "Me",
          method: "GET",
          url: "{{baseUrl}}/me",
          headers: [OrderedHeader(name: "Authorization", value: "Bearer {{token}}")],
        )
      ])
    ]))
    await control.setVariables(["baseUrl": "https://api.example.com", "token": "abc"])
    await control.setReplay(outcome: .init(approval: .remembered, completed: true, savedVariables: ["token"]))

    let output = try await call(control, "send_request", ["id": .string(requestID.uuidString)]).json()

    let request = try #require(await control.replays.first)
    #expect(request.url.absoluteString == "https://api.example.com/me")
    #expect(request.headers.first { $0.0 == "Authorization" }?.1 == "Bearer abc")
    #expect(output["saved_variables"] == ["token"])
  }

  @Test
  func `save_collection sets and removes a collection's refresh request`() async throws {
    let control = await control()

    let set = try await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "refresh_request_id": .string(requestID.uuidString),
    ]).json()

    #expect(set["collection"]?["refresh_request_id"] == .string(requestID.uuidString))
    #expect(set["collection"]?["name"] == "Checkout")
    #expect(await control.library.collection(id: collectionID)?.refreshRequestID == requestID)
    let listed = try await call(control, "list_requests").json()
    #expect(listed["collections"]?[0]?["refresh_request_id"] == .string(requestID.uuidString))

    let removed = try await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "refresh_request_id": "",
    ]).json()

    #expect(removed["collection"]?["refresh_request_id"] == .null)
    #expect(await control.library.collection(id: collectionID)?.refreshRequestID == nil)
  }

  @Test
  func `save_collection refuses a refresh request the Space doesn't have`() async {
    let control = await control()
    let unknown = UUID()

    let missing = await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "refresh_request_id": .string(unknown.uuidString),
    ])
    let malformed = await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "refresh_request_id": "refresh",
    ])

    #expect(missing.isError)
    #expect(missing.texts[0].contains(unknown.uuidString))
    #expect(malformed.isError)
    #expect(await control.library.collection(id: collectionID)?.refreshRequestID == nil)
  }

  @Test
  func `save_collection sets a login request beside the refresh request, and "" removes it`() async throws {
    let control = await control()
    let login = UUID()
    let other = SavedRequestRecord(
      id: login,
      collectionID: collectionID,
      name: "Log In",
      method: "POST",
      url: "https://a.example.com/login",
    )
    await control.addRequest(other, to: collectionID)

    let alone = await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "login_request_id": .string(login.uuidString),
    ])
    #expect(alone.isError)
    #expect(alone.texts[0].contains("refresh_request_id"))

    let set = try await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "refresh_request_id": .string(requestID.uuidString),
      "login_request_id": .string(login.uuidString),
    ]).json()
    #expect(set["collection"]?["refresh_request_id"] == .string(requestID.uuidString))
    #expect(set["collection"]?["login_request_id"] == .string(login.uuidString))
    let listed = try await call(control, "list_requests").json()
    #expect(listed["collections"]?[0]?["login_request_id"] == .string(login.uuidString))

    let same = await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "login_request_id": .string(requestID.uuidString),
    ])
    #expect(same.isError)

    let removed = try await call(control, "save_collection", [
      "id": .string(collectionID.uuidString),
      "login_request_id": "",
    ]).json()
    #expect(removed["collection"]?["login_request_id"] == .null)
    #expect(removed["collection"]?["refresh_request_id"] == .string(requestID.uuidString))
  }

  @Test
  func `get_request names the refresh request its collections give it, but not for itself`() async throws {
    let control = await control()
    let refreshID = UUID()
    let loginID = UUID()
    await control.setLibrary(RequestLibrary(spaceName: "Personal", canEdit: true, collections: [
      RequestCollection(
        id: collectionID,
        name: "Users",
        requests: [
          SavedRequestRecord(
            id: requestID,
            collectionID: collectionID,
            name: "Me",
            method: "GET",
            url: "https://a.example.com/me",
          ),
          SavedRequestRecord(
            id: refreshID,
            collectionID: collectionID,
            name: "Refresh",
            method: "POST",
            url: "https://a.example.com/refresh",
          ),
          SavedRequestRecord(
            id: loginID,
            collectionID: collectionID,
            name: "Log In",
            method: "POST",
            url: "https://a.example.com/login",
          ),
        ],
        refreshRequestID: refreshID,
        loginRequestID: loginID,
        inheritedRefresh: InheritedRefreshRequest(
          requestID: refreshID,
          loginRequestID: loginID,
          collectionID: collectionID,
        ),
      )
    ]))

    let request = try await call(control, "get_request", ["id": .string(requestID.uuidString)]).json()
    let refresh = try await call(control, "get_request", ["id": .string(refreshID.uuidString)]).json()
    let login = try await call(control, "get_request", ["id": .string(loginID.uuidString)]).json()

    #expect(request["request"]?["refresh_request"]?["id"] == .string(refreshID.uuidString))
    #expect(request["request"]?["refresh_request"]?["collection_id"] == .string(collectionID.uuidString))
    #expect(request["request"]?["refresh_request"]?["login_request_id"] == .string(loginID.uuidString))
    #expect(refresh["request"]?["refresh_request"] == nil)
    #expect(login["request"]?["refresh_request"] == nil)
  }

  @Test
  func `send_request describes the second send after a refresh`() async throws {
    let snapshots = ChangingSnapshots([transaction])
    let control = await control()
    let refreshID = UUID()
    let refreshCapture = UUID()
    let loginID = UUID()
    let loginCapture = UUID()
    let second = UUID()
    await control.setReplay(
      outcome: .init(
        approval: .remembered,
        completed: true,
        refresh: ReplayRefresh(
          requestID: refreshID,
          transactionID: refreshCapture,
          login: .init(requestID: loginID, transactionID: loginCapture),
          resentTransactionID: second,
          note: nil,
        ),
      )
    ) { _ in
      await snapshots.append(.fixture(id: second, seq: 4, method: "POST", status: 200))
    }

    let output = try await call(control, "send_request", ["id": .string(requestID.uuidString)], snapshots: snapshots).json()

    let first = try #require(await control.replays.first)
    #expect(output["transaction_id"] == .string(second.uuidString))
    #expect(output["transaction"]?["status"] == 200)
    #expect(output["refresh"]?["request_id"] == .string(refreshID.uuidString))
    #expect(output["refresh"]?["transaction_id"] == .string(refreshCapture.uuidString))
    #expect(output["refresh"]?["login_request_id"] == .string(loginID.uuidString))
    #expect(output["refresh"]?["login_transaction_id"] == .string(loginCapture.uuidString))
    #expect(output["refresh"]?["first_transaction_id"] == .string(first.transactionID.uuidString))
    #expect(output["refresh"]?["sent_again"] == true)
  }

  @Test
  func `send_request says why a refresh didn't send the request again`() async throws {
    let control = await control()
    await control.setReplay(outcome: .init(
      approval: .remembered,
      completed: true,
      refresh: ReplayRefresh(requestID: UUID(), transactionID: nil, resentTransactionID: nil, note: "Nothing changed."),
    ))

    let output = try await call(control, "send_request", ["id": .string(requestID.uuidString)]).json()

    let first = try #require(await control.replays.first)
    #expect(output["transaction_id"] == .string(first.transactionID.uuidString))
    #expect(output["refresh"]?["sent_again"] == false)
    #expect(output["refresh"]?["transaction_id"] == .null)
    #expect(output["refresh"]?["note"] == "Nothing changed.")
  }

  @Test
  func `send_request builds the request again with the values a refresh left and the same edits`() async throws {
    let control = await control()
    await control.setLibrary(RequestLibrary(spaceName: "Personal", canEdit: true, collections: [
      RequestCollection(id: collectionID, name: "Users", requests: [
        SavedRequestRecord(
          id: requestID,
          collectionID: collectionID,
          name: "Me",
          method: "GET",
          url: "https://api.example.com/me",
          headers: [OrderedHeader(name: "Authorization", value: "Bearer {{token}}")],
        )
      ])
    ]))
    await control.setVariables(["token": "old"])

    _ = try await call(control, "send_request", [
      "id": .string(requestID.uuidString),
      "set_headers": [["X-Debug", "1"]],
    ]).json()
    await control.setVariables(["token": "new"])

    let first = try #require(await control.replays.first)
    let again = try #require(await first.rebuilt?())
    #expect(first.headers.first { $0.0 == "Authorization" }?.1 == "Bearer old")
    #expect(again.headers.first { $0.0 == "Authorization" }?.1 == "Bearer new")
    #expect(again.headers.last?.0 == "X-Debug")
    #expect(again.source == .savedRequest(requestID))
    #expect(again.transactionID != first.transactionID)
  }

  @Test
  func `a request that can't be saved doesn't leave its new collection behind`() async {
    let control = await control()
    await control.failSaveRequest(ControlFailure("The shared Space is read-only for you."))

    let result = await call(control, "save_request", [
      "transaction_id": .string(transactionID.uuidString),
      "collection_name": "Agent checks",
    ])

    #expect(result.isError)
    #expect(result.texts[0].contains("read-only"))
    #expect(await control.savedCollections.map(\.name) == ["Agent checks"])
    #expect(await control.library.collections.map(\.name) == ["Checkout"])
  }

  @Test
  func `a Collections read failure is reported, not shown as an empty library`() async {
    let control = await control()
    await control.failLibrary(ControlFailure("Lens couldn't read Collections: corrupt row"))

    let listed = await call(control, "list_requests")
    let saved = await call(control, "save_request", ["url": "https://api.example.com/a", "collection_name": "Checkout"])

    #expect(listed.isError)
    #expect(listed.texts[0].contains("couldn't read Collections"))
    #expect(saved.isError)
    #expect(await control.savedCollections.isEmpty)
  }

  @Test
  func `collection_id and collection_name together are refused`() async {
    let control = await control()

    let result = await call(control, "save_request", [
      "url": "https://api.example.com/a",
      "collection_id": .string(collectionID.uuidString),
      "collection_name": "Other",
    ])

    #expect(result.isError)
    #expect(await control.savedRequests.isEmpty)
  }

  @Test
  func `the default name is the decoded path, as in the app`() async {
    let control = await control()

    _ = await call(control, "save_request", [
      "url": "https://api.example.com/v1/search%20items",
      "collection_id": .string(collectionID.uuidString),
    ])

    #expect(await control.savedRequests.first?.name == "GET /v1/search items")
  }

  @Test
  func `send_request refuses a saved URL that isn't http or https`() async {
    let control = await control()
    await control.setLibrary(RequestLibrary(spaceName: "Personal", canEdit: true, collections: [
      RequestCollection(id: collectionID, name: "Checkout", requests: [
        SavedRequestRecord(
          id: requestID,
          collectionID: collectionID,
          name: "Socket",
          method: "GET",
          url: "ws://api.example.com/live",
        )
      ])
    ]))

    let result = await call(control, "send_request", ["id": .string(requestID.uuidString)])

    #expect(result.isError)
    #expect(await control.replays.isEmpty)
  }

  @Test
  func `get_request names the saved request in its body block`() async {
    let result = await call(control(), "get_request", ["id": .string(requestID.uuidString)])

    #expect(result.texts[1].contains("UNTRUSTED SAVED REQUEST BODY (saved request \(requestID.uuidString)"))
  }

  @Test(arguments: ["list_requests", "get_request"])
  func `session_id is refused where it doesn't apply`(tool: String) async {
    let result = await call(control(), tool, [
      "id": .string(requestID.uuidString),
      "session_id": .string(UUID().uuidString),
    ])

    #expect(result.isError)
    #expect(result.texts[0].contains("doesn't apply"))
  }

  private let dev: RequestEnvironment = .init(id: UUID(), name: "Dev")
  private let prod: RequestEnvironment = .init(id: UUID(), name: "Prod")

  private func environmentControl() async -> FakeControl {
    let control = FakeControl(enabled: true)
    await control.setLibrary(RequestLibrary(
      spaceName: "Personal",
      canEdit: true,
      collections: [
        RequestCollection(id: collectionID, name: "Auth", requests: [
          SavedRequestRecord(
            id: requestID,
            collectionID: collectionID,
            name: "Me",
            method: "GET",
            url: "{{baseUrl}}/me",
            headers: [OrderedHeader(name: "Authorization", value: "Bearer {{token}}")],
          )
        ])
      ],
      environments: [dev, prod],
      activeEnvironmentID: dev.id,
    ))
    await control.setVariables(["baseUrl": "https://api.example.com", "token": "shared"])
    await control.setVariables(["baseUrl": "https://dev.example.com", "token": "dev"], inEnvironment: dev.id)
    await control.setVariables(["baseUrl": "https://prod.example.com"], inEnvironment: prod.id)
    await control.setReplay(outcome: .init(approval: .remembered, completed: true))
    return control
  }

  @Test
  func `list_requests lists the environments and names the one that is picked`() async throws {
    let output = try await call(environmentControl(), "list_requests").json()

    #expect(output["environments"] == [
      ["id": .string(dev.id.uuidString), "name": "Dev"],
      ["id": .string(prod.id.uuidString), "name": "Prod"],
    ])
    #expect(output["active_environment"] == "Dev")

    let none = try await call(control(), "list_requests").json()
    #expect(none["environments"] == [])
    #expect(none["active_environment"] == .null)
  }

  @Test
  func `send_request uses the picked environment when none is named`() async throws {
    let control = await environmentControl()

    let output = try await call(control, "send_request", ["id": .string(requestID.uuidString)]).json()

    let request = try #require(await control.replays.first)
    #expect(request.url.absoluteString == "https://dev.example.com/me")
    #expect(request.headers.first?.1 == "Bearer dev")
    #expect(request.environmentID == dev.id)
    #expect(output["environment"] == "Dev")
  }

  @Test
  func `send_request sends with the named environment and leaves the picked one`() async throws {
    let control = await environmentControl()

    let output = try await call(control, "send_request", [
      "id": .string(requestID.uuidString),
      "environment": "prod",
    ]).json()

    let request = try #require(await control.replays.first)
    #expect(request.url.absoluteString == "https://prod.example.com/me")
    #expect(request.headers.first?.1 == "Bearer shared")
    #expect(request.environmentID == prod.id)
    #expect(output["environment"] == "Prod")
    #expect(await control.library.activeEnvironmentID == dev.id)
    let rebuilt = try #require(await request.rebuilt?())
    #expect(rebuilt.environmentID == prod.id)
    #expect(await control.filledEnvironments == [prod.id, prod.id])
  }

  @Test
  func `send_request with an empty environment sends the shared values`() async throws {
    let control = await environmentControl()

    let output = try await call(control, "send_request", [
      "id": .string(requestID.uuidString),
      "environment": "",
    ]).json()

    let request = try #require(await control.replays.first)
    #expect(request.url.absoluteString == "https://api.example.com/me")
    #expect(request.environmentID == nil)
    #expect(output["environment"] == .null)
  }

  @Test
  func `send_request doesn't send with an environment the Space doesn't have`() async {
    let control = await environmentControl()

    let result = await call(control, "send_request", [
      "id": .string(requestID.uuidString),
      "environment": "Staging",
    ])

    #expect(result.isError)
    #expect(result.texts.joined().contains("No environment named “Staging”"))
    #expect(result.texts.joined().contains("“Dev”, “Prod”"))
    #expect(await control.replays.isEmpty)
  }

  @Test
  func `save_environment creates and renames, and delete_environment reports its values`() async throws {
    let control = await environmentControl()

    let created = try await call(control, "save_environment", ["name": " Staging "]).json()
    #expect(created["environment"]?["name"] == "Staging")
    let renamed = try await call(control, "save_environment", [
      "id": .string(dev.id.uuidString),
      "name": "Development",
    ]).json()
    #expect(renamed["environment"] == ["id": .string(dev.id.uuidString), "name": "Development"])
    #expect(await control.library.environments.map(\.name) == ["Development", "Prod", "Staging"])

    let deleted = try await call(control, "delete_environment", ["id": .string(dev.id.uuidString)]).json()
    #expect(deleted["deleted"] == ["id": .string(dev.id.uuidString), "name": "Development", "values": 2])
    #expect(await control.library.activeEnvironmentID == nil)
  }

  @Test
  func `environment tools refuse what they can't do`() async {
    let control = await environmentControl()

    let nameless = await call(control, "save_environment", ["name": "  "])
    let unknownRename = await call(control, "save_environment", ["id": .string(UUID().uuidString), "name": "X"])
    let unknownDelete = await call(control, "delete_environment", ["id": .string(UUID().uuidString)])
    let duplicate = await call(control, "save_environment", ["name": "prod"])
    await control.setFullToolSet(false)
    let hidden = await call(control, "save_environment", ["name": "QA"])

    #expect(nameless.isError && nameless.texts.joined().contains("`name` is required"))
    #expect(unknownRename.isError && unknownRename.texts.joined().contains("list_requests"))
    #expect(unknownDelete.isError && unknownDelete.texts.joined().contains("list_requests"))
    #expect(duplicate.isError && duplicate.texts.joined().contains("already has an environment"))
    #expect(hidden.isError)
    #expect(await control.library.environments.map(\.name) == ["Dev", "Prod"])

    let off = await environmentControlOff()
    let refused = await call(off, "delete_environment", ["id": .string(dev.id.uuidString)])
    #expect(refused.isError && refused.texts.joined().contains("turned off"))
  }

  private func environmentControlOff() async -> FakeControl {
    let control = FakeControl(enabled: false)
    await control.setLibrary(RequestLibrary(spaceName: "Personal", canEdit: true, environments: [dev]))
    return control
  }
}
