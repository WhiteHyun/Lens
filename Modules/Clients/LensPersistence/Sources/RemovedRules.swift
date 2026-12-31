import Foundation
import LensDatabase
import LensFoundation

public nonisolated struct RemovedRules: Codable, Equatable, Sendable {
  public var item: RuleTree.Item
  public var spaceID: UUID
  public var parentFolderID: UUID?
  public var index: Int
  public var folders: [RuleFolderRecord]
  public var breakpoints: [BreakpointRuleRecord]
  public var mapLocal: [MapLocalRuleRecord]
  public var rewrite: [RewriteRuleRecord]
  public var files: [MapLocalFileBindingRecord]
  public var schemas: [MapLocalRuleSchemaRecord]
  public var devices: [RuleDeviceRecord]

  public init(
    item: RuleTree.Item,
    spaceID: UUID,
    parentFolderID: UUID? = nil,
    index: Int = 0,
    folders: [RuleFolderRecord] = [],
    breakpoints: [BreakpointRuleRecord] = [],
    mapLocal: [MapLocalRuleRecord] = [],
    rewrite: [RewriteRuleRecord] = [],
    files: [MapLocalFileBindingRecord] = [],
    schemas: [MapLocalRuleSchemaRecord] = [],
    devices: [RuleDeviceRecord] = [],
  ) {
    self.item = item
    self.spaceID = spaceID
    self.parentFolderID = parentFolderID
    self.index = index
    self.folders = folders
    self.breakpoints = breakpoints
    self.mapLocal = mapLocal
    self.rewrite = rewrite
    self.files = files
    self.schemas = schemas
    self.devices = devices
  }
}
