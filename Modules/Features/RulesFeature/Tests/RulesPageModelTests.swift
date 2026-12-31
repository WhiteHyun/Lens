import ComposableArchitecture
import Foundation
import LensFoundation
import Testing
@testable import RulesFeature

struct RulesPageModelTests {
  private func id(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
  }

  private var tree: RuleTree {
    RuleTree(
      folders: [
        .init(id: id(100), name: "Checkout", sortOrder: 1),
        .init(id: id(101), parentFolderID: id(100), name: "Errors", sortOrder: 1),
      ],
      rules: [
        .init(id: id(1), kind: .mapLocal, sortOrder: 0),
        .init(id: id(2), kind: .rewrite, folderID: id(100), sortOrder: 0),
        .init(id: id(3), kind: .breakpoint, folderID: id(101), sortOrder: 0),
        .init(id: id(4), kind: .mapLocal, sortOrder: 2),
      ],
    )
  }

  private var info: [UUID: RulesPageModel.RuleInfo] {
    [
      id(1): .init(kind: .mapLocal, searchableText: ["Mock items", "*/items"]),
      id(2): .init(kind: .rewrite, searchableText: ["Add trace header", "*/checkout*"]),
      id(3): .init(kind: .breakpoint, searchableText: ["Pause payment", "*/pay"]),
      id(4): .init(kind: .mapLocal, searchableText: ["Mock cart", "*/cart"]),
    ]
  }

  private func model(
    tree: RuleTree? = nil,
    search: String = "",
    kind: RuleTree.Kind? = nil,
    expanded: Set<UUID>? = nil,
    pinned: UUID? = nil,
  ) -> RulesPageModel {
    RulesPageModel(
      tree: tree ?? self.tree,
      rules: info,
      searchText: search,
      kind: kind,
      expandedFolders: expanded ?? [id(100), id(101)],
      pinnedRuleID: pinned,
    )
  }

  @Test
  func `rows follow the tree with folders as indented headers`() {
    let rows = model().rows

    #expect(rows.map(\.item) == [
      .rule(id(1)),
      .folder(id(100)),
      .rule(id(2)),
      .folder(id(101)),
      .rule(id(3)),
      .rule(id(4)),
    ])
    #expect(rows.map(\.depth) == [0, 0, 1, 1, 2, 0])
    #expect(rows.first { $0.item == .folder(id(100)) }?.ruleCount == 2)
  }

  @Test
  func `a collapsed folder hides what it holds`() {
    let rows = model(expanded: [id(101)]).rows

    #expect(rows.map(\.item) == [.rule(id(1)), .folder(id(100)), .rule(id(4))])
    #expect(rows[1].isExpanded == false)
  }

  @Test
  func `the open rule stays listed under a closed folder, at any depth`() {
    let rows = model(expanded: [id(101)], pinned: id(3)).rows

    #expect(rows.map(\.item) == [.rule(id(1)), .folder(id(100)), .rule(id(3)), .rule(id(4))])
    #expect(rows.map(\.depth) == [0, 0, 1, 0])
    #expect(model(pinned: id(3)).rows.map(\.item) == model().rows.map(\.item))
  }

  @Test
  func `a new rule comes last until it is saved, whatever the filters say`() {
    #expect(model(pinned: id(9)).rows.last?.item == .rule(id(9)))
    #expect(model(kind: .rewrite, pinned: id(9)).rows.map(\.item) == [.folder(id(100)), .rule(id(2)), .rule(id(9))])
  }

  @Test
  func `rules under a folder that is off are marked, the folder itself is not`() {
    let offTree = RuleTree(
      folders: [
        .init(id: id(100), name: "Checkout", sortOrder: 1, isEnabled: false),
        .init(id: id(101), parentFolderID: id(100), name: "Errors", sortOrder: 1),
      ],
      rules: [
        .init(id: id(1), kind: .mapLocal, sortOrder: 0),
        .init(id: id(2), kind: .rewrite, folderID: id(100), sortOrder: 0),
        .init(id: id(3), kind: .breakpoint, folderID: id(101), sortOrder: 0),
      ],
    )

    let rows = model(tree: offTree).rows

    let dimmed = rows.filter(\.isUnderOffFolder).map(\.item)
    #expect(dimmed == [.rule(id(2)), .folder(id(101)), .rule(id(3))])
  }

  @Test
  func `search keeps matching rules and opens the folders above them`() {
    let page = model(search: "payment", expanded: [])

    #expect(page.rows.map(\.item) == [.folder(id(100)), .folder(id(101)), .rule(id(3))])
    #expect(page.rows.map(\.isExpanded) == [true, true, false])
    #expect(page.isFiltering)
    #expect(page.visibleRuleCount == 1)
    #expect(page.totalRuleCount == 4)
  }

  @Test
  func `the kind filter shows one kind, with its folders`() {
    let rows = model(kind: .mapLocal).rows

    #expect(rows.map(\.item) == [.rule(id(1)), .rule(id(4))])
  }

  @Test
  func `search and the kind filter combine`() {
    let rows = model(search: "checkout", kind: .rewrite).rows

    #expect(rows.map(\.item) == [.folder(id(100)), .rule(id(2))])
  }

  @Test
  func `move up and down stay within the parent`() {
    let page = model()

    #expect(page.moveUp(.rule(id(2))) == nil)
    #expect(page.moveDown(.rule(id(2))) == .init(folderID: id(100), index: 1))
    #expect(page.moveUp(.folder(id(100))) == .init(folderID: nil, index: 0))
    #expect(page.moveDown(.rule(id(4))) == nil)
  }

  @Test
  func `reordering needs an editable Space with no search, filter or open editor`() {
    #expect(model().canReorder(canEdit: true, isEditing: false))
    #expect(!model().canReorder(canEdit: false, isEditing: false))
    #expect(!model().canReorder(canEdit: true, isEditing: true))
    #expect(!model(search: "cart").canReorder(canEdit: true, isEditing: false))
    #expect(!model(kind: .rewrite).canReorder(canEdit: true, isEditing: false))
  }
}

