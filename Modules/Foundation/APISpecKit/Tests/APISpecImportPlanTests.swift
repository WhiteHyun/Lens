import Foundation
import ModelCodeKit
import ProxyEngine
import Testing
@testable import APISpecKit

struct APISpecImportPlanTests {
  private func plan(
    _ spec: APISpec,
    rules: [MapLocalRule] = [],
    ledger: APISpecLedger.Entry? = nil,
    servers: [APISpec.Server]? = nil,
  ) -> APISpecImportPlan {
    APISpecImportPlan(
      spec: spec,
      spaceID: BookshopSpec.spaceID,
      servers: servers ?? spec.servers,
      existingRules: rules,
      ledger: ledger,
    )
  }

  private func imported(_ spec: APISpec) -> (rules: [MapLocalRule], ledger: APISpecLedger.Entry) {
    let plan = plan(spec)
    return (plan.changes(selected: plan.defaultSelection).rules.map(\.rule), plan.ledgerEntry(selected: plan.defaultSelection))
  }

  private func row(_ label: String, in plan: APISpecImportPlan) throws -> APISpecImportPlan.Row {
    try #require(plan.rows.first { $0.label == label })
  }

  @Test
  func `a first import makes every scenario a new rule, all ticked`() throws {
    let spec = try BookshopSpec.spec()
    let plan = plan(spec)

    #expect(plan.title == "Bookshop API")
    #expect(plan.groups.map(\.title) == spec.operations.map(\.title))
    #expect(plan.rows.count == 11)
    #expect(plan.count(.new) == 11)
    #expect(plan.defaultSelection == Set(plan.rows.map(\.id)))

    let duplicate = try row("400 duplicate-isbn", in: plan)
    #expect(duplicate.summary == "The ISBN is taken")
    #expect(duplicate.statusCode == 400)
    #expect(duplicate.rule?.name == "POST /books → 400 duplicate-isbn")
    #expect(try row("default", in: plan).isStatusAssumed)
  }

  @Test
  func `the writes are the spec's folder, a folder per operation, and the rules in them`() throws {
    let spec = try BookshopSpec.spec()
    let plan = plan(spec)
    let changes = plan.changes(selected: plan.defaultSelection)

    #expect(changes.folders.map(\.name) == ["Bookshop API"] + spec.operations.map(\.title))
    #expect(changes.folders[0].parentID == nil)
    #expect(changes.folders.dropFirst().allSatisfy { $0.parentID == plan.specFolderID })
    #expect(changes.rules.count == 11)
    #expect(changes.rules.allSatisfy { !$0.rule.isEnabled })
    #expect(changes.deletedRuleIDs.isEmpty)

    let one = try row("204", in: plan)
    let partial = plan.changes(selected: [one.id])
    #expect(partial.rules.map(\.rule.name) == ["DELETE /books/{book_id} → 204"])
    #expect(partial.folders.map(\.name) == ["Bookshop API", "DELETE /books/{book_id}"])
    #expect(plan.changes(selected: []).isEmpty)
  }

  @Test
  func `importing the same spec again changes nothing`() throws {
    let spec = try BookshopSpec.spec()
    let first = imported(spec)
    let again = plan(spec, rules: first.rules, ledger: first.ledger)

    #expect(again.count(.unchanged) == 11)
    #expect(again.defaultSelection.isEmpty)
    #expect(again.changes(selected: Set(again.rows.map(\.id))).isEmpty)
    #expect(again.ledgerEntry(selected: []) == first.ledger)
  }

  @Test
  func `a switched-on scenario is still unchanged`() throws {
    let spec = try BookshopSpec.spec()
    var first = imported(spec)
    first.rules[0].isEnabled = true

    #expect(plan(spec, rules: first.rules, ledger: first.ledger).count(.unchanged) == 11)
  }

