import ProxyEngine
import SwiftUI

public struct TransactionCopyItems: View {
  private let transactions: [HttpTransaction]
  private let withBodies: BodyLoading

  public typealias BodyLoading =
    @MainActor ([HttpTransaction], @escaping @MainActor ([HttpTransaction]) -> Void) -> Void

  public init(_ transactions: [HttpTransaction], withBodies: @escaping BodyLoading) {
    self.transactions = transactions
    self.withBodies = withBodies
  }

  public var body: some View {
    if transactions.count > 1 {
      let count = transactions.count.formatted()
      Button("Copy \(count) URLs", action: copyURLs)
      Button("Copy \(count) Methods and Paths", action: copyMethodsAndPaths)
      Button("Copy \(count) Methods and Paths with :id", action: copyPatterns)
      Button("Copy \(count) as cURL", action: copyCURLs)
    } else if let transaction = transactions.first {
      Button("Copy URL", action: copyURLs)
      Button("Copy Method and Path", action: copyMethodsAndPaths)
      if !transaction.isUninspectedTunnel {
        Button("Copy Method and Path with :id", action: copyPatterns)
      }
      Button("Copy as cURL", action: copyCURLs)
    }
  }

  private func copyURLs() {
    TransactionCopyService.copyURLs(transactions)
  }

  private func copyMethodsAndPaths() {
    TransactionCopyService.copyMethodsAndPaths(transactions)
  }

  private func copyPatterns() {
    TransactionCopyService.copyMethodsAndPaths(transactions, idPlaceholder: TransactionCopyService.idPlaceholder)
  }

  private func copyCURLs() {
    withBodies(transactions) { TransactionCopyService.copyCURLs($0) }
  }
}
