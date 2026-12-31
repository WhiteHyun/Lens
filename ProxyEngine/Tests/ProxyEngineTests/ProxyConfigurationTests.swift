import Foundation
import Testing
@testable import ProxyEngine

struct ProxyConfigurationTests {
  @Test
  func `default init values`() {
    let config = ProxyConfiguration()
    #expect(config.port == 9090)
    #expect(config.bindAddress == "0.0.0.0")
    #expect(config.mitmEnabled)
    #expect(config.maxBodyCaptureSize == 10_485_760)
    #expect(config.inspectedHosts.isEmpty)
    #expect(config.maxPortRetries == 10)
  }

  @Test
  func `custom init`() {
    let config = ProxyConfiguration(
      port: 8080,
      bindAddress: "127.0.0.1",
      mitmEnabled: false,
      maxBodyCaptureSize: 1024,
      inspectedHosts: ["google.com", "apple.com"],
    )
    #expect(config.port == 8080)
    #expect(config.bindAddress == "127.0.0.1")
    #expect(!config.mitmEnabled)
    #expect(config.maxBodyCaptureSize == 1024)
    #expect(config.inspectedHosts == ["google.com", "apple.com"])
  }

  @Test
  func `codable roundtrip`() throws {
    let original = ProxyConfiguration(
      port: 3128,
      bindAddress: "192.168.1.1",
      mitmEnabled: false,
      maxBodyCaptureSize: 5_000_000,
      inspectedHosts: ["example.com", "test.org"],
    )

    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(ProxyConfiguration.self, from: data)

    #expect(decoded.port == original.port)
    #expect(decoded.bindAddress == original.bindAddress)
    #expect(decoded.mitmEnabled == original.mitmEnabled)
    #expect(decoded.maxBodyCaptureSize == original.maxBodyCaptureSize)
    #expect(decoded.inspectedHosts == original.inspectedHosts)
    #expect(decoded.maxPortRetries == original.maxPortRetries)
  }

  @Test
  func `codable roundtrip defaults`() throws {
    let original = ProxyConfiguration()

    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(ProxyConfiguration.self, from: data)

    #expect(decoded.port == original.port)
    #expect(decoded.bindAddress == original.bindAddress)
    #expect(decoded.mitmEnabled == original.mitmEnabled)
    #expect(decoded.maxBodyCaptureSize == original.maxBodyCaptureSize)
    #expect(decoded.inspectedHosts == original.inspectedHosts)
    #expect(decoded.maxPortRetries == original.maxPortRetries)
  }

  @Test
  func `is host inspected exact match`() {
    let config = ProxyConfiguration(inspectedHosts: ["example.net", "test.org"])
    #expect(config.isHostInspected("example.net"))
    #expect(config.isHostInspected("test.org"))
    #expect(!config.isHostInspected("other.com"))
  }

  @Test
  func `is host inspected is case insensitive`() {
    let config = ProxyConfiguration(inspectedHosts: ["Lens.TEST"])
    #expect(config.isHostInspected("lens.test"))
    #expect(config.isHostInspected("LENS.TEST"))
    #expect(config.isHostInspected("Lens.test"))
  }

  @Test
  func `an entry pasted as an address counts as its host`() {
    let config = ProxyConfiguration(inspectedHosts: [
      "https://api.lens.test/v1/items?page=2",
      "admin.lens.test:8443",
      " HTTP://*.Media.Lens.test:80/ ",
    ])
    #expect(config.isHostInspected("api.lens.test"))
    #expect(config.isHostInspected("admin.lens.test"))
    #expect(config.isHostInspected("cdn.media.lens.test"))
    #expect(!config.isHostInspected("lens.test"))

    let running = InspectedHosts(config.inspectedHosts)
    #expect(running.contains("api.lens.test"))
    #expect(running.contains("ADMIN.lens.test"))
    #expect(running.current == ["api.lens.test", "admin.lens.test", "*.media.lens.test"])
  }

  @Test
  func `normalizing keeps what isn't an address and drops what names no host`() {
    #expect(InspectedHosts.normalized("Lens.TEST") == "lens.test")
    #expect(InspectedHosts.normalized("*.lens.test") == "*.lens.test")
    #expect(InspectedHosts.normalized("::1") == "::1")
    #expect(InspectedHosts.normalized("   ") == nil)
    #expect(InspectedHosts.normalized("https://") == nil)
    #expect(InspectedHosts.normalized("https://user:secret@lens.test:8443/") == "lens.test")
    #expect(InspectedHosts.normalized("lens.test:*") == "lens.test")
    #expect(InspectedHosts.normalized("lens.test/open?next=https://other.test") == "lens.test")
    #expect(InspectedHosts.normalized(["a.test", "https://a.test/", "", "b.test"]) == ["a.test", "b.test"])
  }