  @Test
  func `a body the spec changed is an update, ticked, and a scenario it added is new`() throws {
    let spec = try BookshopSpec.spec()
    let first = imported(spec)
    let changed = try BookshopSpec.spec(
      BookshopSpec.yaml(inserting: ["bad-price:", "  value: { msg: price must be positive }"], before: "duplicate-isbn:")
        .replacingOccurrences(of: "msg: title is required", with: "msg: title must not be empty")
    )
    let again = plan(changed, rules: first.rules, ledger: first.ledger)

    let updated = try row("400 missing-title", in: again)
    #expect(updated.change == .updated)
    #expect(updated.rule?.responseBody?.contains("must not be empty") == true)
    #expect(updated.existing?.responseBody?.contains("is required") == true)
    #expect(try row("400 bad-price", in: again).change == .new)
    #expect(again.count(.unchanged) == 10)
    #expect(try again.defaultSelection == [updated.id, row("400 bad-price", in: again).id])

    let changes = again.changes(selected: again.defaultSelection)
    #expect(changes.rules.map(\.rule.name) == ["POST /books → 400 missing-title", "POST /books → 400 bad-price"])
    #expect(changes.folders.map(\.name) == ["Bookshop API", "POST /books"])
  }

  @Test
  func `a rule edited by hand is marked, not ticked, and stays edited until replaced`() throws {
    let spec = try BookshopSpec.spec()
    var first = imported(spec)
    let index = try #require(first.rules.firstIndex { $0.name == "POST /books → 400 missing-title" })
    first.rules[index].responseBody = "{ \"msg\": \"my own words\" }"
    first.rules[index].name = "Renamed by me"

    let again = plan(spec, rules: first.rules, ledger: first.ledger)
    let edited = try row("400 missing-title", in: again)
    #expect(edited.change == .edited)
    #expect(again.defaultSelection.isEmpty)

    let kept = again.ledgerEntry(selected: [])
    #expect(kept == first.ledger)
    #expect(plan(spec, rules: first.rules, ledger: kept).count(.edited) == 1)

    let replaced = again.changes(selected: [edited.id])
    #expect(replaced.rules.map(\.rule.name) == ["POST /books → 400 missing-title"])
    #expect(replaced.folders.isEmpty)
  }

  @Test
  func `without this Mac's record a differing rule counts as edited`() throws {
    let spec = try BookshopSpec.spec()
    var first = imported(spec)
    first.rules[0].statusCode = 202

    let again = plan(spec, rules: first.rules, ledger: nil)
    #expect(again.count(.edited) == 1)
    #expect(again.count(.unchanged) == 10)
    #expect(again.defaultSelection.isEmpty)
  }

  @Test
  func `a scenario the spec dropped is a removal: ticked when untouched, not when edited`() throws {
    let spec = try BookshopSpec.spec()
    var first = imported(spec)
    let smaller = try BookshopSpec.spec(
      BookshopSpec.yaml(removing: "missing-title:", lines: 4).replacingOccurrences(of: "250:", with: "251:")
    )
    let editedIndex = try #require(first.rules.firstIndex { $0.name == "GET /books/{book_id} → 250" })
    first.rules[editedIndex].responseBody = "{}"
    let own = MapLocalRule(name: "Mine", matchPattern: "^x$", responseSource: .inlineBody, responseBody: "")

    let again = plan(smaller, rules: first.rules + [own], ledger: first.ledger)
    let gone = try row("400 missing-title", in: again)
    let goneEdited = try row("250", in: again)
    #expect(gone.change == .removed)
    #expect(gone.rule == nil)
    #expect(goneEdited.change == .removed)
    #expect(again.count(.removed) == 2)
    #expect(try row("251", in: again).change == .new)
    #expect(again.groups.first { $0.title == "POST /books" }?.rows.last?.id == gone.id)
    #expect(again.defaultSelection.contains(gone.id))
    #expect(!again.defaultSelection.contains(goneEdited.id))

    let changes = again.changes(selected: again.defaultSelection)
    #expect(changes.deletedRuleIDs == [gone.id])

    let after = again.ledgerEntry(selected: again.defaultSelection)
    #expect(after.rules[gone.id] == nil)
    #expect(after.rules[goneEdited.id] == first.ledger.rules[goneEdited.id])
  }

