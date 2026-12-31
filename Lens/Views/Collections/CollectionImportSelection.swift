import CollectionsFeature
import Foundation
import LensDatabase
import LensFoundation
import WorkspaceStoreClient

nonisolated struct CollectionImportSelection {
  enum Match {
    case saved
    case repeated
  }

  private struct Key: Hashable {
    let path: [String]
    let name: String
    let method: String
    let url: String
  }

  struct Group: Identifiable {
    let id: UUID
    let path: [String]
    let requests: [RepeatableRequest]
  }

  let file: CollectionImport
  private(set) var groups: [Group] = []
  private(set) var matches: [UUID: Match] = [:]
  private(set) var destinations: [UUID: UUID] = [:]
  private(set) var newIDs: Set<UUID> = []
  private(set) var environment: String?
  private(set) var isEnvironmentCopy = false
  var selected: Set<UUID> = []
  var includeEnvironment = false

  init(file: CollectionImport, library: CollectionsRequest.Value) {
    self.file = file
    let paths = Self.paths(in: library)
    let saved = Set(library.requests.compactMap { request -> Key? in
      guard let path = paths[request.collectionId] else { return nil }
      return Key(path: path, name: request.name, method: request.method.uppercased(), url: request.urlString)
    })
    let existing = Dictionary(grouping: paths, by: \.value).mapValues { $0.map(\.key) }
    var incoming = [UUID: [String]]()
    for folder in file.plan.folders {
      incoming[folder.id] = (folder.parent.flatMap { incoming[$0] } ?? []) + [folder.name]
    }
    let counts = Dictionary(grouping: incoming.values, by: { $0 })
    var seen = Set<Key>()
    for folder in file.plan.folders {
      guard let path = incoming[folder.id] else { continue }
      if
        let candidates = existing[path], candidates.count == 1, let id = candidates.first,
        counts[path]?.count == 1, folder.parent == nil || folder.parent.flatMap({ destinations[$0] }) != nil,
        library.auths[id] == nil, library.headers[id]?.isEmpty != false, library.refreshRequests[id] == nil {
        destinations[folder.id] = id
      }
      guard !folder.requests.isEmpty else { continue }
      groups.append(Group(id: folder.id, path: path, requests: folder.requests))
      for request in folder.requests {
        let key = Key(path: path, name: request.name, method: request.method.uppercased(), url: request.urlString)
        if saved.contains(key) {
          matches[request.id] = .saved
        } else if !seen.insert(key).inserted {
          matches[request.id] = .repeated
        } else {
          newIDs.insert(request.id)
        }
      }
    }
    selected = newIDs
    if let name = file.plan.environmentName {
      let limit = RequestEnvironmentStore.maxNameLength
      let normalized = String(RequestEnvironmentStore.normalized(name).prefix(limit))
      let base = normalized.isEmpty ? "Postman" : normalized
      var candidate = base
      var suffix = 2
      while library.environmentNames.contains(where: { RequestEnvironmentStore.isSameName($0, candidate) }) {
        let ending = " (\(suffix))"
        candidate = String(base.prefix(limit - ending.count)) + ending
        suffix += 1
      }
      environment = candidate
      isEnvironmentCopy = candidate != base
      includeEnvironment = !isEnvironmentCopy && (file.count == 0 || !selected.isEmpty)
    }
  }

  private static func paths(in library: CollectionsRequest.Value) -> [UUID: [String]] {
    let children = Dictionary(grouping: library.collections, by: \.parentCollectionId)
    var pending = children[nil] ?? []
    var paths = [UUID: [String]]()
    while let folder = pending.popLast() {
      let parent = folder.parentCollectionId.flatMap { paths[$0] } ?? []
      let path = parent + [folder.name]
      paths[folder.id] = path
      if path.count < 64 {
        pending.append(contentsOf: children[folder.id] ?? [])
      }
    }
    return paths
  }

  func hasSameTargets(as other: Self) -> Bool {
    matches == other.matches && destinations == other.destinations && environment == other.environment
  }

  var canImport: Bool {
    !selected.isEmpty || (includeEnvironment && environment != nil)
  }

  func plan() -> RequestLibraryImport {
    var plan = RequestLibraryImport()
    var parents = Set<UUID>()
    for folder in file.plan.folders.reversed() {
      let requests = folder.requests.filter { selected.contains($0.id) }
      guard !requests.isEmpty || parents.contains(folder.id) else { continue }
      if let parent = folder.parent {
        parents.insert(parent)
      }
      let id = destinations[folder.id] ?? folder.id
      plan.folders.append(.init(
        id: id,
        name: folder.name,
        parent: folder.parent.map { destinations[$0] ?? $0 },
        requests: requests,
        reuseExisting: id != folder.id,
      ))
    }
    plan.folders.reverse()
    if includeEnvironment, let environment {
      plan.environmentName = environment
      plan.values = file.plan.values
    }
    return plan
  }
}
