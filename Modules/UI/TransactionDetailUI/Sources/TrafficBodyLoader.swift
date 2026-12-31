import ProxyEngine
import SwiftUI
import ToastUI

public struct TrafficBodyLoader: Sendable {
  private let fetch: @MainActor (HttpTransaction) async -> Void

  public init(_ fetch: @escaping @MainActor (HttpTransaction) async -> Void) {
    self.fetch = fetch
  }

  public static let none = TrafficBodyLoader { _ in }

  @MainActor
  @discardableResult
  public func load(_ transaction: HttpTransaction) async -> Bool {
    guard !transaction.bodiesLoaded else { return true }
    await fetch(transaction)
    return transaction.bodiesLoaded
  }

  @MainActor
  public func then(_ transaction: HttpTransaction, _ action: @escaping @MainActor (HttpTransaction) -> Void) {
    guard !transaction.bodiesLoaded else {
      action(transaction)
      return
    }
    Task {
      if await loadOrExplain(transaction) {
        action(transaction)
      }
    }
  }

  @MainActor
  public func then(_ transactions: [HttpTransaction], _ action: @escaping @MainActor ([HttpTransaction]) -> Void) {
    guard !transactions.allSatisfy(\.bodiesLoaded) else {
      action(transactions)
      return
    }
    Task {
      let loaded = await load(transactions)
      if loaded.isEmpty {
        explainMissingBody()
      } else {
        action(loaded)
      }
    }
  }

  @MainActor
  public func load(_ transactions: [HttpTransaction]) async -> [HttpTransaction] {
    var loaded = [HttpTransaction]()
    for start in stride(from: 0, to: transactions.count, by: Self.loadsAtOnce) {
      let next = transactions[start...].prefix(Self.loadsAtOnce)
      let loads = next.map { transaction in Task { await load(transaction) } }
      for (transaction, load) in zip(next, loads) where await load.value {
        loaded.append(transaction)
      }
    }
    return loaded
  }

  private static let loadsAtOnce = 32

  @MainActor
  func loadOrExplain(_ transaction: HttpTransaction) async -> Bool {
    guard await !load(transaction) else { return true }
    explainMissingBody()
    return false
  }

  @MainActor
  private func explainMissingBody() {
    ToastCenter.shared.show(String(localized: "The captured body is no longer available."), kind: .failure)
  }
}

extension EnvironmentValues {
  @Entry public var trafficBodyLoader: TrafficBodyLoader = .none
}

extension View {
  func loadingBodies(of transaction: HttpTransaction, gone: Binding<UUID?> = .constant(nil)) -> some View {
    modifier(LoadingBodies(transaction: transaction, gone: gone))
  }
}

private struct LoadingBodies: ViewModifier {
  let transaction: HttpTransaction
  @Binding var gone: UUID?
  @Environment(\.trafficBodyLoader) private var loader

  private struct Key: Equatable {
    let id: UUID
    let loaded: Bool
  }

  func body(content: Content) -> some View {
    content.task(id: Key(id: transaction.id, loaded: transaction.bodiesLoaded)) {
      await load()
    }
  }

  private func load() async {
    if gone != nil {
      gone = nil
    }
    let isLoaded = await loader.load(transaction)
    guard !isLoaded, !Task.isCancelled else { return }
    gone = transaction.id
  }
}