  @Test
  func `an operation the spec dropped lists its rules under its old name`() throws {
    let spec = try BookshopSpec.spec()
    let first = imported(spec)
    let smaller = try BookshopSpec.spec(BookshopSpec.yaml(removing: "delete:", lines: 4))

    let again = plan(smaller, rules: first.rules, ledger: first.ledger)
    let group = try #require(again.groups.last)
    #expect(group.title == "DELETE /books/{book_id}")
    #expect(!group.isInSpec)
    #expect(group.method == "DELETE")
    #expect(group.path == "/books/{book_id}")
    #expect(group.rows.map(\.label) == ["204"])
    #expect(group.rows.map(\.change) == [.removed])
  }

  @Test
  func `a dropped operation is named by a rule that kept its name, not a renamed one`() throws {
    let spec = try BookshopSpec.spec()
    var first = imported(spec)
    let index = try #require(first.rules.firstIndex { $0.name == "GET /books/{book_id} → 200" })
    first.rules[index].name = "Aaa my test"
    let smaller = try BookshopSpec.spec(BookshopSpec.yaml(removing: "/books/{book_id}:", lines: 33))

    let again = plan(smaller, rules: first.rules, ledger: first.ledger)
    let group = try #require(again.groups.first { $0.title == "GET /books/{book_id}" })
    #expect(!group.isInSpec)
    #expect(group.path == "/books/{book_id}")
    #expect(group.rows.map(\.label) == ["Aaa my test", "250", "404 unknown-book", "5XX"])
  }

  @Test
  func `another spec under the same title doesn't tick the first one's rules for deletion`() throws {
    let spec = try BookshopSpec.spec()
    let first = imported(spec)
    let other = try BookshopSpec.spec("""
      openapi: 3.0.3
      info: { title: Bookshop API }
      paths:
        /orders:
          get:
            responses:
              '200': { description: ok }
      """)

    let again = plan(other, rules: first.rules, ledger: first.ledger, servers: [])
    #expect(again.count(.removed) == 11)
    #expect(again.count(.new) == 1)
    #expect(try again.defaultSelection == [row("200", in: again).id])
  }

  @Test
  func `a rule the person deleted is new again, and its record goes`() throws {
    let spec = try BookshopSpec.spec()
    var first = imported(spec)
    let deleted = first.rules.removeFirst()

    let again = plan(spec, rules: first.rules, ledger: first.ledger)
    #expect(again.count(.new) == 1)
    #expect(again.count(.removed) == 0)
    #expect(again.ledgerEntry(selected: []).rules[deleted.id] == nil)
  }

  @Test
  func `a scenario left unticked is not ticked the next time`() throws {
    let spec = try BookshopSpec.spec()
    let first = plan(spec)
    let skipped = try row("default", in: first)
    let selection = first.defaultSelection.subtracting([skipped.id])
    let ledger = first.ledgerEntry(selected: selection)

    #expect(ledger.skipped == [skipped.id])
    #expect(ledger.rules.count == 10)

    let again = plan(spec, rules: first.changes(selected: selection).rules.map(\.rule), ledger: ledger)
    #expect(try row("default", in: again).change == .new)
    #expect(again.defaultSelection.isEmpty)
  }

  @Test
  func `choosing other servers updates every pattern and is remembered`() throws {
    let spec = try BookshopSpec.spec()
    let first = imported(spec)
    #expect(first.ledger.servers == ["https://dev.bookshop.example/api", "https://staging.bookshop.example/api/"])

    let devOnly = plan(spec, rules: first.rules, ledger: first.ledger, servers: [spec.servers[0]])
    #expect(devOnly.count(.updated) == 11)
    #expect(devOnly.ledgerEntry(selected: devOnly.defaultSelection).servers == ["https://dev.bookshop.example/api"])
  }

  @Test
  func `the record survives being saved`() throws {
    let spec = try BookshopSpec.spec()
    let ledger = APISpecLedger(specs: [plan(spec).specFolderID: imported(spec).ledger])

    let decoded = try JSONDecoder().decode(APISpecLedger.self, from: JSONEncoder().encode(ledger))
    #expect(decoded == ledger)
  }
}

@MainActor
struct APISpecImportRunnerTests {
  @MainActor
  final class Space {
    var rules: [MapLocalRule] = []
    var folders: [UUID: (name: String, parentID: UUID?)] = [:]
    var placement: [UUID: [UUID]] = [:]
    var failingMove = false
    var progress: [APISpecImportProgress] = []

