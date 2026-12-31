import Foundation
import LensDatabase
import LensFoundation
import ProxyEngine

public struct CaptureMetadata: Equatable, Sendable {
  public var name: String = ""
  public var tags: [String] = []
  public var environment: String = ""
  public var deviceLabel: String = ""
  public var notes: String = ""

  public init(
    name: String = "",
    tags: [String] = [],
    environment: String = "",
    deviceLabel: String = "",
    notes: String = "",
  ) {
    self.name = name
    self.tags = tags
    self.environment = environment
    self.deviceLabel = deviceLabel
    self.notes = notes
  }

  public static func defaultName(for date: Date) -> String {
    "Capture \(nameFormatter.string(from: date))"
  }

  private static let nameFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter
  }()

  public var resolvedName: String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? Self.defaultName(for: Date()) : trimmed
  }

  public var normalizedTags: [String] {
    var seen = Set<String>()
    var result = [String]()
    for tag in tags {
      let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
      result.append(trimmed)
    }
    return result
  }

  public var normalizedEnvironment: String? {
    Self.nilIfBlank(environment)
  }

  public var normalizedDeviceLabel: String? {
    Self.nilIfBlank(deviceLabel)
  }

  public var normalizedNotes: String? {
    Self.nilIfBlank(notes)
  }

  private static func nilIfBlank(_ value: String) -> String? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}

extension CaptureStore {
  public func saveCapture(
    metadata: CaptureMetadata,
    transactions: [HttpTransaction],
    spaceId: UUID,
    ruleSnapshot: CapturedRuleSet? = nil,
  ) throws -> CaptureRunSummary? {
    let run = CaptureRunRecord(
      spaceId: spaceId,
      name: metadata.resolvedName,
      startedAt: transactions.first?.startTime ?? Date(),
      completedAt: Date(),
      tags: metadata.normalizedTags,
      environment: metadata.normalizedEnvironment,
      deviceLabel: metadata.normalizedDeviceLabel,
      clientSummary: CaptureClientDigest.summary(from: transactions),
      notes: metadata.normalizedNotes,
      sessionType: .snapshot,
      ruleSnapshot: ruleSnapshot,
    )
    try saveSnapshot(run: run, transactions: transactions)
    return try loadRuns(forSpace: spaceId).first { $0.id == run.id }
  }
}
