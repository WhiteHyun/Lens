import Foundation
import Testing
@testable import ProxyEngine

struct CacheBusterTests {
  private let time: Date = .init(timeIntervalSince1970: 1_764_000_000)

  private func url(_ query: String) throws -> URL {
    try #require(URL(string: "https://a.test/a\(query)"))
  }

  private func stripped(_ query: String) throws -> String {
    try CacheBuster.url(of: url(query), at: time)
  }

  private func seconds(_ offset: TimeInterval) -> Int {
    Int(time.addingTimeInterval(offset).timeIntervalSince1970)
  }

  @Test
  func `a cache-buster's name, the call's time or a random fraction is left out`() throws {
    #expect(try stripped("?_=1&page=2&nocache=x") == "https://a.test/a?page=2")
    #expect(try stripped("?_=1") == "https://a.test/a")
    #expect(try stripped("?page=2&q") == "https://a.test/a?page=2&q")
    #expect(try stripped("?t=\(seconds(0))") == "https://a.test/a")
    #expect(try stripped("?ts=\(seconds(0))123") == "https://a.test/a")
    #expect(try stripped("?time=\(seconds(0)).25") == "https://a.test/a")
    #expect(try stripped("?r=0.8123456789012") == "https://a.test/a")
    #expect(try stripped("?lat=0.5") == "https://a.test/a?lat=0.5")
  }

  @Test
  func `the call's time is near it: within the window, not past it`() throws {
    let window = CacheBuster.timeWindow
    #expect(try stripped("?t=\(seconds(window - 1))") == "https://a.test/a")
    #expect(try stripped("?t=\(seconds(-window + 1))") == "https://a.test/a")
    #expect(try stripped("?t=\(seconds(window + 1))") == "https://a.test/a?t=\(seconds(window + 1))")
  }

  @Test
  func `a time under an id's or a span's name is what the call asks for`() throws {
    let names = [
      "id",
      "ids",
      "userId",
      "user_id",
      "user-id",
      "orderIDs",
      "since",
      "after",
      "before",
      "until",
      "cursor",
      "updated_after",
      "createdAt",
      "day",
    ]
    for name in names {
      let query = "?\(name)=\(seconds(0))000"
      #expect(try stripped(query) == "https://a.test/a\(query)")
    }
    #expect(try stripped("?paid=\(seconds(0))") == "https://a.test/a")
    #expect(try stripped("?format=\(seconds(0))") == "https://a.test/a")
  }
}
