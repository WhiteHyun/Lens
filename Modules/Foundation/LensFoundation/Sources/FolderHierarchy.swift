import Foundation

public nonisolated struct FolderHierarchy: Sendable {
  private let parents: [UUID: UUID?]

  public init(_ folders: [(id: UUID, parentID: UUID?)]) {
    var parents = [UUID: UUID?]()
    for folder in folders {
      parents[folder.id] = folder.parentID
    }
    for folder in folders {
      if let parent = folder.parentID, parents[parent] == nil {
        parents[folder.id] = .some(nil)
      }
    }
    for folder in folders.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
      var path = [UUID]()
      var current: UUID? = folder.id
      while let id = current {
        if let start = path.firstIndex(of: id) {
          if let smallest = path[start...].min(by: { $0.uuidString < $1.uuidString }) {
            parents[smallest] = .some(nil)
          }
          break
        }
        path.append(id)
        current = parents[id] ?? nil
      }
    }
    self.parents = parents
  }

  public func contains(_ folderID: UUID) -> Bool {
    parents.keys.contains(folderID)
  }

  public func parent(of folderID: UUID) -> UUID? {
    parents[folderID] ?? nil
  }

  public func resolved(_ reference: UUID?) -> UUID? {
    reference.flatMap { contains($0) ? $0 : nil }
  }

  public func folder(_ folderID: UUID, isInside ancestor: UUID) -> Bool {
    var current: UUID? = folderID
    while let id = current {
      if id == ancestor {
        return true
      }
      current = parent(of: id)
    }
    return false
  }

  public static func precedes(_ lhs: (sortOrder: Int, id: UUID), _ rhs: (sortOrder: Int, id: UUID)) -> Bool {
    (lhs.sortOrder, lhs.id.uuidString) < (rhs.sortOrder, rhs.id.uuidString)
  }
}
