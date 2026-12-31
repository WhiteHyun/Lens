import AppFeature
import AppKit
import CommandBarFeature
import ComposableArchitecture
import Foundation
import LensDatabase
import LensMCPServer
import LensPersistence
import ProxyEngine
import SessionsFeature
import ToastUI
import WorkspaceChromeUI

extension AppState {
  func importHARMenuItemSelected() {
    guard !isOnboarding, !isMainWindowCovered else { return }
    bringMainWindowForward()
    appStore.send(.sessions(.importButtonTapped))
  }

  func importHARCommand() -> AppCommand {
    AppCommand(command: Command(
      id: "capture.importHAR",
      title: "Import HAR…",
      kind: .action,
      symbol: "tray.and.arrow.down",
      shortcut: "⌘O",
      keywords: ["open", "file", "session", "load"],
    )) { [weak self] in self?.importHARMenuItemSelected() }
  }

  func openHARFiles(_ files: [URL]) {
    guard !files.isEmpty else { return }
    if appStore.sessions.takesImports != false {
      showSessionsForImport()
    }
    if mainWindow != nil, !isOnboarding {
      bringMainWindowForward()
    }
    for file in files {
      appStore.send(.sessions(.importFileChosen(file)))
    }
  }

  private func showSessionsForImport() {
    guard !isMainWindowCovered || mainWindow?.attachedSheet is NSOpenPanel else { return }
    rememberPlace(on: .sessions, unless: !captureRunLibrary.isViewingSnapshot)
    uncoverPage()
    closeOpenedSession()
    selectedSidebarSection = .sessions
    pageKeyboard.giveToListOnceFree()
  }

  func importRefused() {
    guard takesSessions() else { return }
    ToastCenter.shared.show(String(localized: "This Space is read-only"), kind: .failure)
  }

  func takesSessions() -> Bool {
    guard isTeamSpace(activeSpaceId) else { return true }
    ToastCenter.shared.show(String(localized: "Team Spaces don’t keep sessions"), kind: .failure)
    return false
  }

  func importHadProblems(_ title: String) {
    Task { [weak self] in
      for await isCovered in Observations({ [weak self] in self?.isMainWindowCovered == true }) where !isCovered {
        break
      }
      guard let self, selectedSidebarSection != .sessions, appStore.sessions.alert != nil else { return }
      ToastCenter.shared.show(title, kind: .failure, action: String(localized: "Show")) { [weak self] in
        self?.showSessionsForImport()
        self?.bringMainWindowForward()
      }
    }
  }
}

extension AppState {
  func importHAR(from url: URL, spaceId: UUID) async throws -> HARImportSummary {
    let result = try await Task.detached(priority: .userInitiated) {
      let isScoped = url.startAccessingSecurityScopedResource()
      defer {
        if isScoped {
          url.stopAccessingSecurityScopedResource()
        }
      }
      return try HARImport.decode(Data(contentsOf: url))
    }.value
    let transactions = result.transactions.map(Self.transaction(from:))

    var metadata = CaptureMetadata()
    metadata.name = url.deletingPathExtension().lastPathComponent
    metadata.notes = "Imported from \(url.lastPathComponent)" + (result.creator.map { ", written by \($0)." } ?? ".")
    guard let saved = captureRunLibrary.saveCapture(metadata: metadata, transactions: transactions, spaceId: spaceId)
    else {
      let message = captureRunLibrary.lastError ?? String(localized: "The session couldn’t be saved.")
      captureRunLibrary.lastError = nil
      throw HARImportSaveError(message: message)
    }
    return HARImportSummary(
      runID: saved.id,
      requestCount: transactions.count,
      skippedCount: result.skippedCount,
    )
  }

  private static func transaction(from snapshot: TransactionSnapshot) -> HttpTransaction {
    let transaction = HttpTransaction(
      id: snapshot.id,
      sequenceNumber: snapshot.sequenceNumber,
      startTime: snapshot.startTime,
      method: snapshot.method,
      url: snapshot.url,
      host: snapshot.host,
      requestHeaders: snapshot.requestHeaders,
      requestBody: snapshot.requestBody,
      requestSize: snapshot.requestSize,
      isHTTPS: snapshot.isHTTPS,
      connectionState: snapshot.connectionState,
    )
    transaction.statusCode = snapshot.statusCode
    transaction.statusMessage = snapshot.statusMessage
    transaction.responseHeaders = snapshot.responseHeaders
    transaction.responseBody = snapshot.responseBody
    transaction.responseSize = snapshot.responseSize
    transaction.hasResponseBody = snapshot.responseBody != nil
    transaction.requestSentTime = snapshot.requestSentTime
    transaction.firstByteTime = snapshot.firstByteTime
    transaction.completionTime = snapshot.completionTime
    transaction.contentType = snapshot.contentType
    return transaction
  }
}

struct HARImportSaveError: LocalizedError {
  let message: String

  var errorDescription: String? {
    message
  }
}
