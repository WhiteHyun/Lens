import CodeEditorUI
import Foundation
import LensFoundation
import ProxyEngine
import RuleEditorUI

public enum MapLocalEditorMode: Equatable, Sendable {
  case create(prefill: MapLocalRule? = nil)
  case edit(MapLocalRule)

  public var seedRule: MapLocalRule? {
    switch self {
    case let .create(prefill): prefill
    case let .edit(rule): rule
    }
  }

  public var isEditing: Bool {
    if case .edit = self {
      return true
    }
    return false
  }
}

public struct MapLocalHeaderDraft: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var name: String
  public var value: String

  public init(id: UUID = UUID(), name: String, value: String) {
    self.id = id
    self.name = name
    self.value = value
  }
}

public enum MatchLimitChoice: Hashable, Sendable {
  case everyTime
  case once
  case several
}

public struct MapLocalEditorDraft: Equatable {
  public static let methods = ["Any", "GET", "POST", "PUT", "DELETE", "PATCH", "HEAD", "OPTIONS"]
  public static let contentTypePresets = [
    "application/json",
    "text/html",
    "application/xml",
    "text/plain",
    "application/javascript",
    "text/css",
  ]

  public let ruleID: UUID
  public let isEditing: Bool

  public var isEnabled: Bool
  public var matchPattern: String
  public var matchMethod: String
  public var matchMode: MatchMode
  public var responseSource: ResponseSource
  public var localPath: String
  public var responseBody: String
  public var responseContentTypeOverride: String?
  public var statusCode: String
  public var headers: [MapLocalHeaderDraft]
  public var matchLimitChoice: MatchLimitChoice
  public var severalTimes: String
  public var inlineFormat: CodeEditorFormat
  public var customName: String
  public var usesCustomName: Bool
  public var hasAttemptedSave = false
  public var hasLeftURLField = false

