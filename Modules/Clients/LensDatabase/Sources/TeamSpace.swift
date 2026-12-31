import Foundation
import LensFoundation
import ProxyEngine
import SQLiteData

public nonisolated struct TeamDocument: Codable, Equatable, Sendable {
  public struct Collection: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var parent: UUID?
    public var requests: [Request]
    public var headers: [OrderedRequestHeader]?
  }

  public struct Request: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var method: String
    public var url: String
    public var headers: [OrderedRequestHeader]
    public var body: String?

    public var copy: RepeatableRequest {
      RepeatableRequest(
        id: UUID(),
        source: .new,
        name: name,
        method: method,
        urlString: url,
        headers: headers,
        body: body.map { Data($0.utf8) },
      )
    }
  }

  public var format = 1
  public var mapLocal: [MapLocalRule] = []
  public var breakpoints: [BreakpointRule] = []
  public var rewrite: [RewriteRule] = []
  public var collections: [Collection] = []
  public var folders: [String: String] = [:]
  public var schemas: [String: Data] = [:]

  public init() {
  }

  public var ruleIDs: [UUID] {
    mapLocal.map(\.id) + rewrite.map(\.id) + breakpoints.map(\.id)
  }

  public enum Issue: CatalogError {
    case invalid
    case invalidJSON(String)
    case fileRule
    case sensitive
    case binaryRequest

    public func description(in locale: Locale) -> String {
      switch self {
      case .invalid: catalogText("Check the version format, rule IDs, and HTTP status codes.", in: locale)
      case let .invalidJSON(name): catalogText("Invalid JSON in “\(name)”. Fix it before publishing.", in: locale)
      case .fileRule: catalogText("Change file-backed rules to inline responses before sharing.", in: locale)
      case .sensitive: catalogText("Remove credential headers or replace their values with variable references.", in: locale)
      case .binaryRequest: catalogText("Only text request bodies can be shared in this version.", in: locale)
      }
    }
  }

  public func validate(publishing: Bool) throws {
    let ids = ruleIDs + collections.map(\.id) + collections.flatMap { $0.requests.map(\.id) }
    guard
      format == 1, Set(ids).count == ids.count,
      !breakpoints.contains(where: \.isEnabled), !rewrite.contains(where: \.isEnabled)
    else { throw Issue.invalid }
    for rule in mapLocal {
      guard rule.responseSource == .inlineBody, rule.localPath.isEmpty else { throw Issue.fileRule }
      guard !rule.isEnabled, (100 ... 599).contains(rule.statusCode) else { throw Issue.invalid }
      for (name, value) in rule.responseHeaders {
        try Self.checkHeader(name, value)
      }
      if
        publishing, let body = rule.responseBody, !body.isEmpty,
        rule.responseContentType?.lowercased().contains("json") == true,
        (try? JSONSerialization.jsonObject(with: Data(body.utf8), options: [.fragmentsAllowed])) == nil {
        throw Issue.invalidJSON(rule.name)
      }
    }
    for rule in rewrite {
      for action in rule.actions {
        try Self.checkHeader(action.headerName, action.headerValue)
      }
    }
    for collection in collections {
      for field in collection.headers ?? [] {
        try Self.checkHeader(field.name, field.value)
      }
    }
    for request in collections.flatMap(\.requests) {
      for field in request.headers {
        try Self.checkHeader(field.name, field.value)
      }
    }
  }

  private static func checkHeader(_ name: String, _ value: String) throws {
    if
      SensitiveHeaderClassifier.isSensitive(headerName: name.trimmingCharacters(in: .whitespacesAndNewlines)),
      !value.isEmpty, value.wholeMatch(of: /(?:Bearer )?\{\{[a-zA-Z0-9_.-]+\}\}/) == nil {
      throw Issue.sensitive
    }
  }

  public static func seed(space: UUID, db: Database, workspace: Bool = false) throws -> Self {
    let source = try RuleReads.activeRules(forSpace: space, db: db)
    var doc = Self()
    doc.mapLocal = source.mapLocal.map { var rule = $0; rule.isEnabled = false; return rule }
    doc.breakpoints = source.breakpoints.map { var rule = $0; rule.isEnabled = false; return rule }
    doc.rewrite = source.rewrite.map { var rule = $0; rule.isEnabled = false; return rule }
    for id in doc.ruleIDs {
      doc.folders[id.uuidString] = source.tree.folderPath(ofRule: id)
    }
    for (id, data) in try RuleReads.mapLocalSchemas(forSpace: space, db: db) {
      doc.schemas[id.uuidString] = data
    }
    let collections = try SavedRequestCollection.where { $0.spaceId.eq(space) }.fetchAll(db)
    let tree = try CollectionStore.tree(forSpace: space, db: db)
    let shared = try CollectionHeaderStore.headers(inSpace: space, db: db)
    for item in collections.sorted(by: { $0.sortOrder < $1.sortOrder }) {
      let inherited = CollectionHeaderStore.inherited(inCollection: item.id, tree: tree, lists: shared)
      let records = try SavedRequest.where { $0.collectionId.eq(item.id) }.fetchAll(db)
      let requests = try records.sorted { $0.sortOrder < $1.sortOrder }.map { record in
        let stored = try RepeatableRequest(savedRequest: record)
        let request = workspace ? stored : stored.inheriting(inherited)
        let body = try request.body.map {
          guard let text = String(data: $0, encoding: .utf8) else { throw Issue.binaryRequest }
          return text
        }
        return Request(
          id: record.id,
          name: record.name,
          method: record.method,
          url: record.urlString,
          headers: request.headers,
          body: body,
        )
      }
      doc.collections.append(Collection(
        id: item.id,
        name: item.name,
        parent: item.parentCollectionId,
        requests: requests,
        headers: workspace ? shared[item.id] : nil,
      ))
    }
    try doc.validate(publishing: false)
    return doc
  }
}

