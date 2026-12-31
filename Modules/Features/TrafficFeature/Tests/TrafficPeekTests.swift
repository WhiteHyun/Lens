import Foundation
import ProxyEngine
import Testing
@testable import TrafficFeature

@MainActor
struct TrafficPeekTests {
  @Test
  func `pending request updates in place until its row leaves the list`() throws {
    let transaction = Self.row()
    let peek = TrafficPeek()
    let point = CGPoint(x: 180, y: 75)
    peek.present(transaction, at: point)
    let item = try #require(peek.item)
    #expect(item.point == point)
    #expect(item.transaction.statusCode == nil)

    transaction.statusCode = 201
    transaction.responseBody = Data("Created".utf8)
    peek.reconcile(with: [Self.row(), transaction])
    #expect(peek.item?.id == item.id)
    #expect(item.transaction.statusCode == 201)
    #expect(item.transaction.responseBody == Data("Created".utf8))

    peek.reconcile(with: [Self.row(id: transaction.id)])
    #expect(peek.item == nil)
    peek.present(transaction, at: nil)
    peek.reconcile(with: [])
    #expect(peek.item == nil)
  }

  @Test
  func `closing completion cannot clear a new preview of the same request`() throws {
    let peek = TrafficPeek()
    let transaction = Self.row()
    peek.present(transaction, at: nil)
    let first = try #require(peek.item)
    peek.dismiss()
    #expect(peek.closing)
    peek.clear()
    peek.present(transaction, at: nil)
    let second = try #require(peek.item)
    peek.didClose(first.id)
    #expect(peek.item?.id == second.id)
    #expect(!peek.closing)
    peek.dismiss()
    peek.didClose(second.id)
    #expect(peek.item == nil)
    #expect(!peek.closing)
  }

  @Test
  func `back swipe lets vertical scrolling pass and allows reversing after feedback`() {
    var swipe = BackSwipe()
    let vertical = swipe.move(by: CGSize(width: 3, height: 12))
    #expect(!vertical)
    let passThrough = swipe.move(by: CGSize(width: 100, height: 0))
    #expect(!passThrough)
    #expect(swipe.axis == .passthrough)
    let scrollEnd = swipe.finish(cancelled: false)
    #expect(!scrollEnd)
    let crossed = swipe.move(by: CGSize(width: BackSwipe.threshold, height: 0))
    #expect(crossed)
    #expect(swipe.tug == 9.12)
    let reversed = swipe.move(by: CGSize(width: -20, height: 0))
    #expect(!reversed)
    let cancelled = swipe.finish(cancelled: false)
    #expect(!cancelled)
    let again = swipe.move(by: CGSize(width: 100, height: 0))
    #expect(again)
    let closed = swipe.finish(cancelled: false)
    #expect(closed)
  }

  private static func row(id: UUID = UUID()) -> HttpTransaction {
    HttpTransaction(
      id: id,
      sequenceNumber: 1,
      method: "POST",
      url: URL(string: "https://example.test/contact")!,
      host: "example.test",
      requestHeaders: [],
      requestBody: Data("name=sample".utf8),
      requestSize: 11,
      isHTTPS: true,
    )
  }
}
