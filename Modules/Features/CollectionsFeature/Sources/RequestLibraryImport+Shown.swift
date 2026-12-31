import Foundation
import WorkspaceStoreClient

extension RequestLibraryImport {
  public var shownFolder: Folder? {
    folders.first { $0.parent == nil }
  }

  public var openedFolderIDs: Set<UUID> {
    var ids = Set(folders.filter { $0.reuseExisting == true }.map(\.id))
    if let shownFolder {
      ids.insert(shownFolder.id)
    }
    return ids
  }

  public var requestCount: Int {
    folders.reduce(0) { $0 + $1.requests.count }
  }
}