    var runner: APISpecImportRunner {
      APISpecImportRunner(
        folderExists: { self.folders[$0] != nil },
        createFolder: { id, name, parentID in
          if let parentID, self.folders[parentID] == nil {
            return false
          }
          self.folders[id] = (name, parentID)
          return true
        },
        rules: { self.rules },
        save: { rules in
          self.rules = rules
          return true
        },
        itemCount: { self.placement[$0, default: []].count },
        moveRule: { ruleID, folderID, index in
          guard !self.failingMove, self.folders[folderID] != nil else { return false }
          self.placement[folderID, default: []].insert(ruleID, at: index)
          return true
        },
        deleteFolder: { id in
          self.folders[id] = nil
          self.placement[id] = nil
          return true
        },
        progress: { self.progress.append($0) },
        saveSchemas: { schemas in
          for (id, schema) in schemas where self.rules.contains(where: { $0.id == id }) {
            self.schemas[id] = schema
          }
          return true
        },
      )
    }

    var schemas: [UUID: ModelSchema] = [:]
  }

  @Test
  func `an import keeps each scenario's schema with its rule, and again only where it changed`() async throws {
    let spec = try BookshopSpec.spec()
    let space = Space()
    let first = plan(spec, in: space)
    var changes = first.changes(selected: first.defaultSelection)
    changes.schemas = first.schemaChanges(selected: first.defaultSelection, existing: [:])
    #expect(!changes.schemas.isEmpty)
    #expect(await space.runner.run(changes))
    #expect(space.schemas.count == changes.schemas.values.count { $0 != nil })
    #expect(Set(space.schemas.keys).isSubset(of: Set(space.rules.map(\.id))))

    let ledger = first.ledgerEntry(selected: first.defaultSelection)
    let again = plan(spec, in: space, ledger: ledger)
    #expect(again.schemaChanges(selected: again.defaultSelection, existing: space.schemas).isEmpty)

    let kept = space.schemas
    space.schemas = [:]
    var schemaOnly = again.changes(selected: again.defaultSelection)
    schemaOnly.schemas = again.schemaChanges(selected: again.defaultSelection, existing: [:])
    #expect(schemaOnly.rules.isEmpty)
    #expect(!schemaOnly.isEmpty)
    let rulesBefore = space.rules
    #expect(await space.runner.run(schemaOnly))
    #expect(space.schemas == kept)
    #expect(space.rules == rulesBefore)
  }

  @Test
  func `a scenario left unticked gets no schema until its rule is in the Space`() throws {
    let spec = try BookshopSpec.spec()
    let plan = plan(spec, in: Space())
    #expect(plan.schemaChanges(selected: [], existing: [:]).isEmpty)
  }

  private func plan(_ spec: APISpec, in space: Space, ledger: APISpecLedger.Entry? = nil) -> APISpecImportPlan {
    APISpecImportPlan(
      spec: spec,
      spaceID: BookshopSpec.spaceID,
      servers: spec.servers,
      existingRules: space.rules,
      ledger: ledger,
    )
  }

