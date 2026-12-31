import AlertUI
import APISpecKit
import AppFeature
import CollectionsFeature
import ComposableArchitecture
import LensFoundation
import ProxyEngine
import SwiftUI
import UniformTypeIdentifiers
import WorkspaceStoreClient

nonisolated struct CollectionImport: Sendable {
  typealias Object = [String: Any]
  var plan: RequestLibraryImport = .init()
  private(set) var skippedRequests = 0
  private(set) var skippedPaths = 0
  private(set) var skippedFields = 0
  private(set) var skippedAuth = 0
  private(set) var skippedVariables = 0
  var skipped: Int {
    skippedRequests + skippedPaths + skippedFields + skippedAuth + skippedVariables
  }

  var specOnly = false

  enum Failure: LocalizedError {
    case unsupported
    case tooLarge
    case noUsableRequests
    var errorDescription: String? {
      switch self {
      case .unsupported: String(localized: "Choose a Postman collection, environment, or OpenAPI 3 file with requests.")
      case .noUsableRequests:
        String(localized: "No requests could be imported. Check the URLs and request bodies. File uploads are not supported.")
      case .tooLarge: String(localized: "Choose a file smaller than 10 MB.")
      }
    }
  }

  init(_ data: Data) throws {
    guard data.count <= 10_000_000 else { throw Failure.tooLarge }
    let json = try? JSONSerialization.jsonObject(with: data) as? Object
    if let items = json?["item"] as? [Object], let info = json?["info"] as? Object {
      let inherited = auth(json?["auth"])
      try folder(
        info["name"] as? String ?? "Postman",
        items: items,
        parent: nil,
        inherited: inherited,
        depth: 0,
      )
      if let values = json?["variable"] as? [Object], !values.isEmpty {
        environment(values, name: plan.folders[0].name)
      }
    } else if let values = json?["values"] as? [Object], let name = json?["name"] as? String {
      environment(values, name: name)
    } else {
      let spec: APIRequestDocument
      do {
        spec = try APISpecReader.readRequests(data)
      } catch {
        throw Failure.unsupported
      }
      specOnly = true
      skippedPaths = spec.skippedPaths
      skippedFields = spec.skippedFields
      let requests = spec.requests.map { request in
        makeRequest(request)
      }
      plan.folders = [.init(id: UUID(), name: spec.title, parent: nil, requests: requests)]
    }
    guard count > 0 || plan.environmentName != nil else {
      throw skippedRequests > 0 ? Failure.noUsableRequests : Failure.unsupported
    }
  }

  private mutating func makeRequest(_ request: APIRequestDocument.Request) -> RepeatableRequest {
    var base = "{{baseURL}}"
    if let server = request.server {
      if server.host == nil {
        base += server.basePath
      } else if server.url.hasPrefix("//") {
        base = "https:" + server.url
      } else {
        base = server.url.contains("://") ? server.url : "https://" + server.url
      }
    }
    if base.hasSuffix("/") {
      base.removeLast()
    }
    let path = request.path.replacingOccurrences(
      of: #"(?<!\{)\{([^{}]+)\}(?!\})"#,
      with: "{{$1}}",
      options: .regularExpression,
    )
    var query = [String]()
    var headers = [OrderedRequestHeader]()
    for field in request.parameters {
      guard field.value != nil || RequestVariables.isValidName(field.name) else { skippedFields += 1; continue }
      let value = field.value ?? "{{\(field.name)}}"
      if field.isHeader {
        headers.append(.init(name: field.name, value: value))
      } else {
        query.append(RequestFieldEncoding.query.template(field.name) + "=" + RequestFieldEncoding.query.template(value))
      }
    }
    if let type = request.contentType {
      headers.append(.init(name: "Content-Type", value: type))
    }
    return RepeatableRequest(
      id: UUID(),
      source: .new,
      name: request.title,
      method: request.method,
      urlString: base + path + (query.isEmpty ? "" : "?" + query.joined(separator: "&")),
      headers: headers,
      body: request.body.map { Data($0.utf8) },
    )
  }

  var count: Int {
    plan.folders.reduce(0) { $0 + $1.requests.count }
  }

  private mutating func environment(_ values: [Object], name: String) {
    plan.environmentName = name
    for row in values where row["enabled"] as? Bool != false && row["disabled"] as? Bool != true {
      guard
        let key = (row["key"] ?? row["id"]) as? String, RequestVariables.isValidName(key),
        let value = Self.variableValue(row["value"])
      else {
        skippedVariables += 1
        continue
      }
      plan.values[key] = value
    }
  }

  private static func variableValue(_ value: Any?) -> String? {
    if let text = value as? String {
      return text
    }
    guard let number = value as? NSNumber else { return nil }
    if CFGetTypeID(number) == CFBooleanGetTypeID() {
      return number.boolValue ? "true" : "false"
    }
    return number.stringValue
  }

  private mutating func auth(_ value: Any?) -> RequestAuth? {
    guard let object = value as? Object, let kind = object["type"] as? String else { return nil }
    let fields = object[kind] as? [Object] ?? []
    func field(_ key: String) -> String {
      fields.first { $0["key"] as? String == key }?["value"] as? String ?? ""
    }
    switch kind {
    case "noauth": return RequestAuth.none
    case "bearer": return .bearer(token: field("token"))
    case "basic": return .basic(username: field("username"), password: field("password"))
    case "oauth2": return oauth2(field)
    case "apikey": return .apiKey(name: field("key"), value: field("value"), placement: field("in") == "query" ? .query : .header)
    default: skippedAuth += 1; return RequestAuth.none
    }
  }

  private mutating func oauth2(_ field: (String) -> String) -> RequestAuth {
    let grant: RequestAuth.OAuth2.Grant
    switch field("grant_type") {
    case "client_credentials": grant = .clientCredentials
    case "authorization_code", "authorization_code_with_pkce": grant = .authorizationCode
    default:
      skippedAuth += 1
      return RequestAuth.none
    }
    let redirect = field("redirect_uri")
    let canWait = redirect.contains("{{") || OAuth2Redirect(redirect) != nil
    return .oauth2(RequestAuth.OAuth2(
      grant: grant,
      authURL: field("authUrl"),
      tokenURL: field("accessTokenUrl"),
      redirectURL: canWait ? redirect : RequestAuth.OAuth2.defaultRedirectURL,
      clientID: field("clientId"),
      clientSecret: field("clientSecret"),
      scope: field("scope"),
      clientAuthentication: field("client_authentication") == "body" ? .body : .header,
    ).stored)
  }

  private mutating func folder(_ name: String, items: [Object], parent: UUID?, inherited: RequestAuth?, depth: Int) throws {
    guard depth < 64 else { throw Failure.unsupported }
    let id = UUID()
    let index = plan.folders.count
    plan.folders.append(.init(id: id, name: name, parent: parent))
    for item in items {
      let title = item["name"] as? String ?? "Request"
      if let children = item["item"] as? [Object] {
        let setting = auth(item["auth"]) ?? inherited
        try folder(title, items: children, parent: id, inherited: setting, depth: depth + 1)
        continue
      }
      let object = item["request"] as? Object ?? [:]
      guard let request = PostmanRequest(item["request"]) else {
        skippedRequests += 1
        continue
      }
      let setting = auth(object["auth"]) ?? inherited
      plan.folders[index].requests.append(RepeatableRequest(
        id: UUID(),
        source: .new,
        name: title,
        method: (object["method"] as? String ?? "GET").uppercased(),
        urlString: request.url,
        headers: request.headers,
        body: request.body,
        auth: setting,
        unchecked: request.unchecked,
      ))
    }
  }
}

