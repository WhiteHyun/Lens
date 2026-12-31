import ComposableArchitecture
import Foundation
import LensFoundation
import ProxyEngine
import RulesClient
import SwiftUI

struct RuleMenu: View {
  let ruleID: UUID
  let store: StoreOf<RulesFeature>
  let model: RulesPageModel
  let canReorder: Bool
  var selectedCount: Int?
  var onNewFolder: () -> Void = {
  }

  var body: some View {
    let mapLocal = store.snapshot.mapLocal.first { $0.id == ruleID }
    Button(store.state.isOpen(ruleID) ? "Close Rule" : "Open Rule") { store.send(.ruleTapped(ruleID)) }
    if canReorder, let selectedCount {
      Button(selectedCount == 1 ? "New Folder with Rule" : "New Folder with \(selectedCount) Rules") { onNewFolder() }
    }
    Divider()
    Button("Duplicate Rule") { store.send(.duplicateRuleTapped(ruleID)) }
      .disabled(!store.state.canDuplicateRule(ruleID))
    if mapLocal?.responseSource == .localFile {
      Button("Choose Local File…") { store.send(.chooseLocalFileTapped(ruleID)) }
        .disabled(store.access == .unavailable)
    }
    if mapLocal?.matchLimit != nil {
      Button("Reset Count") { store.send(.resetMatchCountTapped(ruleID)) }
    }
    Divider()
    moves
    Divider()
    Button("Delete Rule", role: .destructive) { store.send(.deleteRuleTapped(ruleID)) }
      .disabled(!store.state.canDeleteRule(ruleID))
  }

  @ViewBuilder
  private var moves: some View {
    let item = RuleTree.Item.rule(ruleID)
    let up = canReorder ? model.moveUp(item) : nil
    let down = canReorder ? model.moveDown(item) : nil
    Button("Move Up") { moveChosen(up) }.disabled(up == nil)
    Button("Move Down") { moveChosen(down) }.disabled(down == nil)
    if canReorder, model.hasFolders {
      Menu("Move to Folder") {
        FolderMoves(item: item, store: store, model: model)
      }
    } else {
      Button("Move to Folder") {
      }.disabled(true)
    }
  }

  private func moveChosen(_ move: RulesPageModel.Move?) {
    if let move {
      store.send(.moveRequested(.rule(ruleID), move))
    }
  }
}

struct FolderMoves: View {
  let item: RuleTree.Item
  let store: StoreOf<RulesFeature>
  let model: RulesPageModel

  var body: some View {
    if model.tree.parent(of: item) != nil, let move = model.move(item, into: nil) {
      Button("Top Level") { store.send(.moveRequested(item, move)) }
    }
    ForEach(model.folderChoices(for: item), id: \.id) { folder in
      if let move = model.move(item, into: folder.id) {
        Button(folder.title) { store.send(.moveRequested(item, move)) }
      }
    }
  }
}

extension RulesPageModel {
  fileprivate struct FolderChoice {
    var id: UUID
    var title: String
  }

  fileprivate var hasFolders: Bool {
    tree.items(in: nil).contains { item in
      guard case .folder = item else { return false }
      return true
    }
  }

  fileprivate func folderChoices(for item: RuleTree.Item) -> [FolderChoice] {
    var choices = [FolderChoice]()
    func visit(_ parent: UUID?, depth: Int) {
      for case let .folder(id) in tree.items(in: parent) {
        if case let .folder(moving) = item, tree.folder(id, isInside: moving) {
          continue
        }
        let name = tree.folder(id)?.name ?? String(localized: "Folder")
        choices.append(FolderChoice(id: id, title: String(repeating: "   ", count: depth) + name))
        visit(id, depth: depth + 1)
      }
    }
    visit(nil, depth: 0)
    return choices.filter { tree.parent(of: item) != $0.id }
  }
}
