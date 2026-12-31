import DeviceStatusFeature
import Testing

struct ProxyAddressTextTests {
  @Test
  func `An IPv4 address gives its host, port and shell line`() throws {
    let text = try #require(ProxyAddressText(address: "192.168.0.214:9090"))
    #expect(text.shownHost == "192.168.0.214")
    #expect(text.host == "192.168.0.214")
    #expect(text.port == "9090")
    #expect(text.shellExport == "export http_proxy=http://192.168.0.214:9090 https_proxy=http://192.168.0.214:9090")
  }

  @Test
  func `An IPv6 host is copied without brackets and keeps them in a URL`() throws {
    let text = try #require(ProxyAddressText(address: "[fe80::1%en0]:9090"))
    #expect(text.shownHost == "[fe80::1%en0]")
    #expect(text.host == "fe80::1%en0")
    #expect(text.port == "9090")
    #expect(
      text.shellExport == "export http_proxy=http://[fe80::1%25en0]:9090 https_proxy=http://[fe80::1%25en0]:9090"
    )
  }

  @Test(arguments: ["", "localhost", "localhost:", ":9090", "fe80::1", "host:http", "host:8\u{301}0", "[]:9090"])
  func `Text that is not a host and a port has no parts`(address: String) {
    #expect(ProxyAddressText(address: address) == nil)
  }
}
