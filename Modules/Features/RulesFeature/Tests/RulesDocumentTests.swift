import Foundation
import Testing
import UniformTypeIdentifiers
@testable import RulesFeature

struct RulesDocumentTests {
  @Test(arguments: ["export.lensrules", "export.json"])
  func `the open panel takes a rules file as the system types it`(name: String) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: name)
    try Data("{}".utf8).write(to: url)
    let type = try #require(try url.resourceValues(forKeys: [.contentTypeKey]).contentType)

    #expect(RulesDocument.readableContentTypes.contains { type.conforms(to: $0) })
  }
}