public nonisolated struct TeamPin: Codable, Equatable, Sendable {
  public let team: UUID
  public let name: String
  public let version: Int
  public let document: TeamDocument
  public var enabled: Set<UUID>

  public init(team: UUID, name: String, version: Int, document: TeamDocument, replacing previous: Self? = nil) throws {
    try document.validate(publishing: true)
    guard version > 0 else { throw TeamDocument.Issue.invalid }
    self.team = team
    self.name = name
    self.version = version
    self.document = document
    enabled = previous?.team == team ? (previous?.enabled ?? []).intersection(document.ruleIDs) : []
  }

  public func rules(in space: UUID) -> ActiveRules {
    var treeRules = [RuleTree.Rule]()
    func add(_ id: UUID, _ kind: RuleTree.Kind) -> Bool {
      let on = enabled.contains(id)
      treeRules.append(.init(id: id, kind: kind, sortOrder: treeRules.count, isEnabled: on))
      return on
    }
    var content = document
    for i in content.mapLocal.indices {
      content.mapLocal[i].isEnabled = add(content.mapLocal[i].id, .mapLocal)
    }
    for i in content.breakpoints.indices {
      content.breakpoints[i].isEnabled = add(content.breakpoints[i].id, .breakpoint)
    }
    for i in content.rewrite.indices {
      content.rewrite[i].isEnabled = add(content.rewrite[i].id, .rewrite)
    }
    return ActiveRules(
      spaceID: space,
      breakpoints: content.breakpoints,
      mapLocal: content.mapLocal,
      rewrite: content.rewrite,
      tree: RuleTree(folders: [], rules: treeRules),
    )
  }

  public static func read(space: UUID, user: UUID, db: Database) throws -> Self? {
    let bytes = try Data.fetchOne(
      db,
      sql: "SELECT snapshot FROM teamPins WHERE space = ? AND user = ?",
      arguments: [space.uuidString.lowercased(), user.uuidString],
    )
    return try bytes.map { try JSONDecoder().decode(Self.self, from: $0) }
  }

  static func ruleIDs(db: Database) throws -> Set<UUID> {
    let snapshots = try Data.fetchAll(db, sql: "SELECT snapshot FROM teamPins")
    return try Set(snapshots.flatMap { try JSONDecoder().decode(Self.self, from: $0).document.ruleIDs })
  }

  public static func set(_ pin: Self?, space: UUID, user: UUID, db: Database) throws {
    let key = space.uuidString.lowercased()
    guard let pin else {
      try db.execute(sql: "DELETE FROM teamPins WHERE space = ? AND user = ?", arguments: [key, user.uuidString])
      return
    }
    try pin.document.validate(publishing: true)
    guard pin.version > 0, pin.enabled.isSubset(of: pin.document.ruleIDs) else { throw TeamDocument.Issue.invalid }
    try db.execute(sql: """
      INSERT INTO teamPins(space,user,snapshot) VALUES (?,?,?)
      ON CONFLICT(space,user) DO UPDATE SET snapshot = excluded.snapshot
      """, arguments: [key, user.uuidString, JSONEncoder().encode(pin)])
  }
}

