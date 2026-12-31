import Foundation
import LensDatabase
import LensMCPProtocol

struct TeamDraftJournal {
  struct Entry: Codable {
    let base: TeamState
    let draft: TeamDocument
    let live: Bool
    let submitted: TeamDocument?
    let keepOffline: Bool
    var textRuns: TeamTextStore.Layouts?
  }

  private let directory: URL

  init(root: URL? = nil, backend: URL, user: UUID, host: UUID) {
    let location = root ?? URL.applicationSupportDirectory.appending(path: LensPreferences.dataFolder)
    let namespace = AuthCredentialStoreNamespace.supabase(bundleIdentifier: "", baseURL: backend)
    directory = location.appending(path: "TeamDrafts")
      .appending(path: namespace.account)
      .appending(path: user.uuidString)
      .appending(path: host.uuidString, directoryHint: .isDirectory)
  }

  private func file(_ team: UUID) -> URL {
    directory.appending(path: team.uuidString + ".json")
  }

  func read(_ team: UUID) throws -> Entry? {
    let url = file(team)
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    let entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: url))
    guard entry.base.id == team, let document = entry.base.document, entry.base.role != .viewer
    else { throw TeamSpaceClient.Failure.invalid }
    try document.validate(publishing: false)
    return entry
  }

  func ids() throws -> [UUID] {
    guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
    return try FileManager.default.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: nil,
      options: .skipsHiddenFiles,
    ).filter { $0.pathExtension == "json" }.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
  }

  func remove(_ team: UUID) throws {
    let url = file(team)
    if FileManager.default.fileExists(atPath: url.path) {
      try FileManager.default.removeItem(at: url)
    }
  }

  func write(_ entry: Entry) throws {
    let team = entry.base.id
    guard entry.keepOffline || entry.draft != entry.base.document || entry.submitted != nil else {
      try remove(team)
      return
    }
    try FileManager.default.createDirectory(
      at: directory,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700],
    )
    let bytes = try JSONEncoder().encode(entry)
    try bytes.write(to: file(team), options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(team).path)
  }
}
