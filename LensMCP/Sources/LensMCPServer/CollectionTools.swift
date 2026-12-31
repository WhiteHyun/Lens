import Foundation
import LensMCPProtocol
import ProxyEngine

extension MCPToolbox {
  func listRequests() async throws(ToolFailure) -> ToolResult {
    guard let control else { throw ToolFailure(message: Self.noControlMessage) }
    let library = try await Self.library(control)
    let redactor = await Redactor(policy: snapshots.redaction())
    let output: JSONValue = [
      "space": .string(library.spaceName),
      "can_edit": .bool(library.canEdit),
      "environments": .array(library.environments.map(Self.json)),
      "active_environment": library.activeEnvironment.map { .string($0.name) } ?? .null,
      "collections": .array(library.collections.map { collection in
        [
          "id": .string(collection.id.uuidString),
          "parent_id": collection.parentID.map { .string($0.uuidString) } ?? .null,
          "name": .string(collection.name),
          "headers": Self.pairs(collection.headers, redactor: redactor),
          "auth": .object(Self.json(collection.auth, redactor: redactor)),
          "refresh_request_id": collection.refreshRequestID.map { .string($0.uuidString) } ?? .null,
          "login_request_id": collection.loginRequestID.map { .string($0.uuidString) } ?? .null,
          "requests": .array(collection.requests.map { Self.summary($0, redactor: redactor) }),
        ]
      }),
      "note": .string(
        "get_request shows a request's headers and body; send_request sends it through Lens. "
          + "A collection's headers go out with every request in it and in the collections inside it. "
          + "auth is the collection's auth setting: its requests go with it unless a nearer collection or the "
          + "request has its own (inherit: it has none and uses the collection's above). "
          + "refresh_request_id is the saved request Lens sends when one of them gets a 401, before sending it again; "
          + "login_request_id is the one it sends next when that brings no new value. "
          + "active_environment is the environment send_request fills variables from (null: only the shared "
          + "values); pass environment to send_request to use another one for that send."
      ),
    ]
    return ToolResult(texts: [output.encoded()])
  }

  func getRequest(_ arguments: ToolArguments) async throws(ToolFailure) -> ToolResult {
    guard let control else { throw ToolFailure(message: Self.noControlMessage) }
    let id = try arguments.uuid("id", describing: "a saved request id from list_requests")
    let offset = try arguments.int("body_offset", in: 0 ... Int.max, default: 0)
    let maxBytes = try arguments.int("max_body_bytes", in: 1 ... 524_288, default: 32768)
    let request = try await Self.savedRequest(id, in: Self.library(control))
    let redaction = await snapshots.redaction()
    let redactor = Redactor(policy: redaction)

    let headers = request.headers.map { ($0.name, $0.value) }
    var renderer = BodyRenderer(label: "REQUEST", transactionID: id, offset: offset, maxBytes: maxBytes, captureLimit: .max)
    renderer.owner = "saved request"
    renderer.origin = "SAVED"
    let body = renderer.render(request.body, headers: headers, include: true)
    var summary = Self.fields(request, redactor: redactor)
    summary["headers"] = .array(headers.map { name, value in
      [.string(name), .string(redactor.headerValue(name: name, value: value))]
    })
    let unchecked = Self.json(request.unchecked, redactor: redactor)
    if !unchecked.isEmpty {
      summary["unchecked"] = .object(unchecked)
    }
    let library = await (try? Self.library(control))
    let inherited = library?.collection(id: request.collectionID)?.inheritedHeaders ?? []
    summary["inherited_headers"] = .array(
      inherited
        .filter { row in !headers.contains { $0.0.caseInsensitiveCompare(row.name) == .orderedSame } }
        .map { row in
          [
            "name": .string(row.name),
            "value": .string(redactor.headerValue(name: row.name, value: row.value)),
            "collection_id": .string(row.collectionID.uuidString),
          ]
        }
    )
    summary["auth"] = .object(Self.json(request.auth, redactor: redactor))
    if request.auth == nil, let inheritedAuth = library?.collection(id: request.collectionID)?.inheritedAuth {
      var setting = Self.json(inheritedAuth.auth, redactor: redactor)
      setting["collection_id"] = .string(inheritedAuth.collectionID.uuidString)
      let named = inheritedAuth.auth.headerName.map { name in
        headers.contains { $0.0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(name) == .orderedSame }
      }
      if inheritedAuth.isReplacedByHeader || named == true {
        setting["replaced_by_header"] = true
      }
      summary["inherited_auth"] = .object(setting)
    }
    let isForRefreshing = library?.collections.contains {
      $0.refreshRequestID == request.id || $0.loginRequestID == request.id
    } ?? false
    if let refresh = library?.collection(id: request.collectionID)?.inheritedRefresh, !isForRefreshing {
      var described: [String: JSONValue] = [
        "id": .string(refresh.requestID.uuidString),
        "collection_id": .string(refresh.collectionID.uuidString),
      ]
      if let login = refresh.loginRequestID {
        described["login_request_id"] = .string(login.uuidString)
      }
      summary["refresh_request"] = .object(described)
    }
    summary["save_from_response"] = Self.json(request.saveFromResponse)
    summary["body"] = body.meta
    let output: JSONValue = [
      "notice": .string(Self.untrustedNotice + " " + Self.redactionNote(redaction)),
      "collection_id": .string(request.collectionID.uuidString),
      "request": .object(summary),
    ]
    return ToolResult(texts: [output.encoded()] + body.blocks)
  }