  @Test
  func `an import makes the folders and puts each rule in its operation's folder, in order`() async throws {
    let spec = try BookshopSpec.spec()
    let space = Space()
    let plan = plan(spec, in: space)

    #expect(await space.runner.run(plan.changes(selected: plan.defaultSelection)))

    #expect(space.rules.count == 11)
    #expect(space.rules.allSatisfy { !$0.isEnabled })
    #expect(space.folders.count == 5)
    #expect(space.folders[plan.specFolderID]?.name == "Bookshop API")
    let names = Dictionary(space.rules.map { ($0.id, $0.name) }) { first, _ in first }
    #expect(space.placement[plan.groups[0].id]?.compactMap { names[$0] } == [
      "POST /books → 201",
      "POST /books → 400 missing-title",
      "POST /books → 400 duplicate-isbn",
      "POST /books → 471 supplier-empty",
      "POST /books → default",
    ])
  }

  @Test
  func `importing again replaces a rule where it is, keeps its switch, and deletes what was dropped`() async throws {
    let spec = try BookshopSpec.spec()
    let space = Space()
    let first = plan(spec, in: space)
    #expect(await space.runner.run(first.changes(selected: first.defaultSelection)))
    let ledger = first.ledgerEntry(selected: first.defaultSelection)
    let own = MapLocalRule(name: "Mine", matchPattern: "^x$", responseSource: .inlineBody, responseBody: "")
    space.rules.insert(own, at: 0)
    let onIndex = try #require(space.rules.firstIndex { $0.name == "POST /books → 400 missing-title" })
    space.rules[onIndex].isEnabled = true
    let placedBefore = space.placement

    let changed = try BookshopSpec.spec(
      BookshopSpec.yaml(removing: "delete:", lines: 4)
        .replacingOccurrences(of: "msg: title is required", with: "msg: title must not be empty")
    )
    let again = plan(changed, in: space, ledger: ledger)
    #expect(await space.runner.run(again.changes(selected: again.defaultSelection)))

    #expect(space.rules.count == 11)
    #expect(space.rules[0] == own)
    let updated = space.rules[onIndex]
    #expect(updated.name == "POST /books → 400 missing-title")
    #expect(updated.isEnabled)
    #expect(updated.responseBody?.contains("must not be empty") == true)
    #expect(!space.rules.contains { $0.name.hasPrefix("DELETE") })
    #expect(space.placement == placedBefore)
  }

  @Test
  func `a folder the person deleted is made again for a new rule`() async throws {
    let spec = try BookshopSpec.spec()
    let space = Space()
    let first = plan(spec, in: space)
    #expect(await space.runner.run(first.changes(selected: first.defaultSelection)))
    let group = first.groups[2]
    space.folders[group.id] = nil
    space.rules.removeAll { $0.name.hasPrefix("DELETE") }

    let again = plan(spec, in: space, ledger: first.ledgerEntry(selected: first.defaultSelection))
    #expect(again.count(.new) == 1)
    #expect(await space.runner.run(again.changes(selected: again.defaultSelection)))
    #expect(space.folders[group.id]?.name == "DELETE /books/{book_id}")
    #expect(space.folders[group.id]?.parentID == first.specFolderID)
  }

  @Test
  func `a replaced rule that vanished with its folder comes back at the top level, and the rest goes on`() async throws {
    let spec = try BookshopSpec.spec()
    let space = Space()
    let first = plan(spec, in: space)
    #expect(await space.runner.run(first.changes(selected: first.defaultSelection)))
    let changed = try BookshopSpec.spec(
      BookshopSpec.yaml(inserting: ["bad-price:", "  value: { msg: price must be positive }"], before: "duplicate-isbn:")
        .replacingOccurrences(of: "archived:", with: "is_archived:")
    )
    let again = plan(changed, in: space, ledger: first.ledgerEntry(selected: first.defaultSelection))
    #expect(again.count(.updated) == 1)
    let folderID = first.groups[1].id
    space.folders[folderID] = nil
    space.placement[folderID] = nil
    space.rules.removeAll { $0.name == "GET /books/{book_id} → 250" }

    #expect(await space.runner.run(again.changes(selected: again.defaultSelection)))
    let back = try #require(space.rules.first { $0.name == "GET /books/{book_id} → 250" })
    #expect(!back.isEnabled)
    #expect(back.responseBody?.contains("is_archived") == true)
    #expect(space.folders[folderID] == nil)
    #expect(space.placement[folderID] == nil)
    let names = Dictionary(space.rules.map { ($0.id, $0.name) }) { first, _ in first }
    #expect(space.placement[first.groups[0].id]?.compactMap { names[$0] }.last == "POST /books → 400 bad-price")
  }

  @Test
  func `a dropped operation's folder goes with its last rule, unless something else is in it`() async throws {
    let spec = try BookshopSpec.spec()
    let space = Space()
    let first = plan(spec, in: space)
    #expect(await space.runner.run(first.changes(selected: first.defaultSelection)))
    let deleteGroup = first.groups[2].id
    let readGroup = first.groups[1].id
    let own = MapLocalRule(name: "Mine", matchPattern: "^x$", responseSource: .inlineBody, responseBody: "")
    space.rules.append(own)
    space.placement[readGroup, default: []].append(own.id)

    let smaller = try BookshopSpec.spec(
      BookshopSpec.yaml(removing: "/books/{book_id}:", lines: 33)
    )
    let again = plan(smaller, in: space, ledger: first.ledgerEntry(selected: first.defaultSelection))
    let changes = again.changes(selected: again.defaultSelection)
    #expect(Set(changes.emptiedFolderIDs) == [deleteGroup, readGroup])

    let deleted = Set(changes.deletedRuleIDs)
    for id in space.placement.keys {
      space.placement[id]?.removeAll { deleted.contains($0) }
    }
    #expect(await space.runner.run(changes))
    #expect(space.folders[deleteGroup] == nil)
    #expect(space.folders[readGroup] != nil)
  }

  @Test
  func `a failed write stops the import and says so`() async throws {
    let spec = try BookshopSpec.spec()
    let space = Space()
    space.failingMove = true
    let plan = plan(spec, in: space)

    #expect(await !space.runner.run(plan.changes(selected: plan.defaultSelection)))
    #expect(space.rules.allSatisfy { !$0.isEnabled })
  }

  @Test
  func `nothing ticked writes nothing`() async throws {
    let space = Space()
    let plan = try plan(BookshopSpec.spec(), in: space)

    #expect(await space.runner.run(plan.changes(selected: [])))
    #expect(space.rules.isEmpty)
    #expect(space.folders.isEmpty)
  }

  @Test
  func `progress counts every write up to the total`() async throws {
    let spec = try BookshopSpec.spec()
    let space = Space()
    let plan = plan(spec, in: space)
    let changes = plan.changes(selected: plan.defaultSelection)

    #expect(await space.runner.run(changes))
    let total = changes.folders.count + 1 + changes.rules.count
    #expect(space.progress.first == APISpecImportProgress(done: 0, total: total))
    #expect(space.progress.last == APISpecImportProgress(done: total, total: total))
    #expect(space.progress.map(\.done) == Array(0 ... total))
  }
}