nonisolated extension CollectionImport {
  var confirmationTitle: String {
    plan.folders.isEmpty ? String(localized: "Import environment?") : String(localized: "Import into Collections?")
  }

  var summary: String {
    var lines = [String]()
    var omissions = [String]()
    if skippedRequests > 0 {
      omissions.append(String(localized: "Skipped requests (\(skippedRequests))"))
    }
    if skippedPaths > 0 {
      omissions.append(String(localized: "Unresolved paths (\(skippedPaths))"))
    }
    if skippedFields > 0 {
      omissions.append(String(localized: "Skipped fields (\(skippedFields))"))
    }
    if skippedAuth > 0 {
      omissions.append(String(localized: "Skipped auth settings (\(skippedAuth))"))
    }
    if skippedVariables > 0 {
      omissions.append(String(localized: "Skipped variables (\(skippedVariables))"))
    }
    if !omissions.isEmpty {
      lines.append(omissions.joined(separator: " · "))
    }
    if specOnly {
      lines.append(String(localized: "Review the server, parameters, and example bodies. Missing values may need editing."))
    } else if !plan.folders.isEmpty {
      lines.append(String(localized: "Scripts, response examples, and file uploads are skipped."))
    }
    if plan.environmentName != nil {
      lines
        .append(
          String(
            localized: "The environment name syncs with this Space. Values stay on this Mac. Select the new environment to use them."
          )
        )
    }
    if count > 0 {
      lines.append(String(localized: "Requests, including credentials in them, sync with this Space."))
    }
    return lines.filter { !$0.isEmpty }.joined(separator: "\n")
  }
}