  func saveRequest(
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    let id = try arguments.uuid(optional: "id", describing: "a saved request id from list_requests")
    let transactionID = try arguments.uuid(optional: "transaction_id", describing: "a transaction id from list_transactions")
    let collectionID = try arguments.uuid(optional: "collection_id", describing: "a collection id from list_requests")
    let collectionName = try arguments.string("collection_name")?.trimmingCharacters(in: .whitespacesAndNewlines)
    let name = try arguments.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines)
    let line = try RequestLineEdits(arguments)
    let message = try MessageEdits(arguments)
    let redactor = await Redactor(policy: snapshots.redaction())
    guard id == nil || transactionID == nil else {
      throw ToolFailure(message: "Pass either `id` (change a saved request) or `transaction_id` (save a capture), not both.")
    }
    guard collectionID == nil || collectionName == nil else {
      throw ToolFailure(message: "Pass either `collection_id` or `collection_name`, not both.")
    }
    guard await control.isControlEnabled() else { throw ToolFailure(message: Self.controlOffMessage) }

    let library = try await Self.library(control)
    var request: SavedRequestRecord
    if let id {
      request = try Self.savedRequest(id, in: library)
    } else if let transactionID {
      guard let source = await snapshots.snapshot().transactions.first(where: { $0.id == transactionID }) else {
        throw ToolFailure(message: "No captured transaction with id \(transactionID.uuidString). Call list_transactions.")
      }
      guard !source.isWebSocket else {
        throw ToolFailure(message: "WebSocket connections can't be saved as requests.")
      }
      request = SavedRequestRecord(
        id: UUID(),
        collectionID: UUID(),
        name: "",
        method: source.method,
        url: source.url.absoluteString,
        headers: source.requestHeaders.map { OrderedHeader(name: $0, value: $1) },
        body: source.requestBody,
      )
    } else {
      guard line.url != nil else {
        throw ToolFailure(message: "`url` is required for a new request, unless you pass `transaction_id`.")
      }
      request = SavedRequestRecord(id: UUID(), collectionID: UUID(), name: "", method: "GET", url: "")
    }

    if let edit = try arguments.auth("auth", keeping: request.auth, redactor: redactor) {
      request.auth = edit.auth
    }
    if let rules = try arguments.saveFromResponse("save_from_response", keeping: request.saveFromResponse) {
      request.saveFromResponse = rules
    }
    let requestLine = try line.apply(method: request.method, url: request.url)
    let edited = message.apply(
      headers: request.headers.map { ($0.name, $0.value) },
      body: request.body,
      keepsCharset: false,
    )
    request.method = requestLine.method
    request.url = requestLine.url
    request.headers = edited.headers.map { OrderedHeader(name: $0, value: $1) }
    request.body = edited.body
    if let name, !name.isEmpty {
      request.name = name
    } else if request.name.isEmpty {
      let path = URLComponents(string: request.url)?.path ?? ""
      request.name = "\(request.method) \(path.isEmpty ? "/" : path)"
    }