  @Test(arguments: ["api.lens.test", "*.lens.test", "localhost", "my_api", "xn--3e0b707e.kr", "10.0.0.2"])
  func `a host name reads as an entry for the list`(host: String) {
    #expect(InspectedHosts.isHostPattern(host))
  }

  @Test(arguments: [
    "",
    "*",
    "*.",
    ".",
    "-",
    "a..b",
    "lens.test.",
    "https://lens.test",
    "lens.test:443",
    "lens.test/v1",
    "::1",
    "not a host",
  ])
  func `anything but a host name doesn't`(entry: String) {
    #expect(!InspectedHosts.isHostPattern(entry))
  }

  @Test(arguments: [
    ("münchen.de", "xn--mnchen-3ya.de"),
    ("MÜNCHEN.de", "xn--mnchen-3ya.de"),
    ("한글.kr", "xn--bj0bj06e.kr"),
    ("*.한글.kr", "*.xn--bj0bj06e.kr"),
    ("https://API.한글.kr:8443/v1", "api.xn--bj0bj06e.kr"),
    ("my_api.한글.kr", "my_api.xn--bj0bj06e.kr"),
    ("xn--bj0bj06e.kr", "xn--bj0bj06e.kr"),
    ("例え。jp", "xn--r8jz45g.jp"),
  ])
  func `an entry in its own script is stored the way a request names the host`(entry: String, host: String) {
    #expect(InspectedHosts.normalized(entry) == host)
    #expect(InspectedHosts.isHostPattern(host))
  }

  @Test(arguments: ["münchen.de", "*.한글.kr", "my_api.한글.KR", "例え。jp"])
  func `a name in its own script reads as an entry for the list`(name: String) {
    #expect(InspectedHosts.isHostPattern(name))
  }

  @Test(arguments: ["-한글.kr", "한%글.kr", "xn--zz.한글"])
  func `a name with no ASCII form is kept as typed and is no entry for the list`(entry: String) {
    #expect(InspectedHosts.normalized(entry) == entry)
    #expect(InspectedHosts.normalized([entry, "a.test"]) == [entry, "a.test"])
    #expect(!InspectedHosts.isHostPattern(entry))
    #expect(!InspectedHosts.matches("a.test", patterns: [entry]))
  }

  @Test
  func `a host matches whichever way it or its entry is written`() {
    let config = ProxyConfiguration(inspectedHosts: ["한글.kr", "*.münchen.de", "xn--bcher-kva.example"])
    #expect(config.isHostInspected("xn--bj0bj06e.kr"))
    #expect(config.isHostInspected("XN--BJ0BJ06E.kr"))
    #expect(config.isHostInspected("한글.kr"))
    #expect(config.isHostInspected("api.xn--mnchen-3ya.de"))
    #expect(config.isHostInspected("xn--mnchen-3ya.de"))
    #expect(config.isHostInspected("bücher.example"))
    #expect(!config.isHostInspected("api.xn--bj0bj06e.kr"))
    #expect(!config.isHostInspected("xn--mnchen-3ya.com"))

    let running = InspectedHosts(config.inspectedHosts)
    #expect(running.contains("xn--bj0bj06e.kr"))
    #expect(running.contains("cdn.xn--mnchen-3ya.de"))
    #expect(running.current == ["xn--bj0bj06e.kr", "*.xn--mnchen-3ya.de", "xn--bcher-kva.example"])
    #expect(InspectedHosts.normalized(["한글.kr", "xn--bj0bj06e.kr", "https://한글.kr/"]) == ["xn--bj0bj06e.kr"])
  }

  @Test
  func `an entry reads in its own script when it has one`() {
    #expect(InspectedHosts.unicodeName(of: "xn--bj0bj06e.kr") == "한글.kr")
    #expect(InspectedHosts.unicodeName(of: "*.xn--mnchen-3ya.de") == "*.münchen.de")
    #expect(InspectedHosts.unicodeName(of: "my_api.xn--bj0bj06e.kr") == "my_api.한글.kr")
    #expect(InspectedHosts.unicodeName(of: "api.lens.test") == nil)
    #expect(InspectedHosts.unicodeName(of: "xn--zz.kr") == nil)
    #expect(InspectedHosts.unicodeName(of: "xn--%zz.kr") == nil)
    #expect(InspectedHosts.unicodeName(of: "") == nil)
  }

  @Test
  func `adding hosts skips what the list or an earlier entry covers`() {
    var config = ProxyConfiguration(inspectedHosts: ["*.lens.test", "https://Old.test/v1"])
    let added = config.inspect([
      "api.lens.test",
      "*.cdn.lens.test",
      "old.test",
      "new.test",
      "NEW.test",
      "*.new.test",
      "a.new.test",
      "",
      "한글.kr",
      FirstCaptureProbe.host,
    ])
    #expect(added == ["new.test", "*.new.test", "xn--bj0bj06e.kr"])
    #expect(config.inspectedHosts == ["*.lens.test", "https://Old.test/v1", "new.test", "*.new.test", "xn--bj0bj06e.kr"])
  }