struct RuleRowTitleTests {
  @Test
  func `an imported scenario drops the folder's operation and its status`() {
    let title = RuleRowTitle.short(
      "POST /v2/events → 400 already-active",
      folderTitle: "POST /v2/events",
      method: "POST",
      status: 400,
    )
    #expect(title == "already-active")
  }

  @Test
  func `outside such a folder only the method the badge shows goes`() {
    let title = RuleRowTitle.short("GET /users → 200 ok", folderTitle: "Mocks", method: "GET", status: 200)
    #expect(title == "/users → 200 ok")
  }

  @Test
  func `a title the badges would empty stays whole`() {
    #expect(RuleRowTitle.short("POST /v2/events", folderTitle: "POST /v2/events", method: "POST", status: 201)
      == "POST /v2/events")
    #expect(RuleRowTitle.short("GET ", folderTitle: nil, method: "GET", status: nil) == "GET ")
    #expect(RuleRowTitle.short("Login mock", folderTitle: nil, method: nil, status: nil) == "Login mock")
    #expect(RuleRowTitle.short("Delete order", folderTitle: nil, method: "DELETE", status: nil) == "Delete order")
  }

  @Test
  func `a folder name is dropped only at a word boundary`() {
    #expect(RuleRowTitle.short("GET /users → 200 ok", folderTitle: "GET /user", method: "GET", status: 200)
      == "/users → 200 ok")
    #expect(RuleRowTitle.short("GET /user: me", folderTitle: "GET /user", method: "GET", status: nil) == "me")
  }

  @Test
  func `the method is dropped by the length it matched`() {
    #expect(RuleRowTitle.short("STRASSE /x", folderTitle: nil, method: "straße", status: nil) == "/x")
  }
}

struct RulesPageDropTests {
  private let folder: UUID = .init(100)
  private let inner: UUID = .init(101)

  private var model: RulesPageModel {
    let tree = RuleTree(
      folders: [
        .init(id: folder, name: "F", sortOrder: 1),
        .init(id: inner, parentFolderID: folder, name: "G", sortOrder: 2),
      ],
      rules: [
        .init(id: UUID(1), kind: .breakpoint, sortOrder: 0),
        .init(id: UUID(2), kind: .breakpoint, folderID: folder, sortOrder: 0),
        .init(id: UUID(3), kind: .breakpoint, folderID: folder, sortOrder: 1),
        .init(id: UUID(4), kind: .breakpoint, folderID: inner, sortOrder: 0),
        .init(id: UUID(5), kind: .breakpoint, sortOrder: 2),
      ],
    )
    return RulesPageModel(tree: tree, rules: [:], expandedFolders: [folder, inner])
  }

