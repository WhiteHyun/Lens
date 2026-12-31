import Testing
@testable import TransactionDetailUI

struct HeadersViewRevealKeyTests {
  @Test
  func `same index different header name produces different keys`() {
    let a = HeadersView.revealKey(index: 0, name: "Authorization")
    let b = HeadersView.revealKey(index: 0, name: "Cookie")
    #expect(a != b)
  }

  @Test
  func `same name different index produces different keys`() {
    let a = HeadersView.revealKey(index: 0, name: "Authorization")
    let b = HeadersView.revealKey(index: 1, name: "Authorization")
    #expect(a != b)
  }

  @Test
  func `header name comparison is case-insensitive in key`() {
    let upper = HeadersView.revealKey(index: 0, name: "Authorization")
    let lower = HeadersView.revealKey(index: 0, name: "authorization")
    #expect(upper == lower)
  }

  @Test
  func `key embeds the index and name`() {
    let key = HeadersView.revealKey(index: 3, name: "X-Api-Key")
    #expect(key.contains("3"))
    #expect(key.lowercased().contains("x-api-key"))
  }
}
