import Testing
@testable import LensFoundation

struct InspectedHostsContextTests {
  private let context: InspectedHostsContext = .init(
    hosts: ["https://API.example.com:443/orders", "*.shop.test", "한글.kr"]
  )

  @Test(arguments: ["api.example.com", "API.example.com", "api.example.com:8443", "xn--bj0bj06e.kr"])
  func `a host can come off the list however its entry was written`(host: String) {
    #expect(context.canRemove(host))
  }

  @Test(arguments: ["shop.test", "www.shop.test"])
  func `a host that a wildcard covers is inspected and has no entry of its own`(host: String) {
    #expect(context.contains(host))
    #expect(!context.canAdd(host))
    #expect(!context.canRemove(host))
  }

  @Test
  func `an entry that a wildcard covers too can't be stopped by itself`() {
    let both = InspectedHostsContext(hosts: ["api.example.com", "*.example.com", "cdn.test"])
    #expect(!both.canRemove("api.example.com"))
    #expect(both.canRemove("cdn.test"))
  }

  @Test
  func `a host that nothing covers can be added while HTTPS is inspected`() {
    #expect(!context.canRemove("cdn.example.com"))
    #expect(context.canAdd("cdn.example.com"))
    var off = context
    off.isInspectionEnabled = false
    #expect(!off.canAdd("cdn.example.com"))
    #expect(off.canRemove("api.example.com"))
  }

  @Test
  func `no name is no entry`() {
    #expect(!context.canRemove(""))
    #expect(!context.canRemove("https://"))
  }
}