struct ImportLineageTests {
  private var space: UUID {
    BookshopSpec.spaceID
  }

  private var fresh: UUID {
    UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!
  }

  private func ruleIDs(_ spec: APISpec, lineage: ScenarioRules.Lineage) -> Set<UUID> {
    Set(spec.operations.flatMap { operation in
      operation.scenarios.map {
        ScenarioRules.ruleID(spaceID: space, specTitle: spec.title, operation: operation, scenario: $0, lineage: lineage)
      }
    })
  }

  @Test
  func `an import made before lineages keeps its ids`() throws {
    let spec = try BookshopSpec.spec()
    let lineage = ScenarioRules.lineage(
      for: spec,
      spaceID: space,
      existingRuleIDs: ruleIDs(spec, lineage: .legacy),
      folderIDs: [ScenarioRules.specFolderID(spaceID: space, specTitle: spec.title)],
      newFolderID: fresh,
    )
    #expect(lineage == .legacy)
  }

  @Test
  func `a later import finds the lineage its rules have`() throws {
    let spec = try BookshopSpec.spec()
    let folder = UUID()
    let lineage = ScenarioRules.lineage(
      for: spec,
      spaceID: space,
      existingRuleIDs: ruleIDs(spec, lineage: .folder(folder)),
      folderIDs: [UUID(), folder],
      newFolderID: fresh,
    )
    #expect(lineage == .folder(folder))
    #expect(ScenarioRules.specFolderID(spaceID: space, specTitle: spec.title, lineage: lineage) == folder)
  }

  @Test
  func `with its rules deleted an import starts a new lineage, even if folders remain`() throws {
    let spec = try BookshopSpec.spec()
    let legacyFolder = ScenarioRules.specFolderID(spaceID: space, specTitle: spec.title)
    let lineage = ScenarioRules.lineage(
      for: spec,
      spaceID: space,
      existingRuleIDs: [],
      folderIDs: [legacyFolder],
      newFolderID: fresh,
    )
    #expect(lineage == .folder(fresh))
    #expect(ruleIDs(spec, lineage: lineage).isDisjoint(with: ruleIDs(spec, lineage: .legacy)))

    let plan = APISpecImportPlan(
      spec: spec,
      spaceID: space,
      servers: spec.servers,
      existingRules: [],
      ledger: nil,
      lineage: lineage,
    )
    let changes = plan.changes(selected: plan.defaultSelection)
    #expect(plan.specFolderID == fresh)
    #expect(changes.folders.first?.id == fresh)
    #expect(Set(changes.rules.map(\.rule.id)) == ruleIDs(spec, lineage: lineage))
  }

