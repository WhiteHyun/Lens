import ComposableArchitecture
import Foundation
import LensFoundation

public struct RequestHistory: Equatable, Sendable {
  public struct Entry: Identifiable, Equatable, Sendable {
    public var id: UUID {
      result.transactionID
    }

    public let number: Int
    public var result: RequestEditor.LastSend
    public var environment: String?
  }

  @CasePathable
  public enum Action: Equatable, Sendable {
    case inspect(UUID?)
    case compare(Bool)
    case pin(UUID?)
    case togglePin
    case ignore(String)
    case restore(String)
    case restoreAll
    case pane(String)
  }

  public private(set) var entries: [Entry] = []
  public private(set) var selectedID: UUID?
  public private(set) var pinnedID: UUID?
  public private(set) var comparing = false
  public private(set) var pane = "response"
  public private(set) var ignoredPaths: Set<String> = []
  private var sentRequest: RepeatableRequest?
  private var appliesRules = true

  public var selected: Entry? {
    comparing ? entries.last : inspected ?? entries.last
  }

  public var selectedEntryID: UUID? {
    selected?.id
  }

  private var inspected: Entry? {
    entries.first { $0.id == selectedID }
  }

  public var baseline: Entry? {
    if let inspected, inspected.id != entries.last?.id {
      return inspected.result.isUnanswered ? nil : inspected
    }
    return baselines.first { $0.id == pinnedID } ?? baselines.last
  }

  public var baselines: [Entry] {
    entries.dropLast().filter { !$0.result.isUnanswered }
  }

  public var canCompare: Bool {
    baseline != nil && entries.last?.result.isUnanswered == false
  }

  public var isComparing: Bool {
    comparing && canCompare
  }

  public func changed(since editor: RequestEditor.State) -> Bool {
    guard let sentRequest else { return false }
    let current = editor.request
    return sentRequest.method != current.method || sentRequest.urlString != current.urlString
      || sentRequest.body != current.body || sentRequest.headers != current.headers
      || sentRequest.auth != current.auth || appliesRules != editor.appliesRules
  }

  mutating func record(_ result: RequestEditor.LastSend, editor: RequestEditor.State, environment: String?) {
    if let last = entries.last, last.id == result.transactionID || last.id == result.refresh?.firstTransactionID {
      if pinnedID == last.id {
        pinnedID = result.transactionID
      }
      if selectedID == last.id {
        selectedID = result.transactionID
      }
      entries[entries.count - 1].result = result
      return
    }
    sentRequest = editor.request
    appliesRules = editor.appliesRules
    selectedID = nil
    let number = (entries.last?.number ?? 0) + 1
    entries.append(Entry(number: number, result: result, environment: environment))
    if entries.count > 50 {
      entries.remove(at: entries.first?.id == pinnedID ? 1 : 0)
    }
  }

  mutating func apply(_ action: Action) {
    switch action {
    case let .inspect(id):
      guard entries.contains(where: { $0.id == id }) else { return }
      selectedID = id
      comparing = false

    case let .compare(on):
      comparing = on && baseline != nil

    case let .pin(id):
      guard id == nil || baselines.contains(where: { $0.id == id }) else { return }
      pinnedID = id
      selectedID = nil
      comparing = baseline != nil

    case .togglePin:
      guard let entry = comparing ? baseline : selected else { return }
      guard pinnedID == entry.id || !entry.result.isUnanswered else { return }
      pinnedID = pinnedID == entry.id ? nil : entry.id
      if comparing {
        selectedID = entry.id
      }

    case let .ignore(path): ignoredPaths.insert(path)

    case let .restore(path): ignoredPaths.remove(path)

    case .restoreAll: ignoredPaths.removeAll()

    case let .pane(value): pane = value
    }
  }
}
