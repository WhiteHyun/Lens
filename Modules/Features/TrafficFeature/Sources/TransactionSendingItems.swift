import ComposableArchitecture
import LensFoundation
import ProxyEngine
import SwiftUI
import TransactionDetailUI

public struct TransactionSendingItems: View {
  private let transactions: [HttpTransaction]
  private let store: StoreOf<TrafficFeature>
  private let origin: @MainActor () -> RepeatOrigin
  private let withBodies: TransactionCopyItems.BodyLoading

  public init(
    _ transactions: [HttpTransaction],
    store: StoreOf<TrafficFeature>,
    origin: @escaping @MainActor () -> RepeatOrigin,
    withBodies: @escaping TransactionCopyItems.BodyLoading,
  ) {
    self.transactions = transactions
    self.store = store
    self.origin = origin
    self.withBodies = withBodies
  }

  public var body: some View {
    let repeatItem = store.repeatItem
    let isForSeveral = transactions.count > 1
    let isOff = isForSeveral || transactions.first?.canBeRepeated != true
    Button(catalogText(repeatItem.title), action: repeatButtonTapped)
      .disabled(isOff || !repeatItem.isReady)
    Button("Edit and Repeat…", action: editAndRepeatButtonTapped)
      .disabled(isOff)
    if store.access != .unavailable {
      Button("Open in Collections", action: openInCollectionsButtonTapped)
        .disabled(isOff)
    }
    if store.access.canPersistWorkspaceChanges {
      Button("Save to Collection", action: saveToCollectionButtonTapped)
        .disabled(isForSeveral)
    }
  }

  private func repeatButtonTapped() {
    let origin = origin()
    withRequest { store.send(.repeatButtonTapped(RepeatableRequest(from: $0), from: origin)) }
  }

  private func editAndRepeatButtonTapped() {
    withRequest { store.send(.editAndRepeatButtonTapped(RepeatableRequest(from: $0))) }
  }

  private func openInCollectionsButtonTapped() {
    let space = store.activeSpaceId
    withRequest { openInCollections($0, space: space, store: store) }
  }

  private func saveToCollectionButtonTapped() {
    withRequest { store.send(.saveRequestButtonTapped(RepeatableRequest(from: $0))) }
  }

  private func withRequest(_ action: @escaping @MainActor (HttpTransaction) -> Void) {
    withBodies(transactions) { loaded in
      if let transaction = loaded.first {
        action(transaction)
      }
    }
  }
}

@MainActor
public func openInCollections(_ transaction: HttpTransaction, space: UUID, store: StoreOf<TrafficFeature>) {
  guard !transaction.hasRequestBody || transaction.requestBody != nil else { return }
  store.send(.delegate(.openInCollections(RepeatableRequest(from: transaction), space: space)))
}