nonisolated extension TeamDocument {
  public static func merge(base: Self, local: Self, remote: Self) -> Self? {
    if base == remote || local == remote {
      return local
    }
    if base == local {
      return remote
    }
    var result = remote
    var conflict = false
    func field<T: Equatable>(_ before: T, _ mine: T, _ theirs: T) -> T {
      if mine == before {
        return theirs
      }
      if theirs != before, mine != theirs {
        conflict = true
      }
      return mine
    }
    func items<T: Identifiable & Equatable>(
      _ before: [T],
      _ mine: [T],
      _ theirs: [T],
      reconcile: (T, T, T) -> T? = { _, _, _ in nil },
    ) -> [T] where T.ID == UUID {
      if before == mine || mine == theirs {
        return theirs
      }
      if before == theirs {
        return mine
      }
      let originals = before.map(\.id)
      let left = mine.map(\.id)
      let right = theirs.map(\.id)
      guard
        Set(originals).count == before.count, Set(left).count == mine.count,
        Set(right).count == theirs.count
      else { conflict = true; return [] }
      let baseIDs = Set(originals)
      let common = Set(left).intersection(right)
      let order: [UUID]
      if left == originals {
        order = right
      } else if right == originals {
        order = left
      } else {
        guard left.filter(common.contains) == right.filter(common.contains) else { conflict = true; return [] }
        order = right + left.filter { !common.contains($0) }
      }
      let a = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
      let b = Dictionary(uniqueKeysWithValues: mine.map { ($0.id, $0) })
      let c = Dictionary(uniqueKeysWithValues: theirs.map { ($0.id, $0) })
      for id in baseIDs.subtracting(common) {
        if let survivor = b[id] ?? c[id], survivor != a[id] {
          conflict = true
        }
      }
      return order.compactMap { id -> T? in
        guard let first = b[id], let second = c[id] else {
          return baseIDs.contains(id) ? nil : (b[id] ?? c[id])
        }
        if first == second || second == a[id] {
          return first
        }
        if first == a[id] {
          return second
        }
        guard let original = a[id], let merged = reconcile(original, first, second) else {
          conflict = true
          return nil
        }
        return merged
      }
    }
    func keyed<T: Equatable>(_ a: [String: T], _ b: [String: T], _ c: [String: T]) -> [String: T] {
      var merged = c
      for key in Set(a.keys).union(b.keys) {
        merged[key] = field(a[key], b[key], c[key])
      }
      return merged
    }
    result.collections = items(base.collections, local.collections, remote.collections) { original, first, second in
      var collection = second
      collection.name = field(original.name, first.name, second.name)
      collection.parent = field(original.parent, first.parent, second.parent)
      collection.headers = field(original.headers, first.headers, second.headers)
      collection.requests = items(original.requests, first.requests, second.requests)
      return collection
    }
    result.breakpoints = items(base.breakpoints, local.breakpoints, remote.breakpoints)
    result.rewrite = items(base.rewrite, local.rewrite, remote.rewrite)
    result.folders = keyed(base.folders, local.folders, remote.folders)
    result.schemas = keyed(base.schemas, local.schemas, remote.schemas)
    result.mapLocal = items(base.mapLocal, local.mapLocal, remote.mapLocal) { original, first, theirs in
      var origin = original
      var mine = first
      var merged = theirs
      func reconcile(_ path: WritableKeyPath<MapLocalRule, some Equatable>) {
        merged[keyPath: path] = field(origin[keyPath: path], mine[keyPath: path], theirs[keyPath: path])
        origin[keyPath: path] = theirs[keyPath: path]
        mine[keyPath: path] = theirs[keyPath: path]
      }
      reconcile(\.name)
      reconcile(\.matchMethod)
      reconcile(\.matchPattern)
      reconcile(\.statusCode)
      if
        let baseText = origin.responseBody, let mineText = mine.responseBody, let remoteText = theirs.responseBody,
        mineText != baseText, remoteText != baseText, mineText != remoteText {
        let isJSON = merged.responseContentType?.lowercased().contains("json") == true
        guard let text = TeamTextEdits.merge(base: baseText, first: mineText, second: remoteText, isJSON: isJSON)
        else { return nil }
        merged.responseBody = text
        origin.responseBody = remoteText
        mine.responseBody = remoteText
      } else {
        reconcile(\.responseBody)
      }
      reconcile(\.responseContentType)
      guard mine == origin || mine == theirs else { return nil }
      if origin != theirs, mine != theirs {
        return nil
      }
      return merged
    }
    guard (try? result.validate(publishing: false)) != nil else { return nil }
    return conflict ? nil : result
  }
}

nonisolated struct TeamTextEdits {
  private struct Replacement: Hashable {
    let range: Range<Int>
    let text: [Unicode.Scalar]
  }

  private let base: [Unicode.Scalar]
  private var changes: Set<Replacement> = []

  private init(base: [Unicode.Scalar], new: [Unicode.Scalar]) {
    self.base = base
    let prefix = zip(base, new).prefix { $0 == $1 }.count
    let suffix = zip(base.dropFirst(prefix).reversed(), new.dropFirst(prefix).reversed()).prefix { $0 == $1 }.count
    if prefix != base.count || prefix != new.count {
      changes.insert(Replacement(range: prefix ..< (base.count - suffix), text: Array(new[prefix ..< (new.count - suffix)])))
    }
  }

  static func merge(base: String, first: String, second: String, isJSON: Bool) -> String? {
    guard max(base.utf8.count, first.utf8.count, second.utf8.count) <= 262_144 else { return nil }
    if isJSON {
      guard let seed = TeamJSONEdits(base: base), let left = seed.applying(first), let right = seed.applying(second)
      else { return nil }
      return left.joined(with: right)?.resolved
    }
    let source = Array(base.unicodeScalars)
    var joined = Self(base: source, new: Array(first.unicodeScalars))
    joined.changes.formUnion(Self(base: source, new: Array(second.unicodeScalars)).changes)
    var result = joined.base
    var boundary = source.count + 1
    for change in joined.changes.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
      guard change.range.upperBound < boundary else { return nil }
      result.replaceSubrange(change.range, with: change.text)
      boundary = change.range.lowerBound
    }
    return String(String.UnicodeScalarView(result))
  }
}