  private func target(
    _ item: RuleTree.Item,
    fraction: Double,
    indent: Int = 9,
    moving: [RuleTree.Item] = [.rule(UUID(1))],
  ) -> RulesPageModel.DropTarget? {
    let rows = model.rows
    let index = rows.firstIndex { $0.item == item }!
    return model.dropTarget(
      over: rows[index],
      next: rows.indices.contains(index + 1) ? rows[index + 1] : nil,
      fraction: fraction,
      indent: indent,
      moving: moving,
    )
  }

  @Test
  func `the half of a rule under the pointer picks before or after`() {
    let before = target(.rule(UUID(3)), fraction: 0.2)
    #expect(before == .init(row: .rule(UUID(3)), position: .before, depth: 1, folderID: folder, index: 1))
    let after = target(.rule(UUID(3)), fraction: 0.8)
    #expect(after == .init(row: .rule(UUID(3)), position: .after, depth: 1, folderID: folder, index: 2))
  }

  @Test
  func `a folder's middle is into, its open bottom edge is its first child`() {
    #expect(target(.folder(inner), fraction: 0.5)
      == .init(row: .folder(inner), position: .into, depth: 2, folderID: inner, index: 1))
    #expect(target(.folder(inner), fraction: 0.9)
      == .init(row: .folder(inner), position: .after, depth: 2, folderID: inner, index: 0))
    #expect(target(.folder(folder), fraction: 0.1)
      == .init(row: .folder(folder), position: .before, depth: 0, folderID: nil, index: 0))
  }

  @Test
  func `below a folder's last child the pointer's indent steps out of it`() {
    #expect(target(.rule(UUID(4)), fraction: 0.9, indent: 2)
      == .init(row: .rule(UUID(4)), position: .after, depth: 2, folderID: inner, index: 1))
    #expect(target(.rule(UUID(4)), fraction: 0.9, indent: 1)
      == .init(row: .rule(UUID(4)), position: .after, depth: 1, folderID: folder, index: 3))
    #expect(target(.rule(UUID(4)), fraction: 0.9, indent: 0)
      == .init(row: .rule(UUID(4)), position: .after, depth: 0, folderID: nil, index: 1))
    #expect(target(.rule(UUID(2)), fraction: 0.9, indent: 0)?.folderID == folder)
  }

  @Test
  func `a folder can't land in itself`() {
    #expect(target(.rule(UUID(2)), fraction: 0.2, moving: [.folder(folder)]) == nil)
    #expect(target(.folder(inner), fraction: 0.5, moving: [.folder(folder)]) == nil)
    #expect(target(.folder(folder), fraction: 0.5, moving: [.folder(folder)]) == nil)
    #expect(model.placements([.folder(folder)], into: inner, at: 0).isEmpty)
  }

  @Test
  func `several items land together in tree order`() {
    let moves = model.placements([.rule(UUID(5)), .rule(UUID(1))], into: folder, at: 1)
    #expect(moves.map(\.item) == [.rule(UUID(1)), .rule(UUID(5))])
    #expect(moves.map(\.move) == [.init(folderID: folder, index: 1), .init(folderID: folder, index: 2)])
  }

  @Test
  func `reordering inside one folder counts each move after the last`() {
    let moves = model.placements([.folder(inner), .rule(UUID(2))], into: folder, at: 0)
    #expect(moves.map(\.item) == [.rule(UUID(2)), .folder(inner)])
    #expect(moves.map(\.move) == [.init(folderID: folder, index: 0), .init(folderID: folder, index: 1)])
  }

  @Test
  func `a drag's text carries every row and nothing else`() {
    let items: [RuleTree.Item] = [.rule(UUID(1)), .folder(UUID(100))]
    #expect(RuleDragToken.items(RuleDragToken.token(items)) == items)
    #expect(RuleDragToken.items("https://example.com").isEmpty)
  }

  @Test
  func `a folder carries what's selected inside it`() {
    #expect(model.outermost([.rule(UUID(4)), .folder(inner), .rule(UUID(1))]) == [.rule(UUID(1)), .folder(inner)])
  }
}
