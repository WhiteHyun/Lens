import Foundation
import LensDatabase
import LensFoundation
import LensPersistence
import ProxyEngine

@Observable
@MainActor
final class CaptureRunLibrary {
  private(set) var openedRun: CaptureRunSummary?

  private(set) var openedRunRules: CapturedRuleSet?

  private(set) var snapshotTransactions: [HttpTransaction] = []

  private(set) var reading: SessionReading = .init()

  var lastError: String?

  @ObservationIgnored private let captureStore: CaptureStore?
  @ObservationIgnored private var hydratedIDs: Set<UUID> = []
  @ObservationIgnored private var deletedEarlier: [UUID]

  init(captureStore: CaptureStore?) {
    self.captureStore = captureStore
    deletedEarlier = (try? captureStore?.deletedRunIDs()) ?? []
  }

  var isViewingSnapshot: Bool {
    openedRun != nil
  }

  func runCountsBySpace() -> [UUID: Int] {
    guard let captureStore else { return [:] }
    return (try? captureStore.activeRunCountsBySpace()) ?? [:]
  }

  func runs(forSpace spaceId: UUID) -> [CaptureRunSummary] {
    guard let captureStore else { return [] }
    do {
      return try captureStore.loadRuns(forSpace: spaceId)
    } catch {
      lastError = error.localizedDescription
      return []
    }
  }

  @discardableResult
  func saveCapture(
    metadata: CaptureMetadata,
    transactions: [HttpTransaction],
    spaceId: UUID,
    ruleSnapshot: CapturedRuleSet? = nil,
  ) -> CaptureRunSummary? {
    do {
      return try storeCapture(
        metadata: metadata,
        transactions: transactions,
        spaceId: spaceId,
        ruleSnapshot: ruleSnapshot,
      )
    } catch {
      lastError = error.localizedDescription
      return nil
    }
  }

  func storeCapture(
    metadata: CaptureMetadata,
    transactions: [HttpTransaction],
    spaceId: UUID,
    ruleSnapshot: CapturedRuleSet?,
  ) throws -> CaptureRunSummary? {
    guard let captureStore, !transactions.isEmpty else { return nil }
    return try captureStore.saveCapture(
      metadata: metadata,
      transactions: transactions,
      spaceId: spaceId,
      ruleSnapshot: ruleSnapshot,
    )
  }

  func updateDetails(of run: CaptureRunSummary, to metadata: CaptureMetadata) {
    guard let captureStore else { return }
    let trimmedName = metadata.name.trimmingCharacters(in: .whitespacesAndNewlines)
    let name = trimmedName.isEmpty ? run.name : trimmedName
    let tags = metadata.normalizedTags
    let environment = metadata.normalizedEnvironment
    let deviceLabel = metadata.normalizedDeviceLabel
    let notes = metadata.normalizedNotes
    guard
      name != run.name || tags != run.tags || environment != run.environment
      || deviceLabel != run.deviceLabel || notes != run.notes
    else { return }
    do {
      try captureStore.updateRunMetadata(
        id: run.id,
        name: name,
        tags: tags,
        environment: environment,
        deviceLabel: deviceLabel,
        notes: notes,
      )
    } catch {
      lastError = error.localizedDescription
    }
  }

  @discardableResult
  func purgeExpiredArchives(retentionDays: Int = 30, now: Date = Date()) -> Int {
    guard let captureStore else { return 0 }
    let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86400)
    return (try? captureStore.purgeArchivedRuns(before: cutoff)) ?? 0
  }

  func purgeEarlierDeletions() async {
    guard let captureStore, !deletedEarlier.isEmpty else { return }
    let ids = deletedEarlier
    deletedEarlier = []
    await Task.detached(priority: .utility) {
      for id in ids {
        try? captureStore.purgeDeletedRuns([id])
      }
    }.value
  }

  func openRun(_ run: CaptureRunSummary) {
    guard let captureStore else { return }
    do {
      let records = try captureStore.loadTransactionRecords(runId: run.id)
      snapshotTransactions = records.compactMap(Self.makeTransaction(from:))
      openedRunRules = try captureStore.loadRuleSnapshot(runID: run.id)
      hydratedIDs = []
      reading = SessionReading()
      openedRun = run
    } catch {
      lastError = error.localizedDescription
    }
  }

  func hydrate(transactionId: UUID) {
    guard !hydratedIDs.contains(transactionId), let transaction = snapshotTransaction(byId: transactionId) else { return }
    hydrate([transaction])
  }

  @discardableResult
  func hydrate(_ transactions: [HttpTransaction]) -> [HttpTransaction] {
    guard let captureStore, openedRun != nil else { return [] }
    return transactions.filter { transaction in
      guard hydratedIDs.insert(transaction.id).inserted else { return true }
      do {
        try fillPayloads(of: transaction, from: captureStore)
        return true
      } catch {
        hydratedIDs.remove(transaction.id)
        lastError = error.localizedDescription
        return false
      }
    }
  }

  func loadTransactions(runID: UUID) throws -> [HttpTransaction] {
    guard let captureStore else { return [] }
    return try captureStore.rebuiltTransactions(runId: runID)
  }

  private func fillPayloads(of transaction: HttpTransaction, from captureStore: CaptureStore) throws {
    try captureStore.fillPayloads(of: transaction)
  }

  func closeRun() {
    openedRun = nil
    openedRunRules = nil
    snapshotTransactions = []
    hydratedIDs = []
    reading = SessionReading()
  }

  func snapshotTransaction(byId id: UUID) -> HttpTransaction? {
    snapshotTransactions.first { $0.id == id }
  }

  static func makeTransaction(from record: HttpTransactionRecord) -> HttpTransaction? {
    CaptureStore.makeTransaction(from: record)
  }

  static func defaultCaptureName(for date: Date) -> String {
    CaptureMetadata.defaultName(for: date)
  }
}
