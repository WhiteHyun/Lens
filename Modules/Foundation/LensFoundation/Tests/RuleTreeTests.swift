import Foundation
import Testing
@testable import LensFoundation

struct RuleTreeTests {
  private func id(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
  }

  @Test
  func `root rules apply in their shared order, split by kind`() {
    let tree = RuleTree(folders: [], rules: [
      .init(id: id(3), kind: .rewrite, sortOrder: 1),
      .init(id: id(1), kind: .mapLocal, sortOrder: 2),
      .init(id: id(2), kind: .mapLocal, sortOrder: 0),
      .init(id: id(4), kind: .breakpoint, sortOrder: 3),
    ])

    #expect(tree.appliedRules(.mapLocal).map(\.id) == [id(2), id(1)])
    #expect(tree.appliedRules(.rewrite).map(\.id) == [id(3)])
    #expect(tree.appliedRules(.breakpoint).map(\.id) == [id(4)])
  }

  @Test
  func `equal sort orders fall back to the id, so every Mac agrees`() {
    let tree = RuleTree(folders: [], rules: [
      .init(id: id(9), kind: .rewrite, sortOrder: 0),
      .init(id: id(5), kind: .rewrite, sortOrder: 0),
    ])

    #expect(tree.appliedRules(.rewrite).map(\.id) == [id(5), id(9)])
  }

  @Test
  func `a folder's rules apply where the folder sits, depth first`() {
    let tree = RuleTree(
      folders: [
        .init(id: id(100), sortOrder: 1),
        .init(id: id(101), parentFolderID: id(100), sortOrder: 1),
      ],
      rules: [
        .init(id: id(1), kind: .rewrite, sortOrder: 0),
        .init(id: id(2), kind: .rewrite, folderID: id(100), sortOrder: 0),
        .init(id: id(3), kind: .rewrite, folderID: id(101), sortOrder: 0),
        .init(id: id(4), kind: .rewrite, folderID: id(100), sortOrder: 2),
        .init(id: id(5), kind: .rewrite, sortOrder: 2),
      ],
    )

    #expect(tree.appliedRules(.rewrite).map(\.id) == [id(1), id(2), id(3), id(4), id(5)])
  }

  @Test
  func `a disabled folder switches off what it holds without changing each rule's own switch`() {
    let tree = RuleTree(
      folders: [
        .init(id: id(100), sortOrder: 0, isEnabled: false),
        .init(id: id(101), parentFolderID: id(100), sortOrder: 1),
      ],
      rules: [
        .init(id: id(1), kind: .mapLocal, folderID: id(100), sortOrder: 0),
        .init(id: id(2), kind: .mapLocal, folderID: id(101), sortOrder: 0, isEnabled: false),
        .init(id: id(3), kind: .mapLocal, sortOrder: 1),
      ],
    )

    #expect(tree.appliedRules(.mapLocal) == [
      .init(id: id(1), isActive: false),
      .init(id: id(2), isActive: false),
      .init(id: id(3), isActive: true),
    ])
    #expect(!tree.foldersAreOn(above: id(1)))
    #expect(!tree.foldersAreOn(above: id(2)))
    #expect(tree.foldersAreOn(above: id(3)))
  }

  @Test
  func `a rule or folder whose folder isn't in this Space sits at the root`() {
    let tree = RuleTree(
      folders: [.init(id: id(100), parentFolderID: id(999), sortOrder: 1, isEnabled: false)],
      rules: [
        .init(id: id(1), kind: .breakpoint, folderID: id(998), sortOrder: 0),
        .init(id: id(2), kind: .breakpoint, folderID: id(100), sortOrder: 0),
      ],
    )

    #expect(tree.appliedRules(.breakpoint) == [
      .init(id: id(1), isActive: true),
      .init(id: id(2), isActive: false),
    ])
  }

  @Test
  func `a parent cycle is broken at its smallest folder id, keeping every rule`() {
    let tree = RuleTree(
      folders: [
        .init(id: id(200), parentFolderID: id(100), sortOrder: 0),
        .init(id: id(100), parentFolderID: id(200), sortOrder: 0),
      ],
      rules: [
        .init(id: id(1), kind: .rewrite, folderID: id(200), sortOrder: 0),
        .init(id: id(2), kind: .rewrite, folderID: id(100), sortOrder: 1),
      ],
    )

    #expect(tree.appliedRules(.rewrite).map(\.id) == [id(1), id(2)])
  }

  @Test
  func `rules anywhere inside the Agent changes folder are the agent's`() {
    let tree = RuleTree(
      folders: [
        .init(id: id(100), name: "Agent changes", sortOrder: 0, isAgentFolder: true, createdAt: 10),
        .init(id: id(101), parentFolderID: id(100), name: "Retries", sortOrder: 0),
        .init(id: id(102), name: "Mine", sortOrder: 1),
      ],
      rules: [
        .init(id: id(1), kind: .rewrite, folderID: id(100), sortOrder: 1),
        .init(id: id(2), kind: .rewrite, folderID: id(101), sortOrder: 0),
        .init(id: id(3), kind: .rewrite, folderID: id(102), sortOrder: 0),
        .init(id: id(4), kind: .rewrite, sortOrder: 2),
      ],
    )

    #expect(tree.agentFolderID == id(100))
    #expect(tree.agentRuleIDs == [id(1), id(2)])
  }

  @Test
  func `when two Macs made one each, the earlier Agent changes folder is the one`() {
    let tree = RuleTree(
      folders: [
        .init(id: id(100), name: "Agent changes", sortOrder: 0, isAgentFolder: true, createdAt: 20),
        .init(id: id(200), name: "Agent changes", sortOrder: 1, isAgentFolder: true, createdAt: 10),
      ],
      rules: [
        .init(id: id(1), kind: .mapLocal, folderID: id(100), sortOrder: 0),
        .init(id: id(2), kind: .mapLocal, folderID: id(200), sortOrder: 0),
      ],
    )

    #expect(tree.agentFolderID == id(200))
    #expect(tree.agentRuleIDs == [id(2)])
  }
}
