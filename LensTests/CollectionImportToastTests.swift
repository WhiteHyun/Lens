import Foundation
import LensDatabase
import LensPersistence
import SpaceAccessClient
import Testing
@testable import Lens
@testable import ToastUI

@MainActor
struct CollectionImportToastTests {
  private func makeAppState() throws -> AppState {
    let persistence = try PersistenceManager(database: LensDatabase.makeTemporary())
    persistence.ensureDefaultSpace()
    return AppState(persistence: persistence, spaceAccess: .personal)
  }

  @Test
  func `an import says how many requests came in and which collection has them`() throws {
    let appState = try makeAppState()
    appState.requestsImported(42, into: "Backoffice")
    try expectToast("Imported 42 requests to “Backoffice”")
    appState.requestsImported(1, into: "Backoffice")
    try expectToast("Imported 1 request to “Backoffice”")
    appState.environmentImported("Staging")
    try expectToast("Imported environment “Staging”")
  }

  private func expectToast(_ message: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
    let toast = try #require(ToastCenter.shared.queue.toasts.last, sourceLocation: sourceLocation)
    #expect(toast.message == message, sourceLocation: sourceLocation)
    #expect(toast.kind == .success, sourceLocation: sourceLocation)
    #expect(toast.actionTitle == nil, sourceLocation: sourceLocation)
    ToastCenter.shared.dismiss(toast.id)
  }
}