struct CollectionImportDialog: ViewModifier {
  @Environment(AppState.self) private var appState
  @Binding var isPresented: Bool
  @State private var preview: CollectionImportSelection?
  @State private var refreshed = false
  @State private var space: UUID?
  @State private var failure: String?

  func body(content: Content) -> some View {
    content
      .fileImporter(isPresented: $isPresented, allowedContentTypes: [.json, .yaml]) { result in
        guard case let .success(url) = result else { return }
        let destination = appState.activeSpaceId
        Task {
          do {
            let parsed = try await Task.detached(priority: .userInitiated) {
              let access = url.startAccessingSecurityScopedResource()
              defer {
                if access {
                  url.stopAccessingSecurityScopedResource()
                }
              }
              let file = try FileHandle(forReadingFrom: url)
              defer { try? file.close() }
              return try CollectionImport(file.read(upToCount: 10_000_001) ?? Data())
            }.value
            guard appState.activeSpaceId == destination else { return }
            space = destination
            refreshed = false
            preview = selection(parsed)
          } catch { failure = error.localizedDescription }
        }
      }
      .onChange(of: appState.activeSpaceId) { preview = nil }
      .lensDialog(isPresented: .constant(preview != nil), onEscape: { preview = nil }, onReturn: approve) {
        if let snapshot = preview {
          let selection = Binding(
            get: { preview ?? snapshot },
            set: {
              if preview != nil {
                preview = $0
              }
            },
          )
          CollectionImportPreview(selection: selection, refreshed: refreshed, cancel: { preview = nil }, approve: approve)
        }
      }
      .lensAlert(
        isPresented: Binding(get: { failure != nil }, set: { _ in }),
        verbatimTitle: String(localized: "Import Failed"),
        message: { failure ?? "" },
        actions: {
          [AlertAction(title: "OK", role: .primary, shortcut: .return) { failure = nil }]
        },
      )
  }

  private func selection(_ file: CollectionImport) -> CollectionImportSelection {
    CollectionImportSelection(file: file, library: appState.appStore.collections.library)
  }

  private func approve() {
    guard let preview, let space, preview.canImport, appState.activeSpaceId == space else { return }
    let current = selection(preview.file)
    guard preview.hasSameTargets(as: current) else {
      self.preview = current
      refreshed = true
      return
    }
    appState.appStore.send(.collections(.importApproved(preview.plan(), space)))
    self.preview = nil
  }
}