    var createdCollectionID: UUID?
    if let collectionID {
      guard library.collection(id: collectionID) != nil else {
        throw ToolFailure(message: "No collection with id \(collectionID.uuidString). Call list_requests.")
      }
      request.collectionID = collectionID
    } else if let collectionName, !collectionName.isEmpty {
      let matches = library.collections.filter { $0.name.caseInsensitiveCompare(collectionName) == .orderedSame }
      if matches.count > 1 {
        let ids = matches.map(\.id.uuidString).joined(separator: ", ")
        throw ToolFailure(
          message: "\(matches.count) collections are named “\(collectionName)” (\(ids)). Pass collection_id instead."
        )
      }
      if let existing = matches.first {
        request.collectionID = existing.id
      } else {
        let created = try await Self.perform { () async throws(ControlFailure) in
          try await control.saveCollection(id: nil, name: collectionName, parentID: nil, client: client)
        }
        request.collectionID = created.id
        createdCollectionID = created.id
      }
    } else if id == nil {
      throw ToolFailure(
        message: "Pass collection_id or collection_name (a new or existing collection) for the new request."
      )
    }

    let saved: SavedRequestRecord
    do {
      saved = try await control.saveRequest(request, client: client)
    } catch {
      if let createdCollectionID {
        _ = try? await control.deleteCollection(id: createdCollectionID, client: client)
      }
      throw ToolFailure(message: error.message)
    }
    var summary = Self.fields(saved, redactor: redactor)
    summary["auth"] = .object(Self.json(saved.auth, redactor: redactor))
    summary["save_from_response"] = Self.json(saved.saveFromResponse)
    return [
      "created": .bool(id == nil),
      "request": .object(summary),
      "removed_content_encoding": .bool(edited.removedContentEncoding),
    ]
  }

  func saveCollection(
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    let id = try arguments.uuid(optional: "id", describing: "a collection id from list_requests")
    let parentID = try arguments.uuid(optional: "parent_id", describing: "a collection id from list_requests")
    let typedName = try arguments.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines)
    let typedHeaders = try arguments.headers("headers")
    let typedRefresh = try Self.requestToSet("refresh_request_id", in: arguments)
    let typedLogin = try Self.requestToSet("login_request_id", in: arguments)
    let hasAuth = try arguments.object("auth") != nil
    let hasSetting = typedHeaders != nil || typedRefresh != nil || typedLogin != nil || hasAuth
    guard typedName?.isEmpty == false || (id != nil && hasSetting) else {
      throw ToolFailure(
        message: "`name` is required, unless you pass `id` with `headers`, `auth`, `refresh_request_id` "
          + "or `login_request_id`."
      )
    }
    guard id == nil || parentID == nil else {
      throw ToolFailure(message: "`parent_id` applies to a new collection. Move an existing one with move_collection_item.")
    }
    guard await control.isControlEnabled() else { throw ToolFailure(message: Self.controlOffMessage) }
    let library = try await Self.library(control)
    for known in [id, parentID].compactMap(\.self) where library.collection(id: known) == nil {
      throw ToolFailure(message: "No collection with id \(known.uuidString). Call list_requests.")
    }
    for known in [typedRefresh, typedLogin].compactMap({ $0 ?? nil }) where library.request(id: known) == nil {
      throw ToolFailure(message: "No saved request with id \(known.uuidString) in this Space. Call list_requests.")
    }
    var collection = id.flatMap(library.collection(id:))
    if let login = typedLogin ?? nil {
      guard let refresh = typedRefresh ?? collection?.refreshRequestID else {
        throw ToolFailure(message: "`login_request_id` needs a refresh request: set `refresh_request_id` too.")
      }
      guard refresh != login else {
        throw ToolFailure(message: "`login_request_id` must be another request than `refresh_request_id`.")
      }
    }
    let redactor = await Redactor(policy: snapshots.redaction())
    var headers: [OrderedHeader]?
    if let typedHeaders {
      headers = try Self.unmasked(typedHeaders, keeping: collection?.headers ?? [], redactor: redactor)
    }
    let typedAuth = try arguments.auth("auth", keeping: collection?.auth, redactor: redactor)
    var done: String?
    if let name = typedName, !name.isEmpty, collection?.name != name {
      collection = try await Self.perform { () async throws(ControlFailure) in
        try await control.saveCollection(id: id, name: name, parentID: parentID, client: client)
      }
      done = id == nil ? "created" : "renamed"
    }
    if let headers, let target = collection {
      do throws(ToolFailure) {
        collection = try await Self.perform { () async throws(ControlFailure) in
          try await control.setCollectionHeaders(id: target.id, headers: headers, client: client)
        }
      } catch {
        guard let done else { throw error }
        throw ToolFailure(
          message: "The collection “\(target.name)” (id \(target.id.uuidString)) was \(done), "
            + "but its headers were not set: \(error.message) "
            + "Call save_collection with this id and `headers` to set them."
        )
      }
    }
    if let typedAuth, let target = collection, target.auth != typedAuth.auth {
      do throws(ToolFailure) {
        collection = try await Self.perform { () async throws(ControlFailure) in
          try await control.setCollectionAuth(id: target.id, auth: typedAuth.auth, client: client)
        }
      } catch {
        guard let done else { throw error }
        throw ToolFailure(
          message: "The collection “\(target.name)” (id \(target.id.uuidString)) was \(done), "
            + "but its auth was not set: \(error.message) "
            + "Call save_collection with this id and `auth` to set it."
        )
      }
    }
    if let typedRefresh, let target = collection, target.refreshRequestID != typedRefresh {
      do throws(ToolFailure) {
        collection = try await Self.perform { () async throws(ControlFailure) in
          try await control.setCollectionRefresh(id: target.id, requestID: typedRefresh, client: client)
        }
      } catch {
        guard let done else { throw error }
        throw ToolFailure(
          message: "The collection “\(target.name)” (id \(target.id.uuidString)) was \(done), "
            + "but its refresh request was not set: \(error.message) "
            + "Call save_collection with this id and `refresh_request_id` to set it."
        )
      }
    }
    if let typedLogin, let target = collection, target.loginRequestID != typedLogin {
      do throws(ToolFailure) {
        collection = try await Self.perform { () async throws(ControlFailure) in
          try await control.setCollectionLogin(id: target.id, requestID: typedLogin, client: client)
        }
      } catch {
        guard done != nil || typedRefresh != nil else { throw error }
        throw ToolFailure(
          message: "The collection “\(target.name)” (id \(target.id.uuidString)) was \(done ?? "changed"), "
            + "but its login request was not set: \(error.message) "
            + "Call save_collection with this id and `login_request_id` to set it."
        )
      }
    }
    guard let collection else { throw ToolFailure(message: "`name` is required.") }
    var output = Self.json(collection)
    output["headers"] = Self.pairs(collection.headers, redactor: redactor)
    output["auth"] = .object(Self.json(collection.auth, redactor: redactor))
    output["refresh_request_id"] = collection.refreshRequestID.map { .string($0.uuidString) } ?? .null
    output["login_request_id"] = collection.loginRequestID.map { .string($0.uuidString) } ?? .null
    return ["collection": .object(output)]
  }

  private static func requestToSet(_ key: String, in arguments: ToolArguments) throws(ToolFailure) -> UUID?? {
    guard let text = try arguments.string(key)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
    guard !text.isEmpty else { return .some(nil) }
    return try arguments.uuid(key, describing: "a saved request id from list_requests, or \"\"")
  }

  func moveCollectionItem(
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    let id = try arguments.uuid("id", describing: "a saved request or collection id from list_requests")
    let collectionID = try arguments.uuid(optional: "collection_id", describing: "a collection id from list_requests")
    let index = try arguments.optionalInt("index", in: 0 ... Int.max)
    guard await control.isControlEnabled() else { throw ToolFailure(message: Self.controlOffMessage) }
    let library = try await Self.library(control)
    let item: CollectionItemRef
    if library.collection(id: id) != nil {
      item = .collection(id)
    } else if library.request(id: id) != nil {
      guard collectionID != nil else {
        throw ToolFailure(message: "Saved requests sit in a collection. Pass collection_id to say which.")
      }
      item = .request(id)
    } else {
      throw ToolFailure(message: "No saved request or collection with id \(id.uuidString). Call list_requests.")
    }
    if let collectionID, library.collection(id: collectionID) == nil {
      throw ToolFailure(message: "No collection with id \(collectionID.uuidString). Call list_requests.")
    }
    try await Self.perform { () async throws(ControlFailure) in
      try await control.moveCollectionItem(item, toCollection: collectionID, index: index, client: client)
    }
    return [
      "moved": .string(id.uuidString),
      "collection_id": collectionID.map { .string($0.uuidString) } ?? .null,
      "note": .string("Call list_requests to see the new order."),
    ]
  }

  func deleteRequest(
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    let id = try arguments.uuid("id", describing: "a saved request id from list_requests")
    guard await control.isControlEnabled() else { throw ToolFailure(message: Self.controlOffMessage) }
    let deleted = try await Self.perform { () async throws(ControlFailure) in
      try await control.deleteRequest(id: id, client: client)
    }
    let redactor = await Redactor(policy: snapshots.redaction())
    return ["deleted": Self.summary(deleted, redactor: redactor)]
  }

  func deleteCollection(
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    let id = try arguments.uuid("id", describing: "a collection id from list_requests")
    guard await control.isControlEnabled() else { throw ToolFailure(message: Self.controlOffMessage) }
    let deleted = try await Self.perform { () async throws(ControlFailure) in
      try await control.deleteCollection(id: id, client: client)
    }
    return [
      "deleted": [
        "id": .string(deleted.collection.id.uuidString),
        "name": .string(deleted.collection.name),
        "requests": .integer(deleted.requestCount),
        "collections": .integer(deleted.collectionCount),
      ]
    ]
  }

  func sendRequest(
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    let id = try arguments.uuid("id", describing: "a saved request id from list_requests")
    let line = try RequestLineEdits(arguments)
    let message = try MessageEdits(arguments)
    let appliesRules = try arguments.optionalBool("apply_space_rules") ?? true
    let timeout = try arguments.int("timeout_seconds", in: 1 ... 120, default: 30)
    let environmentName = try arguments.string("environment")?.trimmingCharacters(in: .whitespacesAndNewlines)
    guard await control.isControlEnabled() else { throw ToolFailure(message: Self.controlOffMessage) }

    let library = try await Self.library(control)
    let template = try Self.savedRequest(id, in: library)
    let environment = try Self.environment(named: environmentName, in: library)
    let environmentID = environment?.id
    let build: @Sendable () async throws(ToolFailure) -> (request: ReplayRequest, removedContentEncoding: Bool) = {
      () async throws(ToolFailure) in
      let saved = await control.fillingVariables(in: template, environmentID: environmentID)
      let requestLine = try line.apply(method: saved.method, url: saved.url)
      guard
        let url = URL(string: requestLine.url), url.host() != nil,
        ["http", "https"].contains(url.scheme?.lowercased())
      else {
        throw ToolFailure(message: "The saved URL isn't an absolute http or https URL; pass `url`.")
      }
      let edited = message.apply(headers: saved.headers.map { ($0.name, $0.value) }, body: saved.body)
      var request = ReplayRequest(
        source: .savedRequest(id),
        method: requestLine.method,
        url: url,
        headers: edited.headers,
        body: edited.body,
        appliesRules: appliesRules,
        timeout: .seconds(timeout),
      )
      request.environmentID = environmentID
      return (request, edited.removedContentEncoding)
    }
    var (request, removedContentEncoding) = try await build()
    request.rebuilt = { try? await build().request }
    var output = try await send(request, control: control, client: client)
    output["request_id"] = .string(id.uuidString)
    output["removed_content_encoding"] = .bool(removedContentEncoding)
    output["environment"] = environment.map { .string($0.name) } ?? .null
    return .object(output)
  }

  func saveEnvironment(
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    let id = try arguments.uuid(optional: "id", describing: "an environment id from list_requests")
    let name = try arguments.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !name.isEmpty else { throw ToolFailure(message: "`name` is required: what the environment is called.") }
    guard await control.isControlEnabled() else { throw ToolFailure(message: Self.controlOffMessage) }
    if let id, try await Self.library(control).environments.contains(where: { $0.id == id }) == false {
      throw ToolFailure(message: "No environment with id \(id.uuidString). Call list_requests.")
    }
    let saved = try await Self.perform { () async throws(ControlFailure) in
      try await control.saveEnvironment(id: id, name: name, client: client)
    }
    return [
      "environment": Self.json(saved),
      "note": .string(
        "Its values are typed in Lens or set by responses sent with it; no tool reads or writes them. "
          + "Pass environment to send_request to send with it."
      ),
    ]
  }

  func deleteEnvironment(
    _ arguments: ToolArguments,
    control: any LensControlProvider,
    client: ClientIdentity?,
  ) async throws(ToolFailure) -> JSONValue {
    let id = try arguments.uuid("id", describing: "an environment id from list_requests")
    guard await control.isControlEnabled() else { throw ToolFailure(message: Self.controlOffMessage) }
    guard try await Self.library(control).environments.contains(where: { $0.id == id }) else {
      throw ToolFailure(message: "No environment with id \(id.uuidString). Call list_requests.")
    }
    let deleted = try await Self.perform { () async throws(ControlFailure) in
      try await control.deleteEnvironment(id: id, client: client)
    }
    return [
      "deleted": [
        "id": .string(deleted.environment.id.uuidString),
        "name": .string(deleted.environment.name),
        "values": .integer(deleted.valueCount),
      ]
    ]
  }

  private static func json(_ environment: RequestEnvironment) -> JSONValue {
    ["id": .string(environment.id.uuidString), "name": .string(environment.name)]
  }

  private static func environment(
    named name: String?,
    in library: RequestLibrary,
  ) throws(ToolFailure) -> RequestEnvironment? {
    guard let name else { return library.activeEnvironment }
    guard !name.isEmpty else { return nil }
    guard let environment = library.environment(named: name) else {
      let known = library.environments.map { "“\($0.name)”" }.joined(separator: ", ")
      throw ToolFailure(
        message: "No environment named “\(name)” in the Space “\(library.spaceName)”. "
          + (known.isEmpty ? "The Space has no environments." : "It has \(known).")
          + " Pass \"\" to send with no environment."
      )
    }
    return environment
  }

  private static func library(_ control: any LensControlProvider) async throws(ToolFailure) -> RequestLibrary {
    try await perform { () async throws(ControlFailure) in try await control.requestLibrary() }
  }

  private static func savedRequest(_ id: UUID, in library: RequestLibrary) throws(ToolFailure) -> SavedRequestRecord {
    guard let request = library.request(id: id) else {
      throw ToolFailure(
        message: "No saved request with id \(id.uuidString) in the Space “\(library.spaceName)”. Call list_requests."
      )
    }
    return request
  }

  private static func unmasked(
    _ rows: [(String, String)],
    keeping existing: [OrderedHeader],
    redactor: Redactor,
  ) throws(ToolFailure) -> [OrderedHeader] {
    var remaining = existing
    var headers = [OrderedHeader]()
    for (name, value) in rows {
      guard value.contains("[REDACTED") else {
        headers.append(OrderedHeader(name: name, value: value))
        continue
      }
      let kept = remaining.firstIndex {
        $0.name.caseInsensitiveCompare(name) == .orderedSame
          && redactor.headerValue(name: $0.name, value: $0.value) == value
      }
      guard let kept else {
        throw ToolFailure(
          message: "The value of `\(name)` is a redaction mark, not the real value. "
            + "Pass the value itself or a variable such as {{token}}."
        )
      }
      headers.append(OrderedHeader(name: name, value: remaining.remove(at: kept).value))
    }
    return headers
  }

  private static func pairs(_ headers: [OrderedHeader], redactor: Redactor) -> JSONValue {
    .array(headers.map { [.string($0.name), .string(redactor.headerValue(name: $0.name, value: $0.value))] })
  }

  private static func json(_ collection: RequestCollection) -> [String: JSONValue] {
    [
      "id": .string(collection.id.uuidString),
      "parent_id": collection.parentID.map { .string($0.uuidString) } ?? .null,
      "name": .string(collection.name),
    ]
  }

  private static func json(_ unchecked: UncheckedRequestRows, redactor: Redactor) -> [String: JSONValue] {
    func list(_ rows: [OrderedHeader], shown: (OrderedHeader) -> String) -> JSONValue? {
      guard !rows.isEmpty else { return nil }
      return .array(rows.map { row in
        ["name": .string(row.name), "value": .string(shown(row))]
      })
    }
    var lists = [String: JSONValue]()
    lists["query"] = list(unchecked.query) { redactor.fieldValue(name: $0.name, value: $0.value) }
    lists["headers"] = list(unchecked.headers) { redactor.headerValue(name: $0.name, value: $0.value) }
    lists["form"] = list(unchecked.form) { redactor.fieldValue(name: $0.name, value: $0.value) }
    return lists
  }

  private static func summary(_ request: SavedRequestRecord, redactor: Redactor) -> JSONValue {
    .object(fields(request, redactor: redactor))
  }

  private static func fields(_ request: SavedRequestRecord, redactor: Redactor) -> [String: JSONValue] {
    let url = URL(string: request.url).map(redactor.url) ?? request.url
    return [
      "id": .string(request.id.uuidString),
      "collection_id": .string(request.collectionID.uuidString),
      "name": .string(request.name),
      "method": .string(request.method),
      "url": .string(url),
    ]
  }
}
