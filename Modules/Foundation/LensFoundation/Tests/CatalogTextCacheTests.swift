import Foundation
import Testing
@testable import LensFoundation

struct CatalogTextCacheTests {
  @Test
  func `keeps each value apart and only a few per key`() {
    let cache = CatalogTextCache()
    for count in 0 ..< 40 {
      let resource = english("\(count) bytes")
      #expect(cache.text(for: resource) == "\(count) bytes")
      #expect(cache.text(for: resource) == "\(count) bytes")
    }
    #expect(cache.count == cache.entriesPerBucket)
  }

  @Test
  func `starts over past its limit of keys`() {
    let cache = CatalogTextCache(bucketLimit: 3)
    for word in ["Off", "On", "Open"] {
      #expect(cache.text(for: english(.init(stringLiteral: word))) == word)
    }
    #expect(cache.count == 3)
    #expect(cache.text(for: english("\(1) bytes")) == "1 bytes")
    #expect(cache.count == 1)
    #expect(cache.text(for: english("Off")) == "Off")
    #expect(cache.count == 2)
  }

  private func english(_ value: String.LocalizationValue) -> LocalizedStringResource {
    var resource = LocalizedStringResource(value)
    resource.locale = Locale(identifier: "en")
    return resource
  }
}
