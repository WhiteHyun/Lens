import ComposableArchitecture
import Foundation
import LensFoundation

struct ClosedRequestTabs: Equatable {
  struct Entry: Equatable {
    var tab: RequestTab.State
    let index: Int
    var beforeDeletion: RequestTab.State?
  }

  static let limit = 20

  private var entries: [UUID?: [Entry]] = [:]

  func entries(in spaceID: UUID?) -> [Entry] {
    entries[spaceID] ?? []
  }

  mutating func add(_ entry: Entry, in spaceID: UUID?) {
    var closed = entries(in: spaceID)
    closed.removeAll { $0.tab.editor.id == entry.tab.editor.id && !$0.tab.editor.hasUnsavedChanges }
    closed.append(entry)
    entries[spaceID] = closed.suffix(Self.limit)
  }

  mutating func removeLast(in spaceID: UUID?) -> Entry? {
    entries[spaceID]?.popLast()
  }

  mutating func removeDeleted(_ requestIDs: Set<UUID>, in spaceID: UUID?) -> [Entry] {
    func isDeleted(_ entry: Entry) -> Bool {
      entry.beforeDeletion.map { requestIDs.contains($0.editor.id) } ?? false
    }
    let deleted = entries(in: spaceID).filter(isDeleted)
    entries[spaceID]?.removeAll(where: isDeleted)
    return deleted.reversed()
  }

  mutating func noteCollections(_ collection: (UUID) -> UUID?, in spaceID: UUID?) {
    for (index, entry) in entries(in: spaceID).enumerated() {
      guard let id = entry.tab.editor.newCollection(collection) else { continue }
      entries[spaceID]?[index].tab.editor.savedRequestCollectionId = id
    }
  }

  mutating func removeAll(in spaceID: UUID?) {
    entries[spaceID] = nil
  }

  mutating func removeAll(exceptIn spaceIDs: Set<UUID>) {
    entries = entries.filter { spaceID, _ in spaceID.map(spaceIDs.contains) ?? true }
  }
}

extension RequestWindowFeature.State {
  mutating func closeTabs(_ ids: [UUID], beforeDeletion: RequestTab.State? = nil) {
    for id in recentTabIDs.reversed() where ids.contains(id) {
      guard let index = tabs.index(id: id) else { continue }
      keepClosed(tabs[index], at: index, beforeDeletion: beforeDeletion)
      removeTab(id, showsPrevious: true)
    }
  }

  mutating func closeDeletedTab(_ id: UUID) {
    let before = tabs[id: id]?.closed
    tabs[id: id]?.editor.becomeUnsaved()
    closeTabs([id], beforeDeletion: before)
  }

  private mutating func keepClosed(_ tab: RequestTab.State, at index: Int, beforeDeletion: RequestTab.State?) {
    guard access != .unavailable, tab.editor.source != .new || tab.editor.needsConfirmation else { return }
    closedTabs.add(
      ClosedRequestTabs.Entry(tab: tab.closed, index: index, beforeDeletion: beforeDeletion),
      in: activeSpaceId,
    )
  }
}

extension RequestWindowFeature.State {
  public var nextClosedRequestID: UUID? {
    guard access != .unavailable, !isAsking else { return nil }
    return closedTabs.entries(in: activeSpaceId).last { bringsBack($0) }?.tab.editor.id
  }

  public mutating func forgetClosedRequest(_ id: UUID) {
    while let entry = closedTabs.removeLast(in: activeSpaceId) {
      if entry.tab.editor.id == id {
        return
      }
    }
  }

  public mutating func forgetClosedRequests(exceptIn spaceIDs: Set<UUID>) {
    closedTabs.removeAll(exceptIn: spaceIDs)
  }

  mutating func reopenClosedTab(preparing prepare: (inout RequestEditor.State) -> Void) -> UUID? {
    while let closed = closedTabs.removeLast(in: activeSpaceId) {
      guard bringsBack(closed) else { continue }
      var tab = closed.tab
      prepare(&tab.editor)
      tab.isPreview = false
      guard let open = self.tab(for: tab.editor.id) else {
        tab = distinct(tab)
        tabs.insert(tab, at: min(closed.index, tabs.count))
        activeTabID = tab.id
        return tab.id
      }
      activeTabID = open.id
      guard takesEdits(open, of: closed) else { return nil }
      tab.editor.takePlace(of: open.editor)
      tabs[id: open.id]?.editor = tab.editor
      tabs[id: open.id]?.history = tab.history
      tabs[id: open.id]?.isPreview = false
      return open.id
    }
    return nil
  }

  mutating func restoreDeletedTabs(of requestIDs: [UUID], preparing prepare: (inout RequestEditor.State) -> Void) {
    for closed in closedTabs.removeDeleted(Set(requestIDs), in: activeSpaceId) {
      guard var tab = closed.beforeDeletion, self.tab(for: tab.editor.id) == nil else { continue }
      prepare(&tab.editor)
      tab.isPreview = tab.isPreview && !tabs.contains(where: \.isPreview)
      tab = distinct(tab)
      tabs.insert(tab, at: min(closed.index, tabs.count))
      recentTabIDs.append(tab.id)
    }
  }

  private func bringsBack(_ closed: ClosedRequestTabs.Entry) -> Bool {
    guard let open = tab(for: closed.tab.editor.id) else { return true }
    return open.id != activeTabID || takesEdits(open, of: closed)
  }

  private func takesEdits(_ open: RequestTab.State, of closed: ClosedRequestTabs.Entry) -> Bool {
    closed.tab.editor.hasUnsavedChanges
      && !open.editor.hasUnsavedChanges && !isTabBusy(open.id) && open.editor.lastSend == nil
      && open.editor.isSavedAs(closed.tab.editor)
  }
}