  @Test(.timeLimit(.minutes(1)))
  func `a long list normalizes, matches and grows without comparing every pair`() {
    let entries = (0 ..< 20000).map { $0.isMultiple(of: 10) ? "*.domain\($0).example.com" : "api\($0).example.net" }
    #expect(InspectedHosts.normalized(entries + entries) == entries)

    var config = ProxyConfiguration()
    #expect(config.inspect(entries + ["api.domain10.example.com"]) == entries)
    #expect(config.inspect(entries).isEmpty)
    #expect(config.inspectedHosts == entries)

    let running = InspectedHosts(entries)
    #expect(running.contains("api19999.example.net"))
    #expect(running.contains("a.b.domain19990.example.com"))
    #expect(running.contains("domain19990.example.com"))
    #expect(!running.contains("api20000.example.net"))
    #expect(!running.contains("notdomain19990.example.com"))
    #expect(!running.contains(String(repeating: "a.", count: 40000) + "domain19990.example.com"))
  }

  @Test
  func `is host inspected wildcard pattern`() {
    let config = ProxyConfiguration(inspectedHosts: ["*.lens.test"])
    #expect(config.isHostInspected("api.lens.test"))
    #expect(config.isHostInspected("www.lens.test"))
    #expect(config.isHostInspected("lens.test"))
    #expect(!config.isHostInspected("notlens.test"))
    #expect(!config.isHostInspected("other.com"))
  }

  @Test
  func `is host inspected empty list`() {
    let config = ProxyConfiguration(inspectedHosts: [])
    #expect(!config.isHostInspected("example.org"))
  }

  @Test
  func `is host inspected mixed patterns`() {
    let config = ProxyConfiguration(inspectedHosts: ["exact.com", "*.wildcard.com"])
    #expect(config.isHostInspected("exact.com"))
    #expect(config.isHostInspected("sub.wildcard.com"))
    #expect(config.isHostInspected("wildcard.com"))
    #expect(!config.isHostInspected("other.com"))
  }

  @Test
  func `the first capture probe host is always inspected`() {
    #expect(ProxyConfiguration(inspectedHosts: []).isHostInspected(FirstCaptureProbe.host))
    #expect(!ProxyConfiguration(inspectedHosts: []).isHostInspected("api.\(FirstCaptureProbe.host)"))
  }

  @Test
  func `a shared list follows updates`() {
    let hosts = InspectedHosts(["lens.test"])
    #expect(hosts.contains("lens.test"))
    hosts.update(["*.other.test"])
    #expect(!hosts.contains("lens.test"))
    #expect(hosts.contains("api.other.test"))
    #expect(hosts.current == ["*.other.test"])
  }

  @Test(arguments: [
    ("https://api.lens.test/v1/*", MatchMode.glob, "api.lens.test"),
    ("api.lens.test:8443/v1/*", .glob, "api.lens.test"),
    ("API.lens.test:*/v1", .glob, "api.lens.test"),
    ("*.lens.test/v1/*", .glob, "*.lens.test"),
    ("^api\\.lens\\.test/v1\\?a=1$", .regex, "api.lens.test"),
    ("^api\\.lens\\.test:8443/v1$", .regex, "api.lens.test"),
    ("^https?://api\\.lens\\.test\\/v1", .regex, "api.lens.test"),
    ("한글.kr/v1/*", .glob, "xn--bj0bj06e.kr"),
    ("*.한글.kr/v1/*", .glob, "*.xn--bj0bj06e.kr"),
    ("^https://한글\\.kr/v1", .regex, "xn--bj0bj06e.kr"),
  ])
  func `a pattern that names one host gives it`(pattern: String, mode: MatchMode, host: String) {
    #expect(InspectedHosts.host(namedBy: pattern, mode: mode) == host)
  }

  @Test(arguments: [
    ("*/login", MatchMode.glob),
    ("api.*.test/v1", .glob),
    ("api.lens.test*", .glob),
    ("", .glob),
    ("api\\.lens\\.test/v1", .regex),
    ("^(api|www)\\.lens\\.test/", .regex),
    ("^.*\\.lens\\.test/", .regex),
    ("^api.lens.test/", .regex),
  ])
  func `a pattern that can match several hosts names none`(pattern: String, mode: MatchMode) {
    #expect(InspectedHosts.host(namedBy: pattern, mode: mode) == nil)
  }

  @Test
  func `a rule made from a captured request names its host`() {
    let pattern = "^\(NSRegularExpression.escapedPattern(for: "api.lens.test:8443/v1/items?id=1"))$"
    #expect(InspectedHosts.host(namedBy: pattern, mode: .regex) == "api.lens.test")
  }
}
