import Foundation
import Testing
import UniformTypeIdentifiers
@testable import SessionsFeature

struct HARDocumentTests {
  @Test(arguments: ["capture.har", "capture.json"])
  func `the open panel takes a HAR file as the system types it`(name: String) throws {
    let type = try contentType(ofFileNamed: name)

    #expect(HARDocument.readableContentTypes.contains { type.conforms(to: $0) })
  }

  private func contentType(ofFileNamed name: String) throws -> UTType {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: name)
    try Data(#"{"log":{"entries":[]}}"#.utf8).write(to: url)
    return try #require(try url.resourceValues(forKeys: [.contentTypeKey]).contentType)
  }
}