  @Test
  func `a deleted operation comes back under new ids, and stays found`() throws {
    let spec = try BookshopSpec.spec()
    let first = APISpecImportPlan(spec: spec, spaceID: space, servers: spec.servers, existingRules: [], ledger: nil)
    let firstChanges = first.changes(selected: first.defaultSelection)
    let ledger = first.ledgerEntry(selected: first.defaultSelection)
    let deletedGroup = try #require(first.groups.first)
    let deletedIDs = Set(deletedGroup.rows.map(\.id))
    let remaining = firstChanges.rules.map(\.rule).filter { !deletedIDs.contains($0.id) }
    let folders = Set(firstChanges.folders.map(\.id)).subtracting([deletedGroup.id])
    let seed = UUID()

    let again = APISpecImportPlan(
      spec: spec,
      spaceID: space,
      servers: spec.servers,
      existingRules: remaining,
      ledger: ledger,
      existingFolderIDs: folders,
      replacementSeed: seed,
    )
    let group = try #require(again.groups.first)
    #expect(group.id != deletedGroup.id)
    #expect(Set(group.rows.map(\.id)).isDisjoint(with: deletedIDs))
    #expect(group.rows.allSatisfy { $0.change == .new })
    #expect(again.groups.dropFirst().allSatisfy { $0.rows.allSatisfy { $0.change == .unchanged } })
    #expect(again.specFolderID == first.specFolderID)
    #expect(again.ledgerKey == first.specFolderID)

    let changes = again.changes(selected: again.defaultSelection)
    let rules = remaining + changes.rules.map(\.rule)
    let third = APISpecImportPlan(
      spec: spec,
      spaceID: space,
      servers: spec.servers,
      existingRules: rules,
      ledger: again.ledgerEntry(selected: again.defaultSelection),
      existingFolderIDs: folders.union([group.id]),
      replacementSeed: UUID(),
    )
    #expect(third.count(.unchanged) == third.rows.count)
    #expect(third.groups.first?.id == group.id)
  }

  @Test
  func `a deleted spec folder comes back under a new id, keeping its record`() throws {
    let spec = try BookshopSpec.spec()
    let first = APISpecImportPlan(spec: spec, spaceID: space, servers: spec.servers, existingRules: [], ledger: nil)
    let changes = first.changes(selected: first.defaultSelection)
    let operationFolders = Set(changes.folders.map(\.id)).subtracting([first.specFolderID])

    let again = APISpecImportPlan(
      spec: spec,
      spaceID: space,
      servers: spec.servers,
      existingRules: changes.rules.map(\.rule),
      ledger: first.ledgerEntry(selected: first.defaultSelection),
      existingFolderIDs: operationFolders,
      replacementSeed: UUID(),
    )
    #expect(again.specFolderID != first.specFolderID)
    #expect(again.ledgerKey == first.specFolderID)
  }
}

@MainActor
struct APISpecImportPlacementTests {
  @Test
  func `new rules go to their folders in one call`() async throws {
    let spec = try BookshopSpec.spec()
    let space = APISpecImportRunnerTests.Space()
    let plan = APISpecImportPlan(
      spec: spec,
      spaceID: BookshopSpec.spaceID,
      servers: spec.servers,
      existingRules: [],
      ledger: nil,
    )
    let changes = plan.changes(selected: plan.defaultSelection)
    var calls = [[(ruleID: UUID, folderID: UUID)]]()
    var runner = space.runner
    runner.moveRule = { _, _, _ in
      Issue.record("moved one at a time")
      return false
    }
    runner.placeRules = { placements in
      calls.append(placements)
      for placement in placements {
        space.placement[placement.folderID, default: []].append(placement.ruleID)
      }
      return true
    }

    #expect(await runner.run(changes))
    #expect(calls.count == 1)
    #expect(calls.first?.map(\.ruleID) == changes.rules.map(\.rule.id))
    #expect(space.progress.last?.done == space.progress.last?.total)
  }
}