  public init(mode: MapLocalEditorMode, newRuleID: UUID = UUID()) {
    let seed = mode.seedRule
    ruleID = seed?.id ?? newRuleID
    isEditing = mode.isEditing
    isEnabled = seed?.isEnabled ?? true

    let seedPattern = seed?.matchPattern?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    matchPattern = mode.isEditing && seedPattern.isEmpty ? "*" : seedPattern
    matchMethod = seed?.matchMethod ?? "Any"
    matchMode = seed?.matchMode ?? .glob
    responseSource = seed?.responseSource ?? .inlineBody
    localPath = seed?.localPath ?? ""
    responseBody = seed?.responseBody ?? ""
    responseContentTypeOverride = seed?.responseContentType
    statusCode = "\(seed?.statusCode ?? 200)"
    headers = seed?.responseHeaders.map { MapLocalHeaderDraft(name: $0.0, value: $0.1) } ?? []
    switch seed?.matchLimit {
    case nil: matchLimitChoice = .everyTime
    case 1: matchLimitChoice = .once
    default: matchLimitChoice = .several
    }
    severalTimes = "\(max(Self.severalTimesRange.lowerBound, seed?.matchLimit ?? 0))"
    customName = seed?.name ?? ""
    usesCustomName = !(seed?.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

    let contentType = seed?.responseContentType?.lowercased() ?? ""
    let hasJSONBody = seed?.responseBody.flatMap { body in
      try? JSONSerialization.jsonObject(with: Data(body.utf8))
    } != nil
    inlineFormat = seed == nil || contentType.contains("json") || hasJSONBody ? .json : .text
  }

  public var trimmedPattern: String {
    matchPattern.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static let severalTimesRange: ClosedRange<Int> = 2 ... MapLocalRule.matchLimitRange.upperBound

  public var matchLimit: Int? {
    switch matchLimitChoice {
    case .everyTime: nil
    case .once: 1
    case .several: typedSeveralTimes ?? Self.severalTimesRange.lowerBound
    }
  }

  private var typedSeveralTimes: Int? {
    Int(severalTimes.trimmingCharacters(in: .whitespaces)).flatMap { Self.severalTimesRange.contains($0) ? $0 : nil }
  }

  public var matchLimitValidationError: String? {
    guard matchLimitChoice == .several, typedSeveralTimes == nil else { return nil }
    return String(localized: "Enter a number of times from 2 to 999.")
  }

  public var regexValidationError: String? {
    guard matchMode == .regex, !trimmedPattern.isEmpty else { return nil }
    do {
      _ = try Regex(trimmedPattern)
      return nil
    } catch {
      return String(localized: "Invalid regex: \(error.localizedDescription)")
    }
  }

  public var urlValidationError: String? {
    trimmedPattern.isEmpty ? String(localized: "URL is required") : nil
  }

  public var statusValidationError: String? {
    guard let code = Int(statusCode), (100 ... 599).contains(code) else {
      return String(localized: "Status must be between 100 and 599")
    }
    return nil
  }

  public var responseValidationError: String? {
    switch responseSource {
    case .localFile:
      localPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ? String(localized: "Choose a local file")
        : nil

    case .inlineBody:
      nil
    }
  }

  public var shouldShowURLValidation: Bool {
    hasAttemptedSave || hasLeftURLField
  }

  public var isSaveDisabled: Bool {
    saveBlockedReason != nil
  }

  public var saveBlockedReason: String? {
    urlValidationError.map { _ in String(localized: "Enter a URL pattern to match.") }
      ?? regexValidationError
      ?? matchLimitValidationError
      ?? statusValidationError
      ?? responseValidationError
  }

  public var blockedField: RuleEditorField? {
    if urlValidationError != nil || regexValidationError != nil {
      return .pattern
    }
    if matchLimitValidationError != nil {
      return .matchLimit
    }
    if statusValidationError != nil {
      return .status
    }
    return responseValidationError == nil ? nil : .localPath
  }

  public var statusDisplay: String {
    guard let code = Int(statusCode) else { return statusCode }
    if let phrase = Self.commonStatusPhrases[code] {
      return "\(code) \(phrase)"
    }
    return "\(code)"
  }

  public var sourceSummary: String {
    switch responseSource {
    case .localFile:
      let fileName = URL(fileURLWithPath: localPath).lastPathComponent
      return fileName.isEmpty ? "Local File" : fileName

    case .inlineBody:
      return inlineFormat == .json ? "Inline JSON" : "Inline Body"
    }
  }

  public var automaticName: String {
    "\(matchMethod.uppercased()) \(trimmedPattern) → \(statusDisplay) · \(sourceSummary)"
  }

  public var effectiveName: String {
    let trimmedName = customName.trimmingCharacters(in: .whitespacesAndNewlines)
    return usesCustomName && !trimmedName.isEmpty ? trimmedName : automaticName
  }

  public var summary: String {
    "\(matchMethod.uppercased()) \(trimmedPattern) → \(statusDisplay) · \(sourceSummary)"
  }

  public var resolvedResponseMetadata: MapLocalResolvedResponseMetadata {
    MapLocalResponseMetadataResolver.resolve(for: makeRule(name: effectiveName))
  }

  public var fileInspection: MapLocalFileInspection {
    MapLocalFileInspection.inspect(path: localPath)
  }

  public var nameField: String {
    get { usesCustomName ? customName : "" }
    set { setCustomName(newValue) }
  }

  public mutating func setCustomName(_ name: String) {
    customName = name
    usesCustomName = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  public mutating func clearCustomName() {
    customName = ""
    usesCustomName = false
  }

  public func makeRule() -> MapLocalRule {
    makeRule(name: effectiveName)
  }

  private func makeRule(name: String) -> MapLocalRule {
    MapLocalRule(
      id: ruleID,
      isEnabled: isEnabled,
      name: name,
      matchPattern: trimmedPattern,
      matchMethod: matchMethod == "Any" ? nil : matchMethod,
      matchMode: matchMode,
      responseSource: responseSource,
      localPath: localPath,
      responseBody: responseSource == .inlineBody ? responseBody : nil,
      responseContentType: normalizedContentTypeOverride,
      statusCode: Int(statusCode) ?? 200,
      responseHeaders: headers.compactMap { header in
        let name = header.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return (name, header.value)
      },
      matchLimit: matchLimit,
    )
  }

  private var normalizedContentTypeOverride: String? {
    let value = responseContentTypeOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return value.isEmpty ? nil : value
  }

  public nonisolated static var commonStatusPhrases: [Int: String] {
    MapLocalRuleSummary.commonStatusPhrases
  }
}

public struct MapLocalFileInspection: Equatable {
  public enum State: Equatable {
    case unavailable
    case missing
    case available
  }

  public let state: State
  public let byteCount: Int?

  public static func inspect(path: String) -> MapLocalFileInspection {
    let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedPath.isEmpty else {
      return MapLocalFileInspection(state: .unavailable, byteCount: nil)
    }
    guard FileManager.default.fileExists(atPath: trimmedPath) else {
      return MapLocalFileInspection(state: .missing, byteCount: nil)
    }

    let attributes = try? FileManager.default.attributesOfItem(atPath: trimmedPath)
    let size = (attributes?[.size] as? NSNumber)?.intValue
    return MapLocalFileInspection(state: .available, byteCount: size)
  }
}
